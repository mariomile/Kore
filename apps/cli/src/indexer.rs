//! `kore index` — build or refresh `.kore/index.sqlite` without the app.
//!
//! The projection is the desktop app's, not a second implementation: parsing
//! and extraction run in `@kore/core` (the bundled `kore-indexer.mjs`, on
//! [`crate::engine`]), and every row write goes through `kore-index-store`,
//! the same crate the app's Tauri commands call. This module is the host in
//! between: it answers the core's native commands (file listing, note reads,
//! index reads and writes). `kore sources` runs its script under Node instead,
//! over the newline-delimited JSON bridge in
//! `packages/core/src/headless/stdio-bridge.ts` ([`serve`]).
//!
//! The first run on a graph indexes every note; later runs reconcile, reading
//! only files whose mtime moved (so `git pull && kore index` stays cheap).
//! With an [`Embedder`] (`kore index --embed`, the app's model found on this
//! machine) the core then runs its incremental embedding pass over the same
//! bridge, so semantic search stays current without the app; without one the
//! core sees the runtime as uninitialized and leaves the vectors as they are.

use std::io::{BufRead, Write};
use std::path::{Component, Path, PathBuf};

use kore_index_store::embed_write::{apply_chunks, remove_chunks, EmbeddedChunk};
use kore_index_store::query::{open_read_connection, run_query};
use kore_index_store::scan::scan_reconcile;
use kore_index_store::write::{
    apply_notes, clear_index, move_note_rows, remove_notes, set_index_meta,
    set_tag_type_resolutions, touch_notes, IndexedNote, MovedNoteAddress, MtimeTouch,
    TagTypeResolution,
};
use kore_index_store::{FileMeta, StoreError};
use rusqlite::Connection;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::embed::{Embedder, MODEL_ID};
use crate::error::CliError;

/// The only index session a headless run opens; core echoes it on writes.
const GENERATION: u64 = 1;

/// The vault-wide settings file the apps share (`connectors/vault-settings`).
pub(crate) const VAULT_SETTINGS_FILE: &str = ".kore.json";

/// The core caps one `db_query_batch` like the desktop command does.
const DB_QUERY_BATCH_MAX: usize = 32;

/// What one run wrote, for the summary line.
#[derive(Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexStats {
    /// Notes in the graph's listing.
    pub notes: usize,
    /// Note projections (re)written.
    pub written: usize,
    /// Rows dropped because their file is gone.
    pub removed: usize,
    /// Rows moved to a renamed file (matched by frontmatter id).
    pub moved: usize,
    /// Notes whose semantic chunk set was (re)written.
    pub embedded: usize,
}

/// An `AppError`-shaped failure the core can branch on by `kind`.
#[derive(Debug, Serialize)]
pub struct HostError {
    kind: &'static str,
    message: String,
}

impl HostError {
    fn io(message: impl Into<String>) -> Self {
        Self {
            kind: "io",
            message: message.into(),
        }
    }
}

impl From<StoreError> for HostError {
    fn from(err: StoreError) -> Self {
        match err {
            StoreError::Io(message) => Self {
                kind: "io",
                message,
            },
            StoreError::Parse(message) => Self {
                kind: "parse",
                message,
            },
        }
    }
}

impl From<rusqlite::Error> for HostError {
    fn from(err: rusqlite::Error) -> Self {
        Self::io(err.to_string())
    }
}

/// The native side of a headless index session over one graph.
pub struct Host {
    root: PathBuf,
    writer: Connection,
    reader: Connection,
    stats: IndexStats,
    session: Session,
    /// The embedding model file this run may load; loaded into `embedder`
    /// only once the core has something to embed.
    model: Option<PathBuf>,
    embedder: Option<Embedder>,
}

