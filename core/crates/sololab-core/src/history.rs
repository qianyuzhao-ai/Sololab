use super::{Engine, Output, WorkspaceDb, session};
use serde::{Deserialize, Serialize};
use std::{path::Path, time::Duration};
use tokio::time::timeout;

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record, Serialize, Deserialize)]
pub struct NativeSession {
    pub session_id: String,
    pub cwd: String,
}

#[derive(Clone, uniffi::Record)]
pub struct HistoryEntry {
    pub native: NativeSession,
    pub title: String,
    pub updated_at: String,
}

#[derive(uniffi::Record)]
pub struct HistoryReplay {
    pub blocks: Vec<Output>,
    pub model: Option<String>,
    pub model_id: Option<String>,
    pub thought_level: Option<String>,
    #[uniffi(default = None)]
    pub mode_id: Option<String>,
    pub catalog: Option<super::SessionCatalog>,
}

#[derive(Clone, uniffi::Record, Serialize, Deserialize)]
pub struct ChatRecord {
    #[serde(default)]
    pub provider: super::Provider,
    pub id: String,
    pub title: String,
    pub project: Option<String>,
    pub model: String,
    pub native: Option<NativeSession>,
    pub draft: String,
    pub files: Vec<String>,
    pub blocks: Vec<Output>,
    pub interrupted: bool,
    // Only commit the version after a complete, reconciled replay.
    #[serde(default)]
    pub synced_at: Option<String>,
    #[serde(default)]
    pub source_title: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub last_reply_at: Option<f64>,
    #[serde(default)]
    #[uniffi(default = [])]
    pub usage: Vec<super::TurnUsage>,
}

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum HistoryError {
    #[error("已在另一个应用中打开，请先在那边关闭会话，才能在这里继续。")]
    InUse,
    #[error("{message}")]
    Unavailable { message: String },
}
impl From<String> for HistoryError {
    fn from(message: String) -> Self {
        Self::Unavailable { message }
    }
}

impl From<&str> for HistoryError {
    fn from(message: &str) -> Self {
        message.to_owned().into()
    }
}

fn failure(e: impl std::fmt::Display) -> HistoryError {
    HistoryError::Unavailable {
        message: e.to_string(),
    }
}

#[uniffi::export]
impl WorkspaceDb {
    pub fn save_chat(&self, chat: ChatRecord) -> Result<(), HistoryError> {
        let bytes = serde_json::to_vec(&chat).map_err(failure)?;
        let remote = chat
            .native
            .as_ref()
            .map(|n| chat.provider.storage_key(&n.session_id));
        self.db
            .lock()
            .unwrap()
            .execute(
                "INSERT INTO chats(id,native_id,record) VALUES(?1,?2,?3)
             ON CONFLICT(id) DO UPDATE SET native_id=excluded.native_id, record=excluded.record
             WHERE chats.record <> excluded.record",
                rusqlite::params![chat.id, remote, bytes],
            )
            .map_err(failure)?;
        Ok(())
    }

    pub fn load_chats(&self) -> Result<Vec<ChatRecord>, HistoryError> {
        let db = self.db.lock().unwrap();
        let mut q = db
            .prepare("SELECT record FROM chats ORDER BY rowid DESC")
            .map_err(failure)?;
        let rows = q
            .query_map([], |r| r.get::<_, Vec<u8>>(0))
            .map_err(failure)?;
        rows.map(|row| serde_json::from_slice(&row.map_err(failure)?).map_err(failure))
            .collect()
    }

    // Insert only newly discovered metadata. Never overwrite drafts, names or transcripts.
    pub fn cache_history(&self, rows: Vec<ChatRecord>) -> Result<Vec<ChatRecord>, HistoryError> {
        let mut db = self.db.lock().unwrap();
        let tx = db.transaction().map_err(failure)?;
        let mut added = Vec::new();
        {
            let mut insert = tx
                .prepare(
                    "INSERT INTO chats(id,native_id,record)
                 SELECT ?1,?2,?3 WHERE NOT EXISTS
                 (SELECT 1 FROM archived_sessions WHERE native_id=?2)
                 ON CONFLICT(native_id) DO NOTHING",
                )
                .map_err(failure)?;
            // load_chats sorts by descending rowid, as does the ACP list by update time.
            for row in rows.into_iter().rev() {
                let Some(native) = &row.native else { continue };
                let bytes = serde_json::to_vec(&row).map_err(failure)?;
                if insert
                    .execute(rusqlite::params![
                        row.id,
                        row.provider.storage_key(&native.session_id),
                        bytes
                    ])
                    .map_err(failure)?
                    == 1
                {
                    added.push(row);
                }
            }
        }
        tx.commit().map_err(failure)?;
        added.reverse();
        Ok(added)
    }

    pub fn remove_chat(&self, id: String) -> Result<(), HistoryError> {
        let mut db = self.db.lock().unwrap();
        let tx = db.transaction().map_err(failure)?;
        tx.execute(
            "INSERT OR IGNORE INTO archived_sessions(native_id)
                    SELECT native_id FROM chats WHERE id=?1 AND native_id IS NOT NULL",
            [&id],
        )
        .map_err(failure)?;
        tx.execute("DELETE FROM chats WHERE id=?1", [id])
            .map_err(failure)?;
        tx.commit().map_err(failure)
    }
    pub fn select_chat(&self, id: String) -> Result<(), HistoryError> {
        self.db
            .lock()
            .unwrap()
            .execute(
                "INSERT OR REPLACE INTO chat_selection(slot,id) VALUES(1,?1)",
                [id],
            )
            .map_err(failure)?;
        Ok(())
    }
    pub fn selected_chat(&self) -> Option<String> {
        self.db
            .lock()
            .unwrap()
            .query_row("SELECT id FROM chat_selection WHERE slot=1", [], |r| {
                r.get(0)
            })
            .ok()
    }
}

