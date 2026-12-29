//! `kore done <text> [--in <note>] [--undo]`: tick a task off (or back on)
//! by its text. The core finds and changes it (`tick-task.ts` in
//! `packages/core/src/headless`) by the rules of every other task write: a
//! repeating task leaves its next occurrence, one tagged `#approve` is the
//! user's to close, and only the marker changes. The notes are read from
//! disk, so no index is needed and a task captured a moment ago is found;
//! private notes never surface.

use serde_json::json;

use crate::commands::output::print_json;
use crate::commands::task::ask_core;
use crate::commands::{open_index_for_resolution, resolve_existing};
use crate::error::CliError;
use crate::graph::Graph;
use crate::paths::today_date;
use crate::write::current_agent;

/// Tick the task `text` names, in `in_note` or in the whole graph.
pub fn run(
    graph: &Graph,
    json: bool,
    text: &str,
    in_note: Option<&str>,
    undo: bool,
) -> Result<(), CliError> {
    let text = text.trim();
    if text.is_empty() {
        return Err(CliError::Usage("give the task's text".to_string()));
    }
    let index = in_note.and_then(|_| open_index_for_resolution(&graph.root));
    let conn = index.as_ref().map(|open| &open.conn);
    let note = in_note
        .map(|note| resolve_existing(&graph.root, note, conn))
        .transpose()?;
    let request = json!({
        "kind": "tick",
        "text": text,
        "note": note,
        "undo": undo,
        "byAgent": current_agent().is_some(),
        "today": today_date(),
    });
    let ticked = ask_core(&graph.root, &request)?;
    if ticked["nextOccurrence"] == "left" {
        eprintln!(
            "kore: only the task was reopened. Its next occurrence, if it has one, stays: \
             it changed since, or is not right below the task."
        );
    }
    if json {
        return print_json(&ticked);
    }
    let path = ticked["path"].as_str().unwrap_or_default();
    println!("{}", graph.root.join(path).display());
    Ok(())
}