/// What a session may do beyond indexing.
enum Session {
    /// `kore index`: reads notes and writes the index, never a note.
    Index,
    /// `kore sources`: may also write notes. Serves `request` (the CLI's flags
    /// and saved windows) to the core and keeps the `report` it sends back.
    Sources {
        request: Value,
        report: Option<Value>,
    },
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
enum EmbedPurpose {
    Query,
    Document,
}

#[derive(Deserialize)]
struct EmbedTextsArgs {
    texts: Vec<String>,
    purpose: EmbedPurpose,
}

#[derive(Deserialize)]
struct EmbedApplyArgs {
    path: String,
    chunks: Vec<EmbeddedChunk>,
}

#[derive(Deserialize)]
struct WriteArgs {
    path: String,
    contents: String,
}

#[derive(Deserialize)]
struct PathArgs {
    path: String,
}

#[derive(Deserialize)]
struct QueryArgs {
    sql: String,
    params: Vec<Value>,
}

#[derive(Deserialize)]
struct QueryBatchArgs {
    queries: Vec<QueryArgs>,
}

#[derive(Deserialize)]
struct MetaArgs {
    key: String,
    value: String,
}

#[derive(Deserialize)]
struct ApplyArgs {
    note: IndexedNote,
}

#[derive(Deserialize)]
struct ApplyBatchArgs {
    notes: Vec<IndexedNote>,
}

#[derive(Deserialize)]
struct RemoveBatchArgs {
    paths: Vec<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MoveArgs {
    from: String,
    to: String,
    to_address: MovedNoteAddress,
}

#[derive(Deserialize)]
struct TouchArgs {
    entries: Vec<MtimeTouch>,
}

#[derive(Deserialize)]
struct ResolveArgs {
    rows: Vec<TagTypeResolution>,
}

fn parse_args<T: serde::de::DeserializeOwned>(command: &str, args: &Value) -> Result<T, HostError> {
    serde_json::from_value(args.clone()).map_err(|err| HostError {
        kind: "parse",
        message: format!("bad arguments for \"{command}\": {err}"),
    })
}

impl Host {
    /// Open (creating and migrating as needed) the graph's index for writing,
    /// plus a guarded read-only connection for the core's queries.
    pub fn open(root: &Path) -> Result<Self, CliError> {
        let writer = kore_index_schema::open_index_at(root)
            .map_err(|err| CliError::runtime(format!("could not open the index: {err}")))?;
        let reader = open_read_connection(root)
            .map_err(|err| CliError::runtime(format!("could not open the index: {err}")))?;
        Ok(Self {
            root: root.to_path_buf(),
            writer,
            reader,
            stats: IndexStats::default(),
            session: Session::Index,
            model: None,
            embedder: None,
        })
    }

    /// Serve the embedding runtime from the model file at `model`, so the
    /// core's embedding pass can run (`kore index --embed`).
    pub fn with_model(mut self, model: PathBuf) -> Self {
        self.model = Some(model);
        self
    }

    /// The embedding runtime's state, as the app reports it.
    fn embed_status(&self) -> Value {
        if self.embedder.is_some() {
            json!({ "status": "ready", "model": MODEL_ID })
        } else if self.model.is_some() {
            json!({ "status": "unloaded", "model": MODEL_ID })
        } else {
            json!({ "status": "uninitialized" })
        }
    }

    /// Make this a `kore sources` session: it may write notes, and serves
    /// `request` to the core.
    pub fn with_sources(mut self, request: Value) -> Self {
        self.session = Session::Sources {
            request,
            report: None,
        };
        self
    }

    /// What the core's source run reported back, if it got that far.
    pub fn take_report(&mut self) -> Option<Value> {
        match &mut self.session {
            Session::Sources { report, .. } => report.take(),
            Session::Index => None,
        }
    }

    /// What this session has written so far.
    pub fn stats(&self) -> &IndexStats {
        &self.stats
    }

    /// Answer one bridge command as the core reads it: `{"ok": …}` or
    /// `{"error": AppError}`.
    pub fn reply(&mut self, command: &str, args: &Value) -> Value {
        match self.handle(command, args) {
            Ok(value) => json!({ "ok": value }),
            Err(error) => json!({ "error": error }),
        }
    }

