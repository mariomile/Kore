//! `kore show <note>` — resolve by date, path, id, title, or alias and print
//! the raw markdown. Index-assisted when the index is present; file-scan
//! fallback when it isn't (the command works with no index at all).
//! `--max-tokens` reads a long note a page at a time ([`crate::budget`]).

use crate::budget::{page, Page};
use crate::commands::output::{print_content, print_json, NoteJson};
use crate::commands::reading::{AroundJson, Surroundings};
use crate::commands::{open_index_for_resolution, resolve_existing};
use crate::error::CliError;
use crate::graph::Graph;
use crate::note_file::read_note;
use crate::paths::date_from_daily_path;

/// A token budget and the line to start from.
#[derive(Clone, Copy)]
pub struct Window {
    pub max_tokens: Option<usize>,
    pub from_line: usize,
}

pub fn run(graph: &Graph, json: bool, note_arg: &str, window: Window) -> Result<(), CliError> {
    let index = open_index_for_resolution(&graph.root);
    let conn = index.as_ref().map(|open| &open.conn);
    let rel_path = resolve_existing(&graph.root, note_arg, conn)?;
    let rel_path = rel_path.as_str();
    let note = read_note(&graph.root, rel_path)?;
    crate::agent_activity::record_read(&graph.root.join(rel_path), &note.meta.title);
    let Page { text, next_line } = page(&note.content, window.from_line, window.max_tokens);
    if json {
        return print_json(&NoteJson {
            date: date_from_daily_path(rel_path).as_deref(),
            path: rel_path,
            absolute_path: graph.root.join(rel_path).display().to_string(),
            title: &note.meta.title,
            content: text,
            next_line,
            around: if window.from_line <= 1 {
                Surroundings::new(&graph.root, conn).of(rel_path)
            } else {
                AroundJson::default()
            },
        });
    }
    print_content(text);
    if let Some(line) = next_line {
        crate::commands::warn(format!(
            "cut at the token budget; go on with --from-line={line}"
        ));
    }
    Ok(())
}
