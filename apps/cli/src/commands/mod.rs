//! The commands. Shared rules live here: stdout carries only data, warnings
//! go to stderr, and the resolving commands (`show`/`path`/`open`/
//! `properties`/`set`/`tag`/`append`) degrade to a file scan when the index
//! is missing or unusable, while the listing commands require it
//! (`require_index`). The writing commands (`capture`, `append`, `new`,
//! `set`, `tag`, `untag`, `done`, `edit`) are atomic and structural — see the
//! crate doc.

pub mod active;
pub mod append;
pub mod backlinks;
pub mod brain;
pub mod canvas;
pub mod capture;
pub mod cloud;
pub mod collection;
pub mod coverage;
pub mod done;
pub mod edit;
pub mod explain;
pub mod grep;
pub mod guide;
pub mod index;
pub mod info;
pub mod library;
pub mod links;
pub mod lint;
pub mod list;
pub mod model;
pub mod neighborhood;
pub mod new;
pub mod open;
pub mod path;
pub mod properties;
pub mod proposals;
pub mod read;
mod reading;
pub mod recent;
pub mod route;
pub(crate) mod script;
pub mod search;
pub mod set;
pub mod show;
pub mod skills;
pub mod sources;
pub mod sync;
pub mod tag;
pub mod tags;
pub mod task;
pub mod tasks;
pub mod today;

mod output;

use std::fmt::Display;
use std::path::Path;

use kore_index_schema::{INDEX_FILE, KORE_DIR};

use crate::error::CliError;
use crate::index::{detect_staleness, open_read_only, IndexOpen, OpenIndex, Staleness};
use crate::note_file::read_note;

pub(crate) fn warn(message: impl Display) {
    eprintln!("kore: warning: {message}");
}

/// The privacy re-check shared by the index-backed commands: the index row
/// said public, but the file's own frontmatter is the truth — a note flagged
/// private after the last index run must not surface. Unreadable, missing,
/// and iCloud-placeholder files fail closed: their current privacy state
/// cannot be proven from disk.
fn still_public_on_disk(root: &Path, rel_path: &str) -> bool {
    read_note(root, rel_path).is_ok()
}

/// Open the index for `show`/`path` resolution; a missing or unusable index
/// is not fatal there — resolution falls back to scanning the files.
fn open_index_for_resolution(root: &Path) -> Option<OpenIndex> {
    match open_read_only(root) {
        IndexOpen::Opened(open) => {
            if open.newer_schema {
                warn("the index schema is newer than this CLI — update Kore");
            }
            Some(open)
        }
        IndexOpen::Missing => None,
        IndexOpen::Unusable(message) => {
            warn(format!("{message}; falling back to a file scan"));
            None
        }
    }
}

/// Open the index for a command that cannot work without it (exit 4 when
/// missing or unusable), warn about a newer schema, and measure staleness
/// (warned once here; the JSON shapes carry it as `stale`).
fn require_index(root: &Path) -> Result<(OpenIndex, Staleness), CliError> {
    let opened = match open_read_only(root) {
        IndexOpen::Opened(opened) => opened,
        IndexOpen::Missing => {
            return Err(CliError::NoIndex(format!(
                "no index at {KORE_DIR}/{INDEX_FILE} — open this graph in Kore to build it"
            )))
        }
        IndexOpen::Unusable(message) => return Err(CliError::NoIndex(message)),
    };
    if opened.newer_schema {
        warn("the index schema is newer than this CLI — update Kore");
    }
    let staleness = detect_staleness(&opened.conn, root)?;
    if staleness.is_stale() {
        warn(format!(
            "the index may be stale ({} file(s) differ from it) — open the graph in Kore to refresh",
            staleness.total()
        ));
    }
    Ok((opened, staleness))
}

/// Resolve a `<note>` argument to an existing, non-private file for a write
/// (dailies must exist too — `capture`/`append` are the commands that
/// create them). Index-assisted when the index is open.
pub(crate) fn resolve_existing(
    root: &Path,
    note_arg: &str,
    conn: Option<&rusqlite::Connection>,
) -> Result<String, CliError> {
    let resolved = crate::resolve::resolve_note(note_arg, root, conn)?;
    if let crate::resolve::ResolvedNote::Daily { date, rel_path } = &resolved {
        if !root.join(rel_path).is_file() {
            return Err(CliError::NotFound(format!(
                "no daily note for {date} ({rel_path})"
            )));
        }
    }
    let rel_path = resolved.rel_path().to_string();
    crate::note_file::ensure_not_private(root, &rel_path)?;
    Ok(rel_path)
}