    /// Answer one bridge command with its JSON result.
    pub fn handle(&mut self, command: &str, args: &Value) -> Result<Value, HostError> {
        match command {
            "index_open" => Ok(json!(GENERATION)),
            "list_files" => {
                let notes: Vec<FileMeta> = self.note_files();
                self.stats.notes = notes.len();
                Ok(serde_json::to_value(notes).map_err(|err| HostError::io(err.to_string()))?)
            }
            "note_read" => {
                let PathArgs { path } = parse_args(command, args)?;
                Ok(json!(self.read_note(&path)?))
            }
            "note_read_local" => {
                let PathArgs { path } = parse_args(command, args)?;
                Ok(json!({ "kind": "content", "content": self.read_note(&path)? }))
            }
            "db_query" => {
                let QueryArgs { sql, params } = parse_args(command, args)?;
                Ok(json!(run_query(&self.reader, &sql, &params)?))
            }
            "db_query_batch" => {
                let QueryBatchArgs { queries } = parse_args(command, args)?;
                if queries.len() > DB_QUERY_BATCH_MAX {
                    return Err(HostError {
                        kind: "parse",
                        message: format!(
                            "db_query_batch is capped at {DB_QUERY_BATCH_MAX} queries"
                        ),
                    });
                }
                let mut out = Vec::with_capacity(queries.len());
                for query in &queries {
                    out.push(run_query(&self.reader, &query.sql, &query.params)?);
                }
                Ok(json!(out))
            }
            "index_meta_set" => {
                let MetaArgs { key, value } = parse_args(command, args)?;
                set_index_meta(&self.writer, &key, &value)?;
                Ok(Value::Null)
            }
            "index_clear" => {
                clear_index(&self.writer)?;
                Ok(Value::Null)
            }
            "index_apply" => {
                let ApplyArgs { note } = parse_args(command, args)?;
                apply_notes(&mut self.writer, std::slice::from_ref(&note))?;
                self.stats.written += 1;
                Ok(Value::Null)
            }
            "index_apply_batch" => {
                let ApplyBatchArgs { notes } = parse_args(command, args)?;
                apply_notes(&mut self.writer, &notes)?;
                self.stats.written += notes.len();
                Ok(Value::Null)
            }
            "index_remove_batch" => {
                let RemoveBatchArgs { paths } = parse_args(command, args)?;
                remove_notes(&mut self.writer, &paths)?;
                self.stats.removed += paths.len();
                Ok(Value::Null)
            }
            "index_move" => {
                let MoveArgs {
                    from,
                    to,
                    to_address,
                } = parse_args(command, args)?;
                move_note_rows(&mut self.writer, &from, &to, &to_address)?;
                self.stats.moved += 1;
                Ok(Value::Null)
            }
            "index_touch" => {
                let TouchArgs { entries } = parse_args(command, args)?;
                touch_notes(&mut self.writer, &entries)?;
                Ok(Value::Null)
            }
            "index_tag_types_resolve" => {
                let ResolveArgs { rows } = parse_args(command, args)?;
                set_tag_type_resolutions(&mut self.writer, &rows)?;
                Ok(Value::Null)
            }
            "index_reconcile_scan" => {
                let files = self.note_files();
                self.stats.notes = files.len();
                let now_ms = std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map(|elapsed| elapsed.as_millis() as u64)
                    .unwrap_or(0);
                let scan = scan_reconcile(&self.writer, &files, now_ms)?;
                Ok(serde_json::to_value(scan).map_err(|err| HostError::io(err.to_string()))?)
            }
            "embed_status" => Ok(self.embed_status()),
            "embed_ensure" => {
                if let (None, Some(model)) = (&self.embedder, &self.model) {
                    match Embedder::load(model) {
                        Ok(embedder) => self.embedder = Some(embedder),
                        Err(message) => {
                            return Ok(json!({ "status": "failed", "message": message }))
                        }
                    }
                }
                Ok(self.embed_status())
            }
            "embed_texts" => {
                let EmbedTextsArgs { texts, purpose } = parse_args(command, args)?;
                let embedder = self
                    .embedder
                    .as_ref()
                    .ok_or_else(|| HostError::io("this run has no embedding model loaded"))?;
                let vectors = texts
                    .iter()
                    .map(|text| match purpose {
                        EmbedPurpose::Query => embedder.embed_query(text),
                        EmbedPurpose::Document => embedder.embed_document(text),
                    })
                    .collect::<Result<Vec<_>, _>>()
                    .map_err(HostError::io)?;
                Ok(json!(vectors))
            }
            "embed_apply" => {
                let EmbedApplyArgs { path, chunks } = parse_args(command, args)?;
                let tx = self.writer.transaction()?;
                apply_chunks(&tx, &path, &chunks)?;
                tx.commit()?;
                self.stats.embedded += 1;
                Ok(Value::Null)
            }
            "embed_remove" => {
                let PathArgs { path } = parse_args(command, args)?;
                let tx = self.writer.transaction()?;
                remove_chunks(&tx, &path)?;
                tx.commit()?;
                Ok(Value::Null)
            }
            // The vault's shared integration settings (`.kore.json` at the
            // root, the file the apps write), for `kore sources` and the folders
            // the embedding pass keeps out.
            "vault_settings_read" => self.read_vault_settings(),
            "sources_config" => match &self.session {
                Session::Sources { request, .. } => Ok(request.clone()),
                Session::Index => Err(HostError::io("this session runs no sources")),
            },
            "sources_report" => match &mut self.session {
                Session::Sources { report, .. } => {
                    *report = Some(args.clone());
                    Ok(Value::Null)
                }
                Session::Index => Err(HostError::io("this session runs no sources")),
            },
            "note_create" => {
                let WriteArgs { path, contents } = parse_args(command, args)?;
                let absolute = self.writable_note(&path)?;
                match crate::write::atomic_create(&absolute, &contents) {
                    Ok(()) => {
                        Ok(json!({ "kind": "created", "modifiedMs": modified_ms(&absolute) }))
                    }
                    Err(crate::write::CreateError::Exists) => Ok(json!({ "kind": "collision" })),
                    Err(crate::write::CreateError::Other(err)) => {
                        Err(HostError::io(err.to_string()))
                    }
                }
            }
            "note_write" => {
                let WriteArgs { path, contents } = parse_args(command, args)?;
                let absolute = self.writable_note(&path)?;
                crate::write::atomic_write(&absolute, &contents)
                    .map_err(|err| HostError::io(err.to_string()))?;
                Ok(json!(modified_ms(&absolute)))
            }
            other => Err(HostError::io(format!(
                "kore index does not serve \"{other}\""
            ))),
        }
    }

