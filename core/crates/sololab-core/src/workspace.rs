//! Atomic project and sidebar snapshots. Legacy UserDefaults data is read once.
use rusqlite::{Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::{collections::HashSet, path::Path, sync::Mutex};

#[derive(uniffi::Record, Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct FolderRecord {
    pub name: String,
    pub path: String,
    pub folder_tint: String,
    pub is_pinned: bool,
}

#[derive(uniffi::Enum, Clone, Serialize, Deserialize, Hash, Eq, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub enum RowKey {
    Folder {
        #[serde(rename = "_0")]
        name: String,
    },
    Chat {
        #[serde(rename = "_0")]
        id: String,
    },
}

#[derive(uniffi::Record, Default, Serialize, Deserialize)]
pub struct WorkspaceLayout {
    #[serde(default)]
    pub folders: Vec<FolderRecord>,
    pub order: Vec<RowKey>,
    pub pinned: Vec<RowKey>,
    // Missing in older snapshots. An empty list explicitly collapses every project.
    #[serde(default)]
    #[uniffi(default = None)]
    pub expanded_projects: Option<Vec<String>>,
}

#[derive(uniffi::Error, thiserror::Error, Debug)]
pub enum LayoutError {
    #[error("项目与侧栏数据读写失败：{message}")]
    Storage { message: String },
}

fn failure(e: impl std::fmt::Display) -> LayoutError {
    LayoutError::Storage {
        message: e.to_string(),
    }
}

#[derive(uniffi::Object)]
pub struct WorkspaceDb {
    pub(crate) db: Mutex<Connection>,
}

