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
    pub speed: Option<String>,
    #[uniffi(default = None)]
    pub mode_id: Option<String>,
    #[uniffi(default = false)]
    pub can_fork: bool,
    pub catalog: Option<super::SessionCatalog>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum, Serialize, Deserialize)]
pub enum PiBranchStatus {
    AwaitingRecovery,
    Snapshot,
}

#[derive(Clone, uniffi::Record, Serialize, Deserialize)]
pub struct ChatRecord {
    #[serde(default)]
    pub provider: super::Provider,
    pub id: String,
    pub title: String,
    pub project: Option<String>,
    pub model: String,
    #[serde(default)]
    #[uniffi(default = None)]
    pub model_id: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub thought_level: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub speed: Option<String>,
    #[serde(default)]
    #[uniffi(default = None)]
    pub mode_id: Option<String>,
    #[serde(default)]
    #[uniffi(default = false)]
    pub can_fork: bool,
    pub native: Option<NativeSession>,
    pub draft: String,
    pub files: Vec<String>,
    #[serde(
        serialize_with = "serialize_chat_blocks",
        deserialize_with = "deserialize_chat_blocks"
    )]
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
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[uniffi(default = None)]
    pub pi_branch_status: Option<PiBranchStatus>,
}

fn deserialize_chat_blocks<'de, D: serde::Deserializer<'de>>(
    deserializer: D,
) -> Result<Vec<Output>, D::Error> {
    let mut blocks = Vec::deserialize(deserializer)?;
    super::browser::finish_tools(&mut blocks);
    Ok(blocks)
}

// Shared by normal saves, imported history and archives, including Swift round trips.
fn serialize_chat_blocks<S: serde::Serializer>(
    blocks: &[Output],
    serializer: S,
) -> Result<S::Ok, S::Error> {
    use serde::ser::SerializeSeq;
    let mut seq = serializer.serialize_seq(Some(blocks.len()))?;
    for block in blocks {
        match block {
            Output::Tool {
                id, title, status, ..
            } if title == super::browser::TOOL_TITLE => {
                seq.serialize_element(&super::browser::tool(id.clone(), *status, vec![]))?
            }
            _ => seq.serialize_element(block)?,
        }
    }
    seq.end()
}