pub fn same_dir(a: &str, b: &str) -> bool {
    match (Path::new(a).canonicalize(), Path::new(b).canonicalize()) {
        (Ok(a), Ok(b)) => a == b && a.is_dir(),
        _ => false,
    }
}

impl Engine {
    fn fetch_catalog(&self, list: bool) -> Result<Vec<HistoryEntry>, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime
            .block_on(self.catalog.fetch(exe, list))
            .map_err(failure)
    }
}

#[uniffi::export]
impl Engine {
    // Called off the main actor. A history reader never submits a prompt or grants permission.
    pub fn prepare_cli(&self) -> Result<(), HistoryError> {
        self.fetch_catalog(false).map(|_| ())
    }

    pub fn discover_catalog(&self) -> Result<super::SessionCatalog, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime
            .block_on(self.catalog.probe_session_catalog(exe))
            .map_err(failure)
    }

    pub fn list_history(&self) -> Result<Vec<HistoryEntry>, HistoryError> {
        self.fetch_catalog(true)
    }

    pub fn fork_session(&self, source: NativeSession) -> Result<NativeSession, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime.block_on(async {
            timeout(Duration::from_secs(45), session::fork(exe, &source))
                .await
                .map_err(|_| failure("创建分支超时，请先刷新会话列表确认结果。"))?
                .map_err(failure)
        })
    }

    pub fn read_history(&self, native: NativeSession) -> Result<HistoryReplay, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime.block_on(async {
            timeout(Duration::from_secs(45), session::read(exe, &native))
                .await
                .map_err(|_| failure("读取 CLI 历史超时"))?
        })
    }
}

// Replay is a complete transcript. Preserve local-only details on matching turns
// and append only new CLI turns. Never truncate the cache on an incomplete replay.
#[uniffi::export]
pub fn reconcile_history(
    local: Vec<Output>,
    remote: Vec<Output>,
) -> Result<Vec<Output>, HistoryError> {
    fn prompts(blocks: &[Output]) -> Vec<(usize, &str)> {
        blocks
            .iter()
            .enumerate()
            .filter_map(|(i, b)| match b {
                Output::Prompt { text, .. } => Some((i, text.trim())),
                _ => None,
            })
            .collect()
    }
    let old = prompts(&local);
    let new = prompts(&remote);
    if new.len() < old.len() || old.iter().zip(&new).any(|(a, b)| a.1 != b.1) {
        return Err(failure("CLI 回放与本地记录不一致，已保留本地记录。"));
    }
    if old.is_empty() {
        return Ok(remote);
    }
    let mut result = Vec::new();
    for (i, (start, _)) in new.iter().enumerate() {
        let end = new.get(i + 1).map_or(remote.len(), |v| v.0);
        let incoming = &remote[*start..end];
        if let Some((from, _)) = old.get(i) {
            let until = old.get(i + 1).map_or(local.len(), |v| v.0);
            let saved = &local[*from..until];
            let text = |blocks: &[Output]| {
                blocks
                    .iter()
                    .filter_map(|b| match b {
                        Output::Text { text } => Some(text.as_str()),
                        _ => None,
                    })
                    .collect::<String>()
            };
            let before = text(saved);
            let after = text(incoming);
            if after.len() > before.len() && after.starts_with(&before) {
                result.push(saved[0].clone());
                result.extend_from_slice(&incoming[1..]);
            } else {
                result.extend_from_slice(saved);
            }
        } else {
            result.extend_from_slice(incoming)
        }
    }
    Ok(result)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn prompt(s: &str) -> Output {
        Output::Prompt {
            text: s.into(),
            files: vec![],
        }
    }
    fn reply(s: &str) -> Output {
        Output::Text { text: s.into() }
    }

    #[test]
    fn refresh_completes_partial_and_keeps_repeated_prompts_distinct() {
        let local = vec![prompt("a"), reply("he")];
        let replay = vec![prompt("a"), reply("hello"), prompt("a"), reply("again")];
        let merged = reconcile_history(local, replay.clone()).unwrap();
        assert_eq!(merged, replay);
        assert_eq!(reconcile_history(merged, replay.clone()).unwrap(), replay);
    }

    #[test]
    fn legacy_tool_records_deserialize_cleanly() {
        let raw = r#"{
            "id": "chat-1",
            "title": "Legacy",
            "project": "Sololab",
            "model": "gpt",
            "native": null,
            "draft": "",
            "files": [],
            "blocks": [
                {"Prompt": {"text": "hi", "files": []}},
                {"Tool": {"title": "编辑 a.txt", "status": "completed"}},
                {"Text": {"text": "done"}}
            ],
            "interrupted": false
        }"#;
        let parsed: ChatRecord = serde_json::from_str(raw).unwrap();
        assert_eq!(parsed.blocks.len(), 3);
        assert!(matches!(
            &parsed.blocks[1],
            Output::Tool {
                title,
                status: crate::ToolStatus::Completed,
                kind: crate::ToolKind::Other,
                diffs,
                ..
            } if title == "编辑 a.txt" && diffs.is_empty()
        ));
    }

    #[test]
    fn refuses_to_overwrite_divergent_or_incomplete_history() {
        let local = vec![prompt("a"), reply("yes")];
        assert!(reconcile_history(local.clone(), vec![]).is_err());
        assert!(reconcile_history(local, vec![prompt("b")]).is_err());
    }
}