#[uniffi::export]
impl WorkspaceDb {
    #[uniffi::constructor]
    pub fn new(
        path: String,
        legacy_projects: Option<Vec<u8>>,
        legacy_sidebar: Option<Vec<u8>>,
    ) -> Result<Self, LayoutError> {
        if let Some(parent) = Path::new(&path)
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
        {
            std::fs::create_dir_all(parent).map_err(failure)?;
        }
        let mut db = Connection::open(path).map_err(failure)?;
        db.busy_timeout(std::time::Duration::ZERO)
            .map_err(failure)?;
        db.execute_batch(
            "PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS chats (
                id TEXT PRIMARY KEY, native_id TEXT UNIQUE, record BLOB NOT NULL
            );
            CREATE TABLE IF NOT EXISTS archived_sessions (native_id TEXT PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS archived_chats (
                id TEXT PRIMARY KEY, native_id TEXT UNIQUE, archived_at REAL NOT NULL, record BLOB NOT NULL
            );
            CREATE TABLE IF NOT EXISTS chat_selection (slot INTEGER PRIMARY KEY, id TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS workspace_layout (
                id INTEGER PRIMARY KEY CHECK(id=1), snapshot BLOB NOT NULL
            );",
        )
        .map_err(failure)?;
        // Version 0 stored raw Antigravity IDs. Namespace both indexes together;
        // never modify the native ID sent back over ACP.
        let tx = db.transaction().map_err(failure)?;
        let version: i64 = tx
            .pragma_query_value(None, "user_version", |r| r.get(0))
            .map_err(failure)?;
        if version == 0 {
            tx.execute_batch(
                "UPDATE chats SET native_id='agy:' || native_id WHERE native_id IS NOT NULL;
                              UPDATE archived_sessions SET native_id='agy:' || native_id;
                              PRAGMA user_version=1;",
            )
            .map_err(failure)?;
        }
        tx.commit().map_err(failure)?;
        let store = Self { db: Mutex::new(db) };
        if store.load()?.is_none() && (legacy_projects.is_some() || legacy_sidebar.is_some()) {
            let mut initial: WorkspaceLayout = legacy_sidebar
                .as_deref()
                .map(serde_json::from_slice)
                .transpose()
                .map_err(failure)?
                .unwrap_or_default();
            initial.folders = legacy_projects
                .as_deref()
                .map(serde_json::from_slice)
                .transpose()
                .map_err(failure)?
                .unwrap_or_default();
            if legacy_sidebar.is_none() {
                initial.pinned = initial
                    .folders
                    .iter()
                    .filter(|f| f.is_pinned)
                    .map(|f| RowKey::Folder {
                        name: f.name.clone(),
                    })
                    .collect();
            }
            let bytes = serde_json::to_vec(&initial).map_err(failure)?;
            store
                .db
                .lock()
                .unwrap()
                .execute(
                    "INSERT OR IGNORE INTO workspace_layout VALUES(1, ?1)",
                    [bytes],
                )
                .map_err(failure)?;
        }
        Ok(store)
    }

    pub fn load(&self) -> Result<Option<WorkspaceLayout>, LayoutError> {
        let bytes: Option<Vec<u8>> = self
            .db
            .lock()
            .unwrap()
            .query_row(
                "SELECT snapshot FROM workspace_layout WHERE id=1",
                [],
                |row| row.get(0),
            )
            .optional()
            .map_err(failure)?;
        bytes
            .map(|data| serde_json::from_slice(&data).map_err(failure))
            .transpose()
    }

    pub fn save(&self, layout: WorkspaceLayout) -> Result<(), LayoutError> {
        let bytes = serde_json::to_vec(&layout).map_err(failure)?;
        self.db.lock().unwrap().execute(
            "INSERT INTO workspace_layout VALUES(1, ?1) ON CONFLICT(id) DO UPDATE SET snapshot=excluded.snapshot",
            [bytes]
        ).map_err(failure)?;
        Ok(())
    }
}

/// Move within one pin section, preserving positions held by the other section.
#[uniffi::export]
pub fn reorder_sidebar(
    order: Vec<RowKey>,
    pinned: Vec<RowKey>,
    regular: Vec<RowKey>,
    sources: Vec<RowKey>,
    before: Option<RowKey>,
) -> Vec<RowKey> {
    let Some(first) = sources.first() else {
        return order;
    };
    let section = if pinned.contains(first) {
        &pinned
    } else {
        &regular
    };
    let moving: HashSet<_> = sources.into_iter().collect();
    if !moving.iter().all(|id| section.contains(id)) {
        return order;
    }
    let mut rows: Vec<_> = section.iter().filter(|k| !moving.contains(k)).collect();
    let idx = match before {
        None => rows.len(),
        Some(key) => match rows.iter().position(|k| **k == key) {
            Some(i) => i,
            None => return order,
        },
    };
    rows.splice(idx..idx, section.iter().filter(|k| moving.contains(k)));
    if rows.iter().copied().eq(section) {
        return order;
    }
    let mut visible: HashSet<_> = pinned.iter().chain(&regular).collect();
    let existing: HashSet<_> = order.iter().collect();
    let mut merged: Vec<_> = pinned
        .iter()
        .chain(&regular)
        .filter(|id| !existing.contains(id))
        .cloned()
        .collect();
    merged.extend(order.iter().filter(|id| visible.remove(id)).cloned());
    let slots: HashSet<_> = section.iter().collect();
    for (key, new) in merged.iter_mut().filter(|k| slots.contains(*k)).zip(rows) {
        *key = new.clone();
    }
    merged
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn scope_legacy_history_and_archives_once() {
        let path = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let db = Connection::open(&path).unwrap();
        db.execute_batch(
            "CREATE TABLE chats (id TEXT PRIMARY KEY, native_id TEXT UNIQUE, record BLOB NOT NULL);
                          CREATE TABLE archived_sessions (native_id TEXT PRIMARY KEY);
                          INSERT INTO archived_sessions VALUES ('hidden');",
        )
        .unwrap();
        let record = br#"{"id":"local","title":"old","model":"model","native":{"cwd":"/tmp","session_id":"remote"},"draft":"keep","files":[],"blocks":[],"interrupted":false}"#;
        db.execute(
            "INSERT INTO chats VALUES ('local','remote',?1)",
            [record.as_slice()],
        )
        .unwrap();
        drop(db);
        for _ in 0..2 {
            let store = WorkspaceDb::new(path.to_string_lossy().into(), None, None).unwrap();
            let chat = store.load_chats().unwrap().pop().unwrap();
            assert_eq!(chat.provider, crate::Provider::Antigravity);
            assert_eq!(chat.draft, "keep");
            assert_eq!(chat.native.unwrap().session_id, "remote");
            let db = store.db.lock().unwrap();
            let keys: (String, String) = db.query_row(
                "SELECT chats.native_id,archived_sessions.native_id FROM chats,archived_sessions",
                [], |row| Ok((row.get(0)?,row.get(1)?))
            ).unwrap();
            assert_eq!(keys, ("agy:remote".into(), "agy:hidden".into()));
        }
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn import_only_once() {
        let path = std::env::temp_dir().join(uuid::Uuid::new_v4().to_string());
        let key = path.to_string_lossy().to_string();
        let legacy = br#"{"order":[{"folder":{"_0":"a"}}],"pinned":[]}"#.to_vec();
        let db = WorkspaceDb::new(key.clone(), None, Some(legacy.clone())).unwrap();
        assert_eq!(
            db.load().unwrap().unwrap().order,
            [RowKey::Folder { name: "a".into() }]
        );
        db.save(WorkspaceLayout::default()).unwrap();
        drop(db);
        let db = WorkspaceDb::new(key, None, Some(legacy)).unwrap();
        assert!(db.load().unwrap().unwrap().order.is_empty());
        drop(db);
        std::fs::remove_file(path).unwrap();
    }
}