#[derive(Clone, uniffi::Record, Serialize, Deserialize)]
pub struct ArchivedChatRecord {
    pub chat: ChatRecord,
    pub archived_at: f64,
}

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum HistoryError {
    #[error("已在另一个应用中打开，请先在那边关闭会话，才能在这里继续。")]
    InUse,
    #[error("检测到 Pi 会话分支发生变化，已保留本地记录。")]
    PiBranchChanged,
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
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .ok()
            .map_or(0.0, |d| d.as_secs_f64());
        {
            let mut insert = tx
                .prepare(
                    "INSERT INTO chats(id,native_id,record)
                 SELECT ?1,?2,?3 WHERE NOT EXISTS
                 (SELECT 1 FROM archived_sessions WHERE native_id=?2)
                 ON CONFLICT(native_id) DO NOTHING",
                )
                .map_err(failure)?;
            let mut backfill_archived = tx
                .prepare(
                    "INSERT INTO archived_chats(id,native_id,archived_at,record)
                 SELECT ?1,?2,?3,?4 WHERE EXISTS
                 (SELECT 1 FROM archived_sessions WHERE native_id=?2)
                 ON CONFLICT(native_id) DO NOTHING",
                )
                .map_err(failure)?;
            // load_chats sorts by descending rowid, as does the ACP list by update time.
            for row in rows.into_iter().rev() {
                let Some(native) = &row.native else { continue };
                let bytes = serde_json::to_vec(&row).map_err(failure)?;
                let key = row.provider.storage_key(&native.session_id);
                if insert
                    .execute(rusqlite::params![&row.id, &key, &bytes])
                    .map_err(failure)?
                    == 1
                {
                    added.push(row);
                } else {
                    backfill_archived
                        .execute(rusqlite::params![&row.id, &key, now, &bytes])
                        .map_err(failure)?;
                }
            }
        }
        tx.commit().map_err(failure)?;
        added.reverse();
        Ok(added)
    }

    pub fn archive_chat(&self, chat: ChatRecord, archived_at: f64) -> Result<(), HistoryError> {
        let mut db = self.db.lock().unwrap();
        let tx = db.transaction().map_err(failure)?;
        let remote = chat
            .native
            .as_ref()
            .map(|n| chat.provider.storage_key(&n.session_id));
        let has_content = chat.native.is_some()
            || !chat.blocks.is_empty()
            || !chat.draft.is_empty()
            || !chat.files.is_empty();
        if has_content {
            let bytes = serde_json::to_vec(&chat).map_err(failure)?;
            if let Some(key) = &remote {
                tx.execute(
                    "INSERT OR IGNORE INTO archived_sessions(native_id) VALUES (?1)",
                    [key],
                )
                .map_err(failure)?;
                tx.execute(
                    "DELETE FROM archived_chats WHERE native_id=?1 AND id<>?2",
                    rusqlite::params![key, &chat.id],
                )
                .map_err(failure)?;
            }
            tx.execute(
                "INSERT INTO archived_chats(id,native_id,archived_at,record) VALUES(?1,?2,?3,?4)
                 ON CONFLICT(id) DO UPDATE SET native_id=excluded.native_id, archived_at=excluded.archived_at, record=excluded.record",
                rusqlite::params![&chat.id, &remote, archived_at, bytes],
            )
            .map_err(failure)?;
        }
        tx.execute("DELETE FROM chats WHERE id=?1", [&chat.id])
            .map_err(failure)?;
        tx.commit().map_err(failure)
    }

    pub fn load_archived_chats(&self) -> Result<Vec<ArchivedChatRecord>, HistoryError> {
        let db = self.db.lock().unwrap();
        let mut q = db
            .prepare("SELECT archived_at, record FROM archived_chats ORDER BY archived_at DESC, rowid DESC")
            .map_err(failure)?;
        let rows = q
            .query_map([], |r| Ok((r.get::<_, f64>(0)?, r.get::<_, Vec<u8>>(1)?)))
            .map_err(failure)?;
        rows.map(|row| {
            let (archived_at, bytes) = row.map_err(failure)?;
            let chat: ChatRecord = serde_json::from_slice(&bytes).map_err(failure)?;
            Ok(ArchivedChatRecord { chat, archived_at })
        })
        .collect()
    }

    pub fn unarchive_chat(&self, id: String) -> Result<Option<ChatRecord>, HistoryError> {
        use rusqlite::OptionalExtension;
        let mut db = self.db.lock().unwrap();
        let tx = db.transaction().map_err(failure)?;
        let found: Option<(Option<String>, Vec<u8>)> = tx
            .query_row(
                "SELECT native_id, record FROM archived_chats WHERE id=?1",
                [&id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()
            .map_err(failure)?;
        let Some((native_id, bytes)) = found else {
            return Ok(None);
        };
        let chat: ChatRecord = serde_json::from_slice(&bytes).map_err(failure)?;
        tx.execute("DELETE FROM archived_chats WHERE id=?1", [&id])
            .map_err(failure)?;
        if let Some(key) = &native_id {
            tx.execute("DELETE FROM archived_sessions WHERE native_id=?1", [key])
                .map_err(failure)?;
            tx.execute(
                "DELETE FROM chats WHERE native_id=?1 AND id<>?2",
                rusqlite::params![key, &id],
            )
            .map_err(failure)?;
        }
        tx.execute(
            "INSERT INTO chats(id,native_id,record) VALUES(?1,?2,?3)
             ON CONFLICT(id) DO UPDATE SET native_id=excluded.native_id, record=excluded.record",
            rusqlite::params![&id, &native_id, bytes],
        )
        .map_err(failure)?;
        tx.commit().map_err(failure)?;
        Ok(Some(chat))
    }

    pub fn delete_chat_without_archive(
        &self,
        id: String,
        provider: super::Provider,
        native_session_id: Option<String>,
    ) -> Result<(), HistoryError> {
        let mut db = self.db.lock().unwrap();
        let tx = db.transaction().map_err(failure)?;
        tx.execute("DELETE FROM chats WHERE id=?1", [&id])
            .map_err(failure)?;
        if let Some(session_id) = native_session_id {
            let key = provider.storage_key(&session_id);
            tx.execute("DELETE FROM archived_sessions WHERE native_id=?1", [&key])
                .map_err(failure)?;
            tx.execute(
                "DELETE FROM archived_chats WHERE native_id=?1 OR id=?2",
                rusqlite::params![key, &id],
            )
            .map_err(failure)?;
        } else {
            tx.execute("DELETE FROM archived_chats WHERE id=?1", [&id])
                .map_err(failure)?;
        }
        tx.commit().map_err(failure)
    }

    pub fn unarchive_native_id(
        &self,
        provider: super::Provider,
        session_id: String,
    ) -> Result<(), HistoryError> {
        let key = provider.storage_key(&session_id);
        let mut db = self.db.lock().unwrap();
        let tx = db.transaction().map_err(failure)?;
        tx.execute("DELETE FROM archived_sessions WHERE native_id=?1", [&key])
            .map_err(failure)?;
        tx.execute("DELETE FROM archived_chats WHERE native_id=?1", [&key])
            .map_err(failure)?;
        tx.commit().map_err(failure)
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
            .block_on(self.catalog.probe_session_catalog(exe, None))
            .map_err(failure)
    }

    pub fn discover_model(&self, model_id: String) -> Result<super::ModelOption, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime
            .block_on(self.catalog.probe_session_catalog(exe, Some(&model_id)))
            .map_err(failure)?
            .models
            .into_iter()
            .find(|model| model.id == model_id && model.effort.is_some())
            .ok_or_else(|| failure(format!("ACP 未确认所选模型 {model_id}。")))
    }

    pub fn list_history(&self) -> Result<Vec<HistoryEntry>, HistoryError> {
        self.fetch_catalog(true)
    }

    pub fn read_history(&self, native: NativeSession) -> Result<HistoryReplay, HistoryError> {
        self.read_history_checked(native, false)
    }

    pub fn read_history_checked(
        &self,
        native: NativeSession,
        verify_writable: bool,
    ) -> Result<HistoryReplay, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime.block_on(async {
            timeout(
                Duration::from_secs(45),
                session::read(exe, &native, verify_writable),
            )
            .await
            .map_err(|_| failure("读取 CLI 历史超时"))?
        })
    }

    pub fn archive_session(&self, chat_id: String, session_id: String) -> Result<(), HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        let active = self.sessions.lock().unwrap().remove(&chat_id);
        self.runtime.block_on(async {
            if let Some(session) = active {
                drop(session.commands);
                let _ = timeout(Duration::from_secs(5), session.worker).await;
            }
            self.catalog.archive_session(exe, &session_id).await
        })
    }

    pub fn unarchive_session(&self, session_id: String) -> Result<(), HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime
            .block_on(self.catalog.unarchive_session(exe, &session_id))
    }

    pub fn list_archived_history(&self) -> Result<Vec<HistoryEntry>, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime.block_on(self.catalog.list_archived(exe))
    }

    pub fn read_archived_history(
        &self,
        native: NativeSession,
    ) -> Result<HistoryReplay, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        self.runtime.block_on(async {
            timeout(
                Duration::from_secs(45),
                session::read_archived(exe, &native),
            )
            .await
            .map_err(|_| failure("读取已归档历史超时"))?
        })
    }

    pub fn rewind_session(
        &self,
        id: String,
        native: NativeSession,
        cursor_id: String,
    ) -> Result<(), HistoryError> {
        let trimmed_cursor = cursor_id.trim();
        if trimmed_cursor.is_empty() {
            return Err(failure("缺少有效的回退游标。"));
        }
        let exe = self.program.as_ref().map_err(failure)?;
        let warm_sender = {
            let sessions = self.sessions.lock().unwrap();
            sessions.get(&id).and_then(|s| {
                let state = s.state.lock().unwrap();
                if state.view.running {
                    return Some(Err(failure("请先等待或停止当前运行中的轮次后再回退。")));
                }
                if state.warm_link
                    && state
                        .bound
                        .as_ref()
                        .is_some_and(|b| b.session_id == native.session_id)
                {
                    return Some(Ok(s.commands.clone()));
                }
                None
            })
        };
        if let Some(found) = warm_sender {
            let sender = found?;
            let (tx, rx) = tokio::sync::oneshot::channel();
            if sender
                .try_send(super::Command::Rewind(trimmed_cursor.to_owned(), tx))
                .is_ok()
            {
                return self.runtime.block_on(async {
                    timeout(Duration::from_secs(20), rx)
                        .await
                        .map_err(|_| failure("会话回退超时"))?
                        .map_err(|_| failure("会话连接已关闭，请重试回退"))?
                });
            }
        }
        self.runtime.block_on(async {
            timeout(
                Duration::from_secs(30),
                session::rewind(exe, &native, trimmed_cursor),
            )
            .await
            .map_err(|_| failure("会话回退超时"))?
        })
    }

    pub fn fork_session(
        &self,
        native: NativeSession,
        cursor_id: Option<String>,
    ) -> Result<super::ForkedSession, HistoryError> {
        let exe = self.program.as_ref().map_err(failure)?;
        let clean_cursor = cursor_id
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());
        self.runtime.block_on(async {
            timeout(
                Duration::from_secs(30),
                session::fork(exe, &native, clean_cursor),
            )
            .await
            .map_err(|_| failure("会话分叉超时"))?
        })
    }
}

