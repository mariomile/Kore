//! `kore task <tool>` — run one of the task tools the user's agents share
//! (`packages/core/src/tasks/task-tools.ts`) on the vault's files. The core
//! decides what each does; this module finds the notes for it and writes them,
//! only while they still hold the text the core read, so two agents can never
//! both take a task. Private notes are never read.

use std::path::Path;

use serde::Deserialize;
use serde_json::{json, Value};

use crate::agent_identity::UNNAMED;
use crate::commands::output::print_json;
use crate::commands::script::run_core;
use crate::commands::{open_index_for_resolution, resolve_existing};
use crate::error::CliError;
use crate::graph::Graph;
use crate::note_file::{checked_note_path, parse_note_meta, read_note, walk_notes, Note};
use crate::paths::date_from_daily_path;
use crate::write::{atomic_create, current_agent, read_stdin, update_note, CreateError};

/// The tag of a task only the user may close.
const APPROVE_TAG: &str = "#approve";

/// The `AppError` kind of a note that is missing or private.
const NOT_FOUND: &str = "notFound";

/// Run `tool` with the JSON arguments on stdin and print its JSON result.
pub fn run(graph: &Graph, tool: &str, new_id: Option<&str>) -> Result<(), CliError> {
    let arguments: Value = serde_json::from_str(&read_stdin()?)
        .map_err(|err| CliError::Usage(format!("the arguments are not JSON: {err}")))?;
    let agent = current_agent()
        .map(|agent| agent.name)
        .filter(|name| name != UNNAMED);
    let request = json!({
        "kind": "tool",
        "tool": tool,
        "arguments": arguments,
        "agent": agent,
        "newId": new_id,
    });
    print_json(&ask_core(&graph.root, &request)?)
}

/// Refuse an agent's free edit that would close, or lose from the list, a
/// task only the user may close. The user's own edits always stand.
pub(crate) fn check_agent_edit(root: &Path, before: &str, after: &str) -> Result<(), CliError> {
    if current_agent().is_none() || !before.to_ascii_lowercase().contains(APPROVE_TAG) {
        return Ok(());
    }
    let request = json!({ "kind": "checkEdit", "before": before, "after": after });
    ask_core(root, &request).map(drop)
}