    fn note_files(&self) -> Vec<FileMeta> {
        kore_graph_paths::walk_catalog(&self.root)
            .notes
            .into_iter()
            .map(FileMeta::from)
            .collect()
    }

    /// Resolve a note path the core wants to write. Only a `kore sources`
    /// session writes, and only eligible, symlink-free note paths.
    fn writable_note(&self, path: &str) -> Result<PathBuf, HostError> {
        if matches!(self.session, Session::Index) {
            return Err(HostError::io("kore index never writes notes"));
        }
        crate::note_file::checked_note_path(&self.root, path).map_err(|err| HostError {
            kind: "traversal",
            message: err.to_string(),
        })
    }

    /// The vault-root `.kore.json`; `notFound` when the vault has none.
    fn read_vault_settings(&self) -> Result<Value, HostError> {
        let absolute = match crate::note_file::symlink_free_path(&self.root, VAULT_SETTINGS_FILE) {
            Ok(Some(absolute)) => absolute,
            Ok(None) => {
                return Err(HostError {
                    kind: "traversal",
                    message: format!("refusing to follow a symlink: {VAULT_SETTINGS_FILE}"),
                })
            }
            Err(err) => return Err(HostError::io(format!("{VAULT_SETTINGS_FILE}: {err}"))),
        };
        match std::fs::read_to_string(&absolute) {
            Ok(text) => Ok(json!(text)),
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Err(HostError {
                kind: "notFound",
                message: format!("no {VAULT_SETTINGS_FILE} in this vault"),
            }),
            Err(err) => Err(HostError::io(format!("{VAULT_SETTINGS_FILE}: {err}"))),
        }
    }