// Codex replays resource_link blocks as text chunks following the prompt.
// Match only links reconstructed from saved attachments in send order. Inline
// images may be interleaved and do not contribute any text.
fn prompt_matches(saved: &Output, replay: &str) -> bool {
    let Output::Prompt {
        text,
        files,
        local_paths,
        cursor,
    } = saved
    else {
        return false;
    };
    if let Some(expected) = cursor.as_ref().and_then(|c| c.pi_replay_digest.as_deref()) {
        return session::pi::replay_digest(replay) == expected;
    }
    let Some(mut suffix) = replay.strip_prefix(text.trim()) else {
        return false;
    };
    if suffix.is_empty() {
        return true;
    }
    for (name, path) in files.iter().zip(local_paths) {
        let Ok(uri) = url::Url::from_file_path(path) else {
            continue;
        };
        if let Some(rest) = suffix.strip_prefix(&format!("[@{name}]({uri})")) {
            suffix = rest;
            if suffix.is_empty() {
                return true;
            }
        }
    }
    false
}

const REPLAY_MISMATCH: &str = "CLI 回放与本地记录不一致，已保留本地记录。";

// Replay is a complete transcript. Preserve local-only details on matching turns
// and append only new CLI turns. Never truncate the cache on an incomplete replay.
// Local slash-command turns that CLIs execute transiently without persisting to
// session/load replay (e.g. /status, /usage, /mcp) are skipped during matching
// when they contain no tool/plan/decision work.
#[uniffi::export]
pub fn reconcile_history(
    local: Vec<Output>,
    remote: Vec<Output>,
) -> Result<Vec<Output>, HistoryError> {
    reconcile_inner(local, remote, None)
}

#[uniffi::export]
pub fn reconcile_for_provider(
    provider: crate::Provider,
    local: Vec<Output>,
    remote: Vec<Output>,
) -> Result<Vec<Output>, HistoryError> {
    reconcile_inner(local, remote, Some(provider))
}

pub(crate) fn pi_control(name: &str) -> bool {
    matches!(
        name,
        "session"
            | "compact"
            | "autocompact"
            | "export"
            | "name"
            | "queue"
            | "steering"
            | "follow-up"
            | "changelog"
    )
}

