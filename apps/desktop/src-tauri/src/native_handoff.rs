//! The last Tauri iPhone build's half of the move to Kore Native: a folder in
//! the App Group container that Native imports once.
//!
//! ```text
//! <App Group>/tauri-handoff/
//!   handoff.json                      what is here, with counts to check against
//!   settings.json                     the settings document, as stored
//!   vaults/<n>/.kore/index.sqlite     that vault's chat history, nothing else
//!   vaults/<n>/.kore/chat-attachments/
//!   vaults/<n>/<path>                 files no other place holds, its trash included
//! ```
//!
//! Each `vaults/<n>` is laid out like a vault, so Native reads it with the
//! reader it already has. Which vaults and files go is decided in
//! `@kore/core`; no secret passes through here (Native reads the keychain).
//! The folder is built aside and renamed into place, so Native never sees
//! half of one, and a vault changes only as opening it would change it.

use std::fs;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use rusqlite::Connection;
use serde::{Deserialize, Serialize};

use crate::capture_shared::shared_container_dir;
use crate::error::{AppError, AppResult};
use crate::fs::chat_attachments::CHAT_ATTACHMENTS_DIR;
use crate::fs::vault_copy::{copy_tree, VaultCopyStats};
use crate::settings::SettingsDoc;

const HANDOFF_DIR: &str = "tauri-handoff";
/// Written by Native when everything in the folder is in its own storage.
const IMPORTED_MARKER: &str = "tauri-handoff-imported.json";
const MANIFEST: &str = "handoff.json";
const INDEX: &str = ".kore/index.sqlite";
const VERSION: u32 = 1;
const STAGING_PREFIX: &str = ".tauri-handoff-";
/// What never travels: the backup's repository, what this app rebuilds, and
/// the chats, which go by themselves. Anything else under `.kore` is kept
/// (its trash, conflict copies, transcripts), known to this list or not.
const NEVER: [&str; 10] = [
    ".git",
    CHAT_ATTACHMENTS_DIR,
    INDEX,
    ".kore/index.sqlite-wal",
    ".kore/index.sqlite-shm",
    ".kore/tmp",
    ".kore/sync-base",
    ".kore/meta.json",
    ".kore/workspace.json",
    ".kore/.gitignore",
];