    /// Read a graph-relative markdown file. Paths come from the core, which
    /// got them from this host's listing; anything that escapes the graph, or
    /// runs through a symlink at any depth, is refused like the desktop's
    /// `note_read` does.
    fn read_note(&self, path: &str) -> Result<String, HostError> {
        let relative = Path::new(path);
        let escapes = relative
            .components()
            .any(|part| !matches!(part, Component::Normal(_)));
        if path.is_empty() || escapes || !path.ends_with(".md") {
            return Err(HostError {
                kind: "traversal",
                message: format!("not a graph note path: {path}"),
            });
        }
        let not_found = || HostError {
            kind: "notFound",
            message: format!("no such note: {path}"),
        };
        let absolute = match crate::note_file::symlink_free_path(&self.root, path) {
            Ok(Some(absolute)) => absolute,
            Ok(None) => {
                return Err(HostError {
                    kind: "traversal",
                    message: format!("refusing to follow a symlink: {path}"),
                })
            }
            Err(err) => return Err(HostError::io(format!("{path}: {err}"))),
        };
        std::fs::read_to_string(&absolute).map_err(|err| match err.kind() {
            std::io::ErrorKind::NotFound => not_found(),
            _ => HostError::io(format!("{path}: {err}")),
        })
    }
}

fn modified_ms(path: &Path) -> Option<u64> {
    let modified = std::fs::metadata(path).ok()?.modified().ok()?;
    let elapsed = modified.duration_since(std::time::UNIX_EPOCH).ok()?;
    Some(elapsed.as_millis() as u64)
}

#[derive(Deserialize)]
struct Request {
    id: u64,
    command: String,
    #[serde(default)]
    args: Value,
}

/// Serve bridge requests from `requests` until it closes, writing one reply
/// line per request to `replies`.
pub fn serve(
    host: &mut Host,
    requests: impl BufRead,
    mut replies: impl Write,
) -> Result<(), CliError> {
    for line in requests.lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        let request: Request = serde_json::from_str(&line)
            .map_err(|err| CliError::runtime(format!("malformed script request: {err}")))?;
        let mut reply = host.reply(&request.command, &request.args);
        reply["id"] = json!(request.id);
        // A closed pipe means the script exited; its exit status says why.
        if writeln!(replies, "{reply}")
            .and_then(|()| replies.flush())
            .is_err()
        {
            break;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn note(path: &str, text: &str) -> Value {
        json!({
            "path": path, "id": null, "title": "Kore", "titleKey": "kore",
            "pathKey": path, "kind": "note", "dailyDate": null, "isPrivate": false,
            "isPinned": false, "pinnedOrder": null, "hasConflict": false,
            "gistUrl": null, "gistStale": false, "fileHash": "h1", "mtime": 1,
            "text": text, "assetText": "", "preview": text, "links": [], "tags": [],
            "aliases": [], "claims": [], "emails": [], "assets": [], "tasks": [],
            "properties": [], "propertiesText": "", "tagType": null
        })
    }

    #[test]
    fn serves_a_write_then_reads_it_back_through_the_bridge() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir(dir.path().join("notes")).unwrap();
        std::fs::write(dir.path().join("notes/kore.md"), "# Kore\n").unwrap();
        let mut host = Host::open(dir.path()).unwrap();
        let requests = [
            json!({ "id": 1, "command": "index_open", "args": {} }),
            json!({ "id": 2, "command": "note_read", "args": { "path": "notes/kore.md" } }),
            json!({ "id": 3, "command": "index_apply_batch",
                    "args": { "generation": 1, "notes": [note("notes/kore.md", "headless")] } }),
            json!({ "id": 4, "command": "db_query",
                    "args": { "sql": "SELECT path FROM notes", "params": [] } }),
        ]
        .map(|request| request.to_string())
        .join("\n");
        let mut replies = Vec::new();
        serve(&mut host, requests.as_bytes(), &mut replies).unwrap();
        let replies: Vec<Value> = String::from_utf8(replies)
            .unwrap()
            .lines()
            .map(|line| serde_json::from_str(line).unwrap())
            .collect();
        assert_eq!(replies[0], json!({ "id": 1, "ok": 1 }));
        assert_eq!(replies[1], json!({ "id": 2, "ok": "# Kore\n" }));
        assert_eq!(replies[2], json!({ "id": 3, "ok": null }));
        assert_eq!(
            replies[3],
            json!({ "id": 4, "ok": [{ "path": "notes/kore.md" }] })
        );
        assert_eq!(host.stats().written, 1);
    }

    #[test]
    fn without_a_model_the_runtime_is_uninitialized_but_vectors_still_apply() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir(dir.path().join("notes")).unwrap();
        let mut host = Host::open(dir.path()).unwrap();
        assert_eq!(
            host.handle("embed_status", &json!({})).unwrap(),
            json!({ "status": "uninitialized" })
        );
        assert!(host
            .handle(
                "embed_texts",
                &json!({ "texts": ["a"], "purpose": "document" })
            )
            .is_err());
        host.handle(
            "index_apply_batch",
            &json!({ "generation": 1, "notes": [note("notes/kore.md", "headless")] }),
        )
        .unwrap();
        let chunk = json!({
            "heading": null, "posFrom": 0, "posTo": 8, "text": "headless",
            "contentHash": "c1", "modelId": MODEL_ID,
            "vector": vec![0.0_f32; crate::embed::DIMENSIONS],
        });
        let count = |host: &mut Host| {
            host.handle(
                "db_query",
                &json!({ "sql": "SELECT note_path FROM embedding_chunks", "params": [] }),
            )
            .unwrap()
        };
        host.handle(
            "embed_apply",
            &json!({ "path": "notes/kore.md", "chunks": [chunk], "generation": 1 }),
        )
        .unwrap();
        assert_eq!(count(&mut host), json!([{ "note_path": "notes/kore.md" }]));
        assert_eq!(host.stats().embedded, 1);
        host.handle(
            "embed_remove",
            &json!({ "path": "notes/kore.md", "generation": 1 }),
        )
        .unwrap();
        assert_eq!(count(&mut host), json!([]));
    }