// Antigravity can replay an answered questionnaire as one completed call.
// Locally the answer starts a new turn followed by that call's receipt.
// Restore the boundary so subsequent assistant output stays on the answer turn.
fn restore_agy_answers(local: &[Output], remote: &mut Vec<Output>) {
    use crate::ToolStatus::{Completed, InProgress, Pending};
    fn numbered_reply(text: &str, count: usize) -> bool {
        let mut n = 0;
        for line in text.lines() {
            if n > 0 && line.starts_with("  ") {
                continue;
            }
            n += 1;
            if !line
                .strip_prefix(&format!("A{n}: "))
                .is_some_and(|v| !v.trim().is_empty())
            {
                return false;
            }
        }
        n > 0 && n == count
    }

    let mut floor = 0;
    for (i, pair) in local.windows(2).enumerate() {
        let [
            Output::Prompt {
                text,
                files,
                local_paths,
                ..
            },
            receipt @ Output::QuestionSummary {
                id,
                items,
                status: Completed,
                ..
            },
        ] = pair
        else {
            continue;
        };
        if id.is_empty()
            || !files.is_empty()
            || !local_paths.is_empty()
            || !numbered_reply(text, items.len())
        {
            continue;
        }
        let previous = local[..i]
            .iter()
            .rev()
            .find(|b| !matches!(b, Output::Text { .. }));
        if !matches!(previous, Some(Output::QuestionSummary { id: pending_id, items: questions, status: Pending | InProgress, .. }) if pending_id == id && questions == items)
        {
            continue;
        }
        let Some(offset) = remote[floor..].iter().position(|b| b == receipt) else {
            continue;
        };
        let pos = floor + offset;
        floor = pos + 1;
        // Leave explicit answer turns and ambiguous duplicate receipts alone.
        if remote[..pos]
            .last()
            .is_some_and(|b| prompt_matches(b, text.trim()))
            || remote[floor..]
                .iter()
                .find(|b| matches!(b, Output::Prompt { .. }))
                .is_some_and(|b| prompt_matches(b, text.trim()))
            || remote[floor..].contains(receipt)
        {
            continue;
        }
        remote.insert(pos, pair[0].clone());
        floor += 1;
    }
}