/// Hand the core one request (`packages/core/src/headless/task-command.ts`)
/// and return its result, or why it refused.
pub(crate) fn ask_core(root: &Path, request: &Value) -> Result<Value, CliError> {
    let mut outcome = None;
    run_core(&["task"], |command, args| match command {
        "task_request" => json!({ "ok": request }),
        "task_result" => {
            outcome = Some(Ok(args["result"].clone()));
            json!({ "ok": null })
        }
        "task_refused" => {
            let message = args["message"].as_str().unwrap_or_default().to_string();
            outcome = Some(Err(match args["kind"].as_str() {
                Some(NOT_FOUND) => CliError::NotFound(message),
                _ => CliError::Usage(message),
            }));
            json!({ "ok": null })
        }
        _ => match serve(root, command, args) {
            Ok(value) => json!({ "ok": value }),
            Err(err) => {
                let kind = match err {
                    CliError::NotFound(_) | CliError::Private(_) => NOT_FOUND,
                    _ => "unknown",
                };
                json!({ "error": { "kind": kind, "message": err.to_string() } })
            }
        },
    })?;
    outcome.unwrap_or_else(|| Err(CliError::runtime("the task tools failed")))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct NotesArgs {
    contains_any: Vec<String>,
}

#[derive(Deserialize)]
struct NoteArgs {
    reference: String,
}

#[derive(Deserialize)]
struct NewNoteArgs {
    path: String,
    source: String,
}

#[derive(Deserialize)]
struct WriteArgs {
    path: String,
    expected: String,
    source: String,
}

fn serve(root: &Path, command: &str, args: &Value) -> Result<Value, CliError> {
    match command {
        "task_notes" => {
            let NotesArgs { contains_any } = parse(args)?;
            Ok(notes_with(root, &contains_any))
        }
        "task_note" => {
            let NoteArgs { reference } = parse(args)?;
            note(root, &reference)
        }
        "task_note_create" => {
            let NewNoteArgs { path, source } = parse(args)?;
            match atomic_create(&checked_note_path(root, &path)?, &source) {
                Ok(()) => note(root, &path),
                // Another agent just made it: its note is the one. A private
                // note there is nobody's to use, and the core picks the next name.
                Err(CreateError::Exists) => match note(root, &path) {
                    Err(CliError::Private(_)) => Ok(Value::Null),
                    found => found,
                },
                Err(CreateError::Other(err)) => Err(err.into()),
            }
        }
        "task_write" => {
            let WriteArgs {
                path,
                expected,
                source,
            } = parse(args)?;
            Ok(json!(write(root, &path, &expected, &source)?))
        }
        _ => Err(CliError::runtime(format!("unknown command: {command}"))),
    }
}

fn parse<Args: serde::de::DeserializeOwned>(args: &Value) -> Result<Args, CliError> {
    Args::deserialize(args).map_err(|err| CliError::runtime(err.to_string()))
}

/// A note as the core's `TaskNote`.
fn describe(rel_path: &str, note: Note) -> Value {
    json!({
        "path": rel_path,
        "title": note.meta.title,
        "daily": date_from_daily_path(rel_path),
        "source": note.content,
    })
}

/// The notes that hold one of `needles`; the core reads the tasks out of them.
fn notes_with(root: &Path, needles: &[String]) -> Value {
    walk_notes(root)
        .into_iter()
        .filter(|found| !found.placeholder)
        .filter_map(|found| {
            let note = read_note(root, &found.rel_path).ok()?;
            let holds = needles
                .iter()
                .any(|needle| note.content.contains(needle.as_str()));
            holds.then(|| describe(&found.rel_path, note))
        })
        .collect()
}

fn note(root: &Path, reference: &str) -> Result<Value, CliError> {
    let index = open_index_for_resolution(root);
    let rel_path = resolve_existing(root, reference, index.as_ref().map(|open| &open.conn))?;
    Ok(describe(&rel_path, read_note(root, &rel_path)?))
}

/// Replace a note's text while it is still `expected`; false when it is not.
fn write(root: &Path, rel_path: &str, expected: &str, source: &str) -> Result<bool, CliError> {
    let mut fresh = true;
    update_note(root, rel_path, |current| {
        if parse_note_meta(rel_path, current).private {
            return Err(CliError::Private(format!("note is private: {rel_path}")));
        }
        fresh = current == expected;
        Ok(if fresh { source } else { current }.to_string())
    })?;
    Ok(fresh)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vault() -> tempfile::TempDir {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir_all(dir.path().join(".kore")).unwrap();
        std::fs::create_dir_all(dir.path().join("notes")).unwrap();
        dir
    }

    #[test]
    fn a_write_lands_only_on_the_text_that_was_read() {
        let dir = vault();
        let file = dir.path().join("notes/a.md");
        std::fs::write(&file, "- [ ] One\n").unwrap();
        assert!(write(dir.path(), "notes/a.md", "- [ ] One\n", "- [/] One @ada\n").unwrap());
        assert!(!write(dir.path(), "notes/a.md", "- [ ] One\n", "- [/] One @bob\n").unwrap());
        assert_eq!(std::fs::read_to_string(&file).unwrap(), "- [/] One @ada\n");
    }

    #[test]
    fn private_notes_are_never_handed_over() {
        let dir = vault();
        let private = "---\nprivate: true\n---\n- [ ] Secret ^abc123\n";
        std::fs::write(dir.path().join("notes/secret.md"), private).unwrap();
        std::fs::write(dir.path().join("notes/open.md"), "- [?] Open ^def456\n").unwrap();
        std::fs::write(dir.path().join("notes/done.md"), "- [x] Done ^fed654\n").unwrap();
        let paths = |needle: &str| {
            let notes = notes_with(dir.path(), &[needle.to_string()]);
            let notes = notes.as_array().unwrap();
            notes
                .iter()
                .map(|note| note["path"].as_str().unwrap().to_string())
                .collect::<Vec<_>>()
        };
        assert_eq!(paths("[?]"), ["notes/open.md"]);
        assert_eq!(paths("^abc123"), [""; 0]);
        assert_eq!(paths("^fed654"), ["notes/done.md"]);
        assert!(note(dir.path(), "notes/secret.md").is_err());
        assert!(write(dir.path(), "notes/secret.md", private, "leak").is_err());
    }

    #[test]
    fn the_tasks_note_is_created_once() {
        let dir = vault();
        let args = json!({ "path": "notes/tasks.md", "source": "# Tasks\n" });
        let first = serve(dir.path(), "task_note_create", &args).unwrap();
        assert_eq!(first["source"], "# Tasks\n");
        std::fs::write(dir.path().join("notes/tasks.md"), "# Tasks\n\n- [ ] One\n").unwrap();
        let again = serve(dir.path(), "task_note_create", &args).unwrap();
        assert_eq!(again["source"], "# Tasks\n\n- [ ] One\n");
    }

    #[test]
    fn a_private_tasks_note_leaves_the_name_to_a_public_one() {
        let dir = vault();
        let private = "---\nprivate: true\n---\n# Tasks\n";
        std::fs::write(dir.path().join("notes/tasks.md"), private).unwrap();
        let create = |path: &str| {
            let args = json!({ "path": path, "source": "# Tasks\n" });
            serve(dir.path(), "task_note_create", &args).unwrap()
        };
        assert_eq!(create("notes/tasks.md"), Value::Null);
        assert_eq!(create("notes/tasks-2.md")["path"], "notes/tasks-2.md");
        assert_eq!(
            note(dir.path(), "Tasks").unwrap()["path"],
            "notes/tasks-2.md"
        );
    }
}