    #[test]
    fn writes_notes_only_in_a_sources_session_and_never_clobbers() {
        let dir = tempfile::tempdir().unwrap();
        let args = json!({ "path": "Readwise/Books/A.md", "contents": "one\n", "generation": 1 });
        let mut index = Host::open(dir.path()).unwrap();
        assert!(index.handle("note_create", &args).is_err());

        let mut host = Host::open(dir.path())
            .unwrap()
            .with_sources(json!({ "only": null, "since": null, "state": {} }));
        let created = host.handle("note_create", &args).unwrap();
        assert_eq!(created["kind"], "created");
        let again = host
            .handle(
                "note_create",
                &json!({ "path": "Readwise/Books/A.md", "contents": "two\n" }),
            )
            .unwrap();
        assert_eq!(again["kind"], "collision");
        host.handle(
            "note_write",
            &json!({ "path": "Readwise/Books/A.md", "contents": "three\n" }),
        )
        .unwrap();
        let read = host
            .handle("note_read", &json!({ "path": "Readwise/Books/A.md" }))
            .unwrap();
        assert_eq!(read, json!("three\n"));
        let escape = host
            .handle("note_write", &json!({ "path": "../x.md", "contents": "" }))
            .unwrap_err();
        assert_eq!(escape.kind, "traversal");
    }

    #[test]
    fn serves_the_vault_settings_file() {
        let dir = tempfile::tempdir().unwrap();
        let mut host = Host::open(dir.path()).unwrap();
        let missing = host.handle("vault_settings_read", &json!({})).unwrap_err();
        assert_eq!(missing.kind, "notFound");
        std::fs::write(dir.path().join(".kore.json"), "{\"integrations\":{}}\n").unwrap();
        let read = host.handle("vault_settings_read", &json!({})).unwrap();
        assert_eq!(read, json!("{\"integrations\":{}}\n"));
    }

    #[test]
    fn refuses_reads_outside_the_graph_and_names_missing_notes() {
        let dir = tempfile::tempdir().unwrap();
        let mut host = Host::open(dir.path()).unwrap();
        let escape = host
            .handle("note_read", &json!({ "path": "../secret.md" }))
            .unwrap_err();
        assert_eq!(escape.kind, "traversal");
        let missing = host
            .handle("note_read", &json!({ "path": "notes/gone.md" }))
            .unwrap_err();
        assert_eq!(missing.kind, "notFound");
        let write = host
            .handle(
                "db_query",
                &json!({ "sql": "DELETE FROM notes", "params": [] }),
            )
            .unwrap_err();
        assert_eq!(write.kind, "io");
    }

    #[cfg(unix)]
    #[test]
    fn refuses_reads_through_a_symlinked_directory() {
        let outside = tempfile::tempdir().unwrap();
        std::fs::create_dir(outside.path().join("assets")).unwrap();
        std::fs::write(outside.path().join("assets/photo.png.kore.md"), "secret").unwrap();
        let dir = tempfile::tempdir().unwrap();
        std::os::unix::fs::symlink(outside.path(), dir.path().join("linked")).unwrap();
        let mut host = Host::open(dir.path()).unwrap();
        let linked = host
            .handle(
                "note_read_local",
                &json!({ "path": "linked/assets/photo.png.kore.md" }),
            )
            .unwrap_err();
        assert_eq!(linked.kind, "traversal");
    }
}