/// A vault to hand over.
#[derive(Debug, Clone, Deserialize)]
pub struct HandoffVault {
    /// The vault's folder on this device.
    root: String,
    name: String,
    /// The vault-relative files to leave out, every other one goes; `None`
    /// hands over the chats alone.
    leave: Option<Vec<String>>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct HandedVault {
    name: String,
    folder: String,
    conversations: u64,
    messages: u64,
    chat_attachments: u64,
    files: u64,
    /// Files left out because Kore Cloud holds them: Native refuses to call
    /// the move complete when it finds no Kore Cloud to fetch them from.
    left: u64,
    /// Entries left behind because they are symlinks.
    symlinks: u64,
}

/// What the folder holds; Native checks its import against these counts.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Handoff {
    version: u32,
    created_ms: u64,
    vaults: Vec<HandedVault>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HandoffStatus {
    /// Whether this build shares a container with Native at all.
    available: bool,
    /// Whether Native says it imported everything.
    imported: bool,
}

/// Write the handoff, replacing one Native has not taken yet.
#[tauri::command]
pub async fn native_handoff_write(vaults: Vec<HandoffVault>) -> AppResult<Handoff> {
    crate::blocking::run_blocking(move || {
        let container = shared_container_dir()
            .ok_or_else(|| AppError::io("this build shares no container with Kore Native"))?;
        write_handoff(&container, &crate::settings::load_settings()?, &vaults)
    })
    .await
}

#[tauri::command]
pub async fn native_handoff_status() -> AppResult<HandoffStatus> {
    crate::blocking::run_blocking(|| Ok(handoff_status(shared_container_dir().as_deref()))).await
}

/// Take back a folder Native has not imported: the notes are being edited
/// here again, and what waits there would be out of date.
#[tauri::command]
pub async fn native_handoff_withdraw() -> AppResult<()> {
    crate::blocking::run_blocking(|| match shared_container_dir() {
        Some(container) => withdraw_handoff(&container),
        None => Ok(()),
    })
    .await
}

fn withdraw_handoff(container: &Path) -> AppResult<()> {
    let target = container.join(HANDOFF_DIR);
    if !target.exists() {
        return Ok(());
    }
    // Renamed first, so Native never reads a folder that is half gone. The
    // name is one the next write sweeps, should this stop midway.
    let leaving = container.join(format!("{STAGING_PREFIX}withdrawn"));
    if leaving.exists() {
        fs::remove_dir_all(&leaving)?;
    }
    fs::rename(&target, &leaving)?;
    Ok(fs::remove_dir_all(&leaving)?)
}

fn write_handoff(
    container: &Path,
    settings: &SettingsDoc,
    vaults: &[HandoffVault],
) -> AppResult<Handoff> {
    sweep_staging(container)?;
    // Dropped, and with it everything half-written, on any error below.
    let staging = tempfile::Builder::new()
        .prefix(STAGING_PREFIX)
        .tempdir_in(container)?;
    let root = staging.path();
    fs::write(root.join("settings.json"), to_json(settings)?)?;
    let mut handed = Vec::with_capacity(vaults.len());
    for (index, vault) in vaults.iter().enumerate() {
        let folder = format!("vaults/{index}");
        handed.push(hand_vault(vault, &root.join(&folder), folder)?);
    }
    let handoff = Handoff {
        version: VERSION,
        created_ms: now_ms(),
        vaults: handed,
    };
    fs::write(root.join(MANIFEST), to_json(&handoff)?)?;

    // Two renames: Native may find no folder for an instant, never a partial one.
    let target = container.join(HANDOFF_DIR);
    let previous = root.with_extension("old");
    if target.exists() {
        fs::rename(&target, &previous)?;
    }
    if let Err(err) = fs::rename(root, &target) {
        if previous.exists() {
            fs::rename(&previous, &target)?;
        }
        return Err(err.into());
    }
    if previous.exists() {
        fs::remove_dir_all(&previous)?;
    }
    Ok(handoff)
}

/// Remove what a write cut short by a crash left beside the handoff.
fn sweep_staging(container: &Path) -> AppResult<()> {
    for entry in fs::read_dir(container)? {
        let entry = entry?;
        if entry
            .file_name()
            .to_string_lossy()
            .starts_with(STAGING_PREFIX)
        {
            fs::remove_dir_all(entry.path())?;
        }
    }
    Ok(())
}

fn hand_vault(vault: &HandoffVault, target: &Path, folder: String) -> AppResult<HandedVault> {
    let root = Path::new(&vault.root).canonicalize()?;
    // A vault not opened since the rename still keeps its chats under the old name.
    kore_index_schema::migrate_legacy_dir(&root)?;
    fs::create_dir_all(target)?;
    let copied = match &vault.leave {
        None => VaultCopyStats::default(),
        Some(leave) => {
            let mut skip = leave.clone();
            skip.extend(NEVER.map(String::from));
            copy_tree(&root, &target.to_string_lossy(), &[], &skip)?.1
        }
    };
    let (conversations, messages) = hand_chats(&root.join(INDEX), &target.join(INDEX))?;
    let source = root.join(CHAT_ATTACHMENTS_DIR);
    let chat_attachments = if source.is_dir() {
        let attachments = target.join(CHAT_ATTACHMENTS_DIR);
        fs::create_dir_all(&attachments)?;
        copy_tree(&source, &attachments.to_string_lossy(), &[], &[])?
            .1
            .files
    } else {
        0
    };
    Ok(HandedVault {
        name: vault.name.clone(),
        folder,
        conversations,
        messages,
        chat_attachments,
        files: copied.files,
        left: vault.leave.as_ref().map_or(0, Vec::len) as u64,
        symlinks: copied.symlinks,
    })
}

/// Copy the two durable chat tables, and only them, into a database of their
/// own. Returns how many conversations and messages went.
fn hand_chats(source: &Path, target: &Path) -> AppResult<(u64, u64)> {
    if !source.is_file() {
        return Ok((0, 0));
    }
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent)?;
    }
    let mut conn = Connection::open(target).map_err(sql)?;
    conn.busy_timeout(std::time::Duration::from_secs(5))
        .map_err(sql)?;
    // Read-only and by path parameter: the vault's own database is never written.
    conn.execute("ATTACH ?1 AS source", [read_only_uri(source)?])
        .map_err(sql)?;
    let tx = conn.transaction().map_err(sql)?;
    let tables: Vec<String> = tx
        .prepare(
            "SELECT sql FROM source.sqlite_master
             WHERE type = 'table' AND name IN ('chat_conversations', 'chat_messages')
             ORDER BY name",
        )
        .map_err(sql)?
        .query_map([], |row| row.get(0))
        .map_err(sql)?
        .collect::<Result<_, _>>()
        .map_err(sql)?;
    // An index from before chats has neither table, and nothing to hand over.
    for table in &tables {
        tx.execute_batch(table).map_err(sql)?;
    }
    let (conversations, messages) = if tables.is_empty() {
        (0, 0)
    } else {
        (
            tx.execute(
                "INSERT INTO main.chat_conversations SELECT * FROM source.chat_conversations",
                [],
            )
            .map_err(sql)?,
            tx.execute(
                "INSERT INTO main.chat_messages SELECT * FROM source.chat_messages",
                [],
            )
            .map_err(sql)?,
        )
    };
    tx.commit().map_err(sql)?;
    Ok((conversations as u64, messages as u64))
}

/// `path` as a read-only SQLite URI (`Connection::open` accepts URIs).
fn read_only_uri(path: &Path) -> AppResult<String> {
    let url = tauri::Url::from_file_path(path)
        .map_err(|()| AppError::io(format!("not an absolute path: {}", path.display())))?;
    Ok(format!("{url}?mode=ro"))
}

/// Reads no more than the marker, so a damaged folder can never bring a
/// vault back that Native already took.
fn handoff_status(container: Option<&Path>) -> HandoffStatus {
    HandoffStatus {
        available: container.is_some(),
        imported: container.is_some_and(|dir| dir.join(IMPORTED_MARKER).is_file()),
    }
}

fn to_json(value: &impl Serialize) -> AppResult<Vec<u8>> {
    serde_json::to_vec_pretty(value).map_err(json)
}

fn json(err: serde_json::Error) -> AppError {
    AppError::io(format!("native handoff: {err}"))
}

fn sql(err: rusqlite::Error) -> AppError {
    AppError::io(format!("native handoff chats: {err}"))
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|since| since.as_millis() as u64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests;