fn reconcile_inner(
    local: Vec<Output>,
    remote: Vec<Output>,
    provider: Option<crate::Provider>,
) -> Result<Vec<Output>, HistoryError> {
    let pi = provider == Some(crate::Provider::Pi);
    let agy = provider == Some(crate::Provider::Antigravity);

    // Antigravity replays the slash command and its argument as separate
    // chunks, collapsing extra spaces at that boundary. Keep the body exact.
    fn agy_command_matches(saved: &str, replay: &str) -> bool {
        let Some((command, args)) = saved.split_once("  ") else {
            return false;
        };
        command.starts_with('/')
            && command.len() > 1
            && !command.contains(char::is_whitespace)
            && replay
                .strip_prefix(command)
                .and_then(|s| s.strip_prefix(' '))
                == Some(args.trim_start_matches(' '))
    }

    struct TurnSpan<'a> {
        start: usize,
        end: usize,
        text: &'a str,
        ephemeral_slash: bool,
        local_command: bool,
    }

    fn slash_command_name(text: &str) -> Option<&str> {
        let rest = text.strip_prefix('/')?;
        let name = rest.split_whitespace().next()?;
        (!name.is_empty()).then_some(name)
    }

    fn is_ephemeral_control_tool(command: Option<&str>, block: &Output, pi: bool) -> bool {
        let Some(cmd) = command else {
            return false;
        };
        let is_ephemeral_cmd = [
            "compact",
            "usage",
            "status",
            "help",
            "skills",
            "mcp",
            "model",
            "rename",
            "clear",
            "logout",
            "context",
            "session-info",
            "session",
            "autocompact",
        ]
        .iter()
        .any(|c| cmd.eq_ignore_ascii_case(c));
        if !(if pi {
            pi_control(cmd)
        } else {
            is_ephemeral_cmd
        }) {
            return false;
        }
        matches!(
            block,
            Output::Tool {
                kind: crate::ToolKind::Other,
                locations,
                diffs,
                terminal_output: None,
                media,
                browser_failure: None,
                ..
            } if locations.is_empty() && diffs.is_empty() && media.is_empty()
        )
    }

    fn collect_turns(blocks: &[Output], pi: bool) -> Vec<TurnSpan<'_>> {
        let positions: Vec<(usize, &str, bool)> = blocks
            .iter()
            .enumerate()
            .filter_map(|(i, b)| match b {
                Output::Prompt {
                    text,
                    files,
                    local_paths,
                    ..
                } => Some((i, text.trim(), files.is_empty() && local_paths.is_empty())),
                _ => None,
            })
            .collect();
        positions
            .iter()
            .enumerate()
            .map(|(idx, &(start, text, no_files))| {
                let end = positions.get(idx + 1).map_or(blocks.len(), |v| v.0);
                let command = slash_command_name(text);
                let has_agent_work = blocks[start + 1..end].iter().any(|b| {
                    if pi && command == Some("export")
                        && matches!(b, Output::Media { payload } if payload.kind == crate::MediaKind::ResourceLink)
                    {
                        return false;
                    }
                    if is_ephemeral_control_tool(command, b, pi) {
                        return false;
                    }
                    matches!(
                        b,
                        Output::Tool { .. }
                            | Output::Plan { .. }
                            | Output::QuestionSummary { .. }
                            | Output::DecisionRecord { .. }
                            | Output::Media { .. }
                    )
                });
                TurnSpan {
                    start,
                    end,
                    text,
                    local_command: pi && no_files && command.is_some()
                        && matches!(&blocks[start], Output::Prompt { cursor: Some(c), .. } if c.pi_local_command),
                    ephemeral_slash: no_files && command.is_some_and(|cmd| !pi || pi_control(cmd)) && !has_agent_work,
                }
            })
            .collect()
    }

    let mut remote = remote;
    if agy {
        restore_agy_answers(&local, &mut remote);
    }
    let old = collect_turns(&local, pi);
    let new = collect_turns(&remote, pi);
    if old.is_empty() {
        return Ok(remote);
    }

    // Pi replays a suffix after a confirmed compaction. Only align when the
    // entire remaining sequence agrees at one unique offset. Never replace
    // the saved prefix, even across subsequent loads of the same session.
    let mut skip = 0;
    if pi
        && !new.is_empty()
        && !prompt_matches(&local[old[0].start], new[0].text)
        && let Some(boundary) = old.iter().rposition(|turn| {
            matches!(
                &local[turn.start], Output::Prompt { cursor: Some(c), .. } if c.pi_compacted
            )
        })
    {
        let mut candidates = (1..=boundary).filter(|&index| {
            // The first retained turn must itself be a real replay anchor.
            // Between anchors Pi omits confirmed extension dialogs and controls.
            if !prompt_matches(&local[old[index].start], new[0].text) {
                return false;
            }
            let mut next = 1;
            old[index + 1..].iter().all(|saved| {
                if next < new.len() && prompt_matches(&local[saved.start], new[next].text) {
                    next += 1;
                    true
                } else {
                    saved.local_command || saved.ephemeral_slash
                }
            })
        });
        if let Some(offset) = candidates.next()
            && candidates.next().is_none()
        {
            skip = offset;
        }
    }

    let mut matched_old: Vec<Option<usize>> = vec![None; new.len()];
    // An ACP-confirmed dialog can leave no Pi message. Keep its original
    // prompt and decision receipt at the same position in the local timeline.
    let mut local_only = vec![Vec::<usize>::new(); new.len() + 1];
    let mut ni = 0;
    for (oi, old_turn) in old.iter().enumerate().skip(skip) {
        if ni < new.len()
            && (prompt_matches(&local[old_turn.start], new[ni].text)
                || (agy && agy_command_matches(old_turn.text, new[ni].text)))
        {
            matched_old[ni] = Some(oi);
            ni += 1;
        } else if old_turn.local_command {
            local_only[ni].push(oi);
        } else if old_turn.ephemeral_slash {
            continue;
        } else if pi
            && ni < new.len()
            && !new[ni].text.is_empty()
            && !old_turn.text.starts_with(new[ni].text)
            && matches!(&local[old_turn.start], Output::Prompt { files, .. } if files.is_empty())
        {
            // Distinct user prompts at the same position indicate a branch.
            // Missing tails, partial text and altered file content do not.
            return Err(HistoryError::PiBranchChanged);
        } else {
            return Err(failure(REPLAY_MISMATCH));
        }
    }

    fn merge_prompt_cursor(saved_prompt: &Output, incoming_prompt: Option<&Output>) -> Output {
        let mut out = saved_prompt.clone();
        if let (
            Output::Prompt {
                cursor: saved_cursor,
                ..
            },
            Some(Output::Prompt {
                cursor: Some(remote_cursor),
                ..
            }),
        ) = (&mut out, incoming_prompt)
        {
            let mut merged = saved_cursor.clone().unwrap_or_default();
            if remote_cursor.rewind_cursor_id.is_some() {
                merged
                    .rewind_cursor_id
                    .clone_from(&remote_cursor.rewind_cursor_id);
            }
            if remote_cursor.fork_cursor_id.is_some() {
                merged
                    .fork_cursor_id
                    .clone_from(&remote_cursor.fork_cursor_id);
            }
            if !merged.is_empty() {
                *saved_cursor = Some(merged);
            }
        }
        out
    }

    let mut result = if skip == 0 {
        Vec::new()
    } else {
        local[..old[skip].start].to_vec()
    };
    for (i, new_turn) in new.iter().enumerate() {
        for &oi in &local_only[i] {
            result.extend_from_slice(&local[old[oi].start..old[oi].end]);
        }
        let incoming = &remote[new_turn.start..new_turn.end];
        if let Some(oi) = matched_old[i] {
            let old_turn = &old[oi];
            let saved = &local[old_turn.start..old_turn.end];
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
            let merged_head = merge_prompt_cursor(&saved[0], incoming.first());
            if after.len() > before.len() && after.starts_with(&before) {
                result.push(merged_head);
                result.extend_from_slice(&incoming[1..]);
            } else {
                result.push(merged_head);
                result.extend_from_slice(&saved[1..]);
            }
        } else {
            result.extend_from_slice(incoming)
        }
    }
    for &oi in &local_only[new.len()] {
        result.extend_from_slice(&local[old[oi].start..old[oi].end]);
    }
    // A failed continuation can leave the sync error in the saved transcript.
    if agy && matches!(result.last(), Some(Output::Note { text }) if text == REPLAY_MISMATCH) {
        result.pop();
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
            local_paths: vec![],
            cursor: None,
        }
    }
    fn reply(s: &str) -> Output {
        Output::Text { text: s.into() }
    }

    #[test]
    fn agy_replay_restores_only_confirmed_questionnaire_turns() {
        use crate::ToolStatus::{Completed, Pending};
        let question = |id: &str, status| Output::QuestionSummary {
            id: id.into(),
            title: "Run ask_question".into(),
            status,
            items: vec![crate::QuestionPromptItem {
                question: "Which?".into(),
                options: vec![],
                answer: None,
                multi_select: false,
            }],
        };
        let agy = crate::Provider::Antigravity;
        let answer = prompt("A1: first\n  second");
        let mut local = vec![prompt("start")];
        let mut remote = local.clone();
        for id in ["one", "two"] {
            local.extend([
                question(id, Pending),
                reply("Which?"),
                answer.clone(),
                question(id, Completed),
            ]);
            remote.push(question(id, Completed));
        }
        let mut expected = local.clone();
        expected.push(reply("done"));
        remote.push(reply("done"));
        let check = |saved, replay| reconcile_for_provider(agy, saved, replay);
        assert_eq!(check(local.clone(), remote.clone()).unwrap(), expected);
        assert_eq!(check(expected.clone(), remote.clone()).unwrap(), expected);
        assert_eq!(check(expected.clone(), expected.clone()).unwrap(), expected);
        assert!(reconcile_history(local.clone(), remote.clone()).is_err());
        for incorrect in [question("other", Completed), question("two", Pending)] {
            let mut changed = remote.clone();
            changed[2] = incorrect;
            assert!(check(local.clone(), changed).is_err());
        }
        let mut missing = remote.clone();
        missing.remove(2);
        assert!(check(local.clone(), missing).is_err());
        let mut ordinary = local.clone();
        ordinary[3] = prompt("unrelated");
        assert!(check(ordinary, remote.clone()).is_err());
        local.push(prompt("next"));
        assert!(check(local, remote).is_err());
    }

    #[test]
    fn agy_replay_only_normalizes_spaces_after_slash_command() {
        let saved = vec![
            prompt("/grill-me  规划  右侧栏"),
            Output::QuestionSummary {
                id: "q".into(),
                title: "Run ask_question".into(),
                status: crate::ToolStatus::Pending,
                items: vec![],
            },
            reply("问题"),
        ];
        let mut failed = saved.clone();
        failed.push(Output::Note {
            text: REPLAY_MISMATCH.into(),
        });
        let remote = vec![prompt("/grill-me 规划  右侧栏")];
        let agy = crate::Provider::Antigravity;
        assert_eq!(
            reconcile_for_provider(agy, failed, remote.clone()).unwrap(),
            saved
        );
        assert!(reconcile_history(saved.clone(), remote).is_err());
        for changed in [
            "/grill-me 规划 右侧栏",
            "/other 规划  右侧栏",
            "/grill-me 规划",
        ] {
            assert!(reconcile_for_provider(agy, saved.clone(), vec![prompt(changed)]).is_err());
        }
        assert!(reconcile_for_provider(agy, vec![prompt("a  b")], vec![prompt("a b")]).is_err());
    }

    #[test]
    fn pi_compaction_keeps_the_prefix_but_never_guesses_a_branch() {
        let mut saved = vec![prompt("a"), prompt("b"), prompt("c")];
        let replay = vec![prompt("b"), prompt("c"), prompt("d")];
        let check = |local, remote| reconcile_for_provider(crate::Provider::Pi, local, remote);
        assert!(check(saved.clone(), replay.clone()).is_err());
        if let Output::Prompt { cursor, .. } = &mut saved[2] {
            *cursor = Some(crate::PromptCursor {
                pi_compacted: true,
                ..Default::default()
            });
        }
        assert!(check(saved.clone(), vec![prompt("b"), prompt("wrong")]).is_err());
        assert!(check(saved.clone(), vec![]).is_err());
        let mut expected = saved.clone();
        expected.push(prompt("d"));
        assert_eq!(check(saved, replay.clone()).unwrap(), expected);
        assert_eq!(check(expected.clone(), replay).unwrap(), expected);
    }

    #[test]
    fn pi_compaction_preserves_local_dialogs_between_and_after_anchors() {
        let dialog = |compacted| Output::Prompt {
            text: "/choose".into(),
            files: vec![],
            local_paths: vec![],
            cursor: Some(crate::PromptCursor {
                pi_local_command: true,
                pi_compacted: compacted,
                ..Default::default()
            }),
        };
        let saved = vec![
            prompt("old"),
            dialog(false),
            reply("before"),
            prompt("b"),
            dialog(false),
            reply("between"),
            prompt("c"),
            dialog(true),
            reply("after"),
        ];
        let check = |local, remote| reconcile_for_provider(crate::Provider::Pi, local, remote);
        let replay = vec![prompt("b"), prompt("c"), prompt("next")];
        let mut expected = saved.clone();
        expected.push(prompt("next"));
        assert_eq!(check(saved.clone(), replay.clone()).unwrap(), expected);
        assert_eq!(check(expected.clone(), replay).unwrap(), expected);
        assert!(check(saved, vec![prompt("b")]).is_err());
        let repeated = vec![
            prompt("old"),
            prompt("b"),
            dialog(false),
            prompt("b"),
            dialog(true),
        ];
        assert!(check(repeated, vec![prompt("b"), prompt("b")]).is_err());
    }

    #[test]
    fn pi_distinguishes_a_branch_from_truncation_and_other_agents() {
        let local = vec![prompt("same"), reply("ok"), prompt("second question")];
        let branch = vec![prompt("same"), reply("ok"), prompt("different")];
        assert!(matches!(
            reconcile_for_provider(crate::Provider::Pi, local.clone(), branch.clone()),
            Err(HistoryError::PiBranchChanged)
        ));
        assert!(matches!(
            reconcile_for_provider(crate::Provider::Codex, local.clone(), branch),
            Err(HistoryError::Unavailable { .. })
        ));
        for replay in [
            vec![],
            vec![prompt("same")],
            vec![prompt("same"), prompt("second")],
        ] {
            assert!(matches!(
                reconcile_for_provider(crate::Provider::Pi, local.clone(), replay),
                Err(HistoryError::Unavailable { .. })
            ));
        }
    }

    #[test]
    fn pi_replay_skips_only_confirmed_transient_commands() {
        for name in [
            "session",
            "compact",
            "autocompact",
            "export",
            "name",
            "queue",
            "steering",
            "follow-up",
            "changelog",
            "mcp",
            "skill:plan",
            "review",
        ] {
            let local = vec![
                prompt("before"),
                prompt(&format!("/{name} arg")),
                prompt("after"),
            ];
            let remote = vec![prompt("before"), prompt("after")];
            let matched = reconcile_for_provider(crate::Provider::Pi, local, remote);
            assert_eq!(
                matched.is_ok(),
                !matches!(name, "mcp" | "skill:plan" | "review")
            );
        }
    }

    #[test]
    fn legacy_prompt_labels_do_not_grant_local_preview_access() {
        let legacy = r#"{"Prompt":{"text":"hi","files":["/tmp/picture.png"]}}"#;
        let prompt: Output = serde_json::from_str(legacy).unwrap();
        assert!(matches!(prompt, Output::Prompt { local_paths, .. } if local_paths.is_empty()));
    }

    #[test]
    fn codex_resource_links_match_only_saved_attachments() {
        let saved = Output::Prompt {
            text: "看录屏".into(),
            files: vec!["image.png".into(), "录屏 1.mov".into(), "b.pdf".into()],
            local_paths: vec![
                "/tmp/image.png".into(),
                "/tmp/录屏 1.mov".into(),
                "/tmp/b.pdf".into(),
            ],
            cursor: None,
        };
        let link = "[@录屏 1.mov](file:///tmp/%E5%BD%95%E5%B1%8F%201.mov)";
        let replay = format!("看录屏{link}[@b.pdf](file:///tmp/b.pdf)");
        let merged = reconcile_history(
            vec![saved.clone(), reply("ok")],
            vec![prompt(&replay), reply("ok"), prompt("next")],
        )
        .unwrap();
        assert_eq!(merged, vec![saved.clone(), reply("ok"), prompt("next")]);
        for changed in [
            replay.replace("看录屏", "看"),
            replay.replace("/tmp/", "/other/"),
            replay.replace("@录屏", "@视频"),
            format!("{replay} extra"),
            format!("{replay}{link}"),
        ] {
            assert!(reconcile_history(vec![saved.clone()], vec![prompt(&changed)]).is_err());
        }
        assert!(reconcile_history(vec![prompt("看录屏")], vec![prompt(&replay)]).is_err());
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

    #[test]
    fn skips_unpersisted_ephemeral_slash_commands_and_recovers_history() {
        let note = Output::Note {
            text: "CLI 回放与本地记录不一致，已保留本地记录。".into(),
        };
        let local = vec![
            prompt("a"),
            reply("yes"),
            prompt("/status 他是可以查询的啊"),
            reply("Model: gpt-6.3-astra"),
            note.clone(),
        ];
        let remote = vec![prompt("a"), reply("yes")];
        let merged = reconcile_history(local.clone(), remote.clone()).unwrap();
        assert_eq!(merged, remote);

        // Also works when new remote turns exist after the unpersisted slash command.
        let remote_with_new = vec![prompt("a"), reply("yes"), prompt("next"), reply("ok")];
        let merged_new = reconcile_history(local, remote_with_new.clone()).unwrap();
        assert_eq!(merged_new, remote_with_new);

        // Persisted slash skills present in remote are preserved verbatim.
        let skill_local = vec![prompt("/grill-me plan"), reply("sure")];
        assert_eq!(
            reconcile_history(skill_local.clone(), skill_local.clone()).unwrap(),
            skill_local
        );

        // A slash turn with real tool work must still fail on truncated replay.
        let tool_slash_local = vec![
            prompt("a"),
            reply("yes"),
            prompt("/emil-animate fix"),
            Output::Tool {
                id: "t1".into(),
                kind: crate::ToolKind::Edit,
                title: "edit".into(),
                status: crate::ToolStatus::Completed,
                locations: vec![],
                diffs: vec![],
                terminal_output: None,
                media: vec![],
                subagent: None,
                raw_input_json: None,
                raw_output_json: None,
                browser_failure: None,
                detail: String::new(),
            },
            reply("done"),
        ];
        assert!(reconcile_history(tool_slash_local, remote.clone()).is_err());

        // Built-in /compact with passive control tool_call ("Compact conversation")
        // is skipped on replay even when the CLI replays that tool_call at the end of
        // the previous turn without a /compact user_message_chunk.
        let compact_tool = Output::Tool {
            id: "01a2a1d5-70bd-7442-be59-045f8b82345e".into(),
            kind: crate::ToolKind::Other,
            title: "Compact conversation".into(),
            status: crate::ToolStatus::Completed,
            locations: vec![],
            diffs: vec![],
            terminal_output: None,
            media: vec![],
            subagent: None,
            raw_input_json: None,
            raw_output_json: None,
            browser_failure: None,
            detail: String::new(),
        };
        let polluted_compact_local = vec![
            prompt("a"),
            reply("yes"),
            prompt("/compact"),
            compact_tool.clone(),
            note.clone(),
            note,
        ];
        let remote_with_trailing_compact = vec![prompt("a"), reply("yes"), compact_tool.clone()];
        assert_eq!(
            reconcile_history(
                polluted_compact_local.clone(),
                remote_with_trailing_compact.clone()
            )
            .unwrap(),
            vec![prompt("a"), reply("yes")]
        );
        let remote_with_compact_and_next = vec![
            prompt("a"),
            reply("yes"),
            compact_tool,
            prompt("next"),
            reply("ok"),
        ];
        assert_eq!(
            reconcile_history(polluted_compact_local, remote_with_compact_and_next).unwrap(),
            vec![prompt("a"), reply("yes"), prompt("next"), reply("ok")]
        );

        // /compact containing real side-effectful tool work must still fail on truncated replay.
        let side_effect_compact_local = vec![
            prompt("a"),
            reply("yes"),
            prompt("/compact"),
            Output::Tool {
                id: "t2".into(),
                kind: crate::ToolKind::Execute,
                title: "rm -rf".into(),
                status: crate::ToolStatus::Completed,
                locations: vec![],
                diffs: vec![],
                terminal_output: Some("done".into()),
                media: vec![],
                subagent: None,
                raw_input_json: None,
                raw_output_json: None,
                browser_failure: None,
                detail: String::new(),
            },
        ];
        assert!(reconcile_history(side_effect_compact_local, remote).is_err());
    }

    #[test]
    fn local_archive_roundtrip_and_legacy_backfill() {
        let path = std::env::temp_dir().join(format!("{}.db", uuid::Uuid::new_v4()));
        let db = WorkspaceDb::new(path.to_string_lossy().into(), None, None).unwrap();

        let chat = ChatRecord {
            provider: crate::Provider::Antigravity,
            id: "chat-agy-1".into(),
            title: "归档测试".into(),
            project: Some("Sololab".into()),
            model: "gemini".into(),
            model_id: None,
            thought_level: None,
            speed: None,
            mode_id: None,
            can_fork: false,
            native: Some(NativeSession {
                session_id: "agy-sess-1".into(),
                cwd: "/tmp".into(),
            }),
            draft: "保留草稿".into(),
            files: vec![],
            blocks: vec![prompt("hi"), reply("hello")],
            interrupted: false,
            synced_at: Some("v1".into()),
            source_title: Some("归档测试".into()),
            last_reply_at: Some(123.0),
            usage: vec![],
            pi_branch_status: None,
        };
        db.save_chat(chat.clone()).unwrap();
        assert_eq!(db.load_chats().unwrap().len(), 1);

        // Archive locally: removed from active chats, persisted in archived_chats & skipped by cache_history
        db.archive_chat(chat.clone(), 500.0).unwrap();
        assert!(db.load_chats().unwrap().is_empty());
        let archived = db.load_archived_chats().unwrap();
        assert_eq!(archived.len(), 1);
        assert_eq!(archived[0].chat.id, "chat-agy-1");
        assert_eq!(archived[0].chat.draft, "保留草稿");
        assert_eq!(archived[0].archived_at, 500.0);

        // cache_history must skip archived session
        let added = db.cache_history(vec![chat.clone()]).unwrap();
        assert!(added.is_empty());
        assert!(db.load_chats().unwrap().is_empty());

        // Legacy archived_sessions entry without archived_chats row gets backfilled on cache_history
        {
            let conn = db.db.lock().unwrap();
            conn.execute(
                "INSERT INTO archived_sessions(native_id) VALUES ('agy:legacy-1')",
                [],
            )
            .unwrap();
        }
        let legacy_row = ChatRecord {
            provider: crate::Provider::Antigravity,
            id: "chat-legacy-1".into(),
            title: "旧版归档".into(),
            project: None,
            model: "gemini".into(),
            model_id: None,
            thought_level: None,
            speed: None,
            mode_id: None,
            can_fork: false,
            native: Some(NativeSession {
                session_id: "legacy-1".into(),
                cwd: "/tmp".into(),
            }),
            draft: "".into(),
            files: vec![],
            blocks: vec![],
            interrupted: false,
            synced_at: None,
            source_title: Some("旧版归档".into()),
            last_reply_at: None,
            usage: vec![],
            pi_branch_status: None,
        };
        let added_legacy = db.cache_history(vec![legacy_row]).unwrap();
        assert!(added_legacy.is_empty());
        assert_eq!(db.load_archived_chats().unwrap().len(), 2);

        // Unarchive restores full chat back into chats and removes archive marker
        let restored = db.unarchive_chat("chat-agy-1".into()).unwrap().unwrap();
        assert_eq!(restored.title, "归档测试");
        assert_eq!(restored.blocks.len(), 2);
        assert_eq!(db.load_chats().unwrap().len(), 1);
        assert_eq!(db.load_archived_chats().unwrap().len(), 1);

        // Native-archived Codex chat removed without creating local archive entry
        let codex_chat = ChatRecord {
            provider: crate::Provider::Codex,
            id: "chat-codex-1".into(),
            title: "Codex 会话".into(),
            project: None,
            model: "codex".into(),
            model_id: None,
            thought_level: None,
            speed: None,
            mode_id: None,
            can_fork: false,
            native: Some(NativeSession {
                session_id: "cx-1".into(),
                cwd: "/tmp".into(),
            }),
            draft: "".into(),
            files: vec![],
            blocks: vec![prompt("q")],
            interrupted: false,
            synced_at: None,
            source_title: None,
            last_reply_at: None,
            usage: vec![],
            pi_branch_status: None,
        };
        db.save_chat(codex_chat.clone()).unwrap();
        db.delete_chat_without_archive(
            "chat-codex-1".into(),
            crate::Provider::Codex,
            Some("cx-1".into()),
        )
        .unwrap();
        assert_eq!(db.load_chats().unwrap().len(), 1);
        // Should NOT block re-adding via cache_history once unarchived in Codex
        let readded = db.cache_history(vec![codex_chat]).unwrap();
        assert_eq!(readded.len(), 1);

        let _ = std::fs::remove_file(path);
    }
}
