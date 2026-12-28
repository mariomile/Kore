//! The run record a note write leaves in a kit vault, so `set_properties`
//! and the other note tools show up in the memory's run log like
//! `remember` does (cyber-brain SPEC 4.5) and an episode claims them.
//!
//! The lines match Kore Cloud's (`apps/cloud/src/cyber-brain-runs.ts`):
//! exact lines where `brain.mjs undo` can put them back, a parenthesised
//! placeholder where it cannot, which undo skips instead of half-reverting.
//! The record is written by the kit's own `log` command, signed with the
//! calling agent like every other kit write.

use serde_json::{Map, Value};

use super::tools::{string_arg, Invocation};
use super::RunOutput;

/// A write line side stays this short, as on Kore Cloud.
const SIDE_MAX: usize = 160;

/// The run record for a successful note write in a kit vault (`system` is
/// the kit's folder; `None` when the vault has no kit).
pub(super) fn for_write(
    system: Option<&str>,
    tool: &str,
    args: &Map<String, Value>,
    output: &RunOutput,
) -> Option<Invocation> {
    receipt(system.filter(|_| output.success)?, tool, args, &output.text)
}

/// The `kore brain log` call recording `tool`'s write, or `None` for a tool
/// that writes no note, or a note in the kit's own `system` folder (the
/// memory tools log those themselves). `output` is the write's `--json`.
fn receipt(
    system: &str,
    tool: &str,
    args: &Map<String, Value>,
    output: &str,
) -> Option<Invocation> {
    let output: Value = serde_json::from_str(output).ok()?;
    // The task tools answer with the task, and the note it is in.
    let path = output
        .get("path")
        .or_else(|| output.get("note"))?
        .as_str()?;
    if path.starts_with(&format!("{system}/")) {
        return None;
    }
    let text = |key: &str| string_arg(args, key).ok().flatten().unwrap_or_default();
    let write = match tool {
        "create_note" => format!("{path} | (new file) | # {}", side(&text("title"))),
        "append_to_note" => appended(path, &text("markdown")),
        "edit_note" if text("oldText").is_empty() => appended(path, &text("newText")),
        "edit_note" => match (single_line(&text("oldText")), single_line(&text("newText"))) {
            (Some(before), Some(after)) => format!("{path} | {before} | {after}"),
            _ => format!(
                "{path} | (edited) | ({} lines)",
                line_count(&text("newText"))
            ),
        },
        "set_properties" => {
            let mut keys: Vec<String> = args
                .get("set")
                .and_then(Value::as_object)
                .map(|set| set.keys().cloned().collect())
                .unwrap_or_default();
            if let Some(Value::Array(unset)) = args.get("unset") {
                keys.extend(unset.iter().filter_map(Value::as_str).map(str::to_string));
            }
            format!("{path} | (properties) | ({})", side(&keys.join(", ")))
        }
        "create_task" | "claim_task" | "update_task" | "complete_task" => {
            let task = |key: &str| output[key].as_str().unwrap_or_default();
            format!(
                "{path} | (task {}) | ({})",
                task("state"),
                side(task("text"))
            )
        }
        _ => return None,
    };
    let title = output
        .get("title")
        .and_then(Value::as_str)
        .map(str::to_string)
        .unwrap_or_else(|| text("title"));
    let named = if title.trim().is_empty() {
        path
    } else {
        title.as_str()
    };
    Some(
        Invocation::new("brain")
            .subcommand("log")
            .option("skill", Some(tool.to_string()))
            .option("summary", Some(format!("{tool}: {}", one_line(named))))
            .option("write", Some(write)),
    )
}

fn appended(path: &str, markdown: &str) -> String {
    match single_line(markdown) {
        Some(line) => format!("{path} | (none) | {line}"),
        None => format!(
            "{path} | (none) | (appended {} lines)",
            line_count(markdown)
        ),
    }
}

fn one_line(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// ` | ` separates a write line's fields, so it never appears inside one.
fn side(text: &str) -> String {
    one_line(text)
        .replace(" | ", " / ")
        .chars()
        .take(SIDE_MAX)
        .collect()
}

/// The one line of `text`, when it is a single short line a write line can
/// carry as is (undo then puts back exactly that line).
fn single_line(text: &str) -> Option<String> {
    let mut lines = text.lines().filter(|line| !line.trim().is_empty());
    let line = lines.next()?.trim();
    (lines.next().is_none() && line.chars().count() <= SIDE_MAX && !line.contains(" | "))
        .then(|| line.to_string())
}

fn line_count(text: &str) -> usize {
    text.lines().filter(|line| !line.trim().is_empty()).count()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn argv(tool: &str, args: Value, output: Value) -> Option<Vec<String>> {
        receipt(
            "System",
            tool,
            args.as_object().unwrap(),
            &output.to_string(),
        )
        .map(|i| i.args)
    }

    #[test]
    fn a_property_change_is_logged_with_its_keys_and_never_undone_by_halves() {
        let args = json!({ "note": "Acme", "set": { "description": "Pilot", "stage": "won" }, "unset": ["old"] });
        assert_eq!(
            argv("set_properties", args, json!({ "path": "CRM/Acme.md" })).unwrap(),
            [
                "brain",
                "log",
                "--skill=set_properties",
                "--summary=set_properties: CRM/Acme.md",
                "--write=CRM/Acme.md | (properties) | (description, stage, old)"
            ]
        );
    }

    #[test]
    fn single_lines_are_kept_exactly_and_longer_text_is_counted() {
        let out = json!({ "path": "Notes/A.md", "title": "A" });
        let log = |tool, args| argv(tool, args, out.clone()).unwrap()[4].clone();
        assert_eq!(
            log("append_to_note", json!({ "markdown": "- one fact\n" })),
            "--write=Notes/A.md | (none) | - one fact"
        );
        assert_eq!(
            log("append_to_note", json!({ "markdown": "a\n\nb" })),
            "--write=Notes/A.md | (none) | (appended 2 lines)"
        );
        assert_eq!(
            log("edit_note", json!({ "oldText": "old", "newText": "new" })),
            "--write=Notes/A.md | old | new"
        );
        assert_eq!(
            log("edit_note", json!({ "oldText": "a\nb", "newText": "c" })),
            "--write=Notes/A.md | (edited) | (1 lines)"
        );
        assert_eq!(
            log("create_note", json!({ "title": "A | B" })),
            "--write=Notes/A.md | (new file) | # A / B"
        );
    }

    #[test]
    fn a_task_is_logged_in_the_note_it_is_in() {
        let task = json!({ "note": "Lume.md", "state": "doing", "text": "Send the offer" });
        let logged = argv("claim_task", json!({ "task": "8i2p95" }), task).unwrap();
        assert_eq!(
            logged[4],
            "--write=Lume.md | (task doing) | (Send the offer)"
        );
    }

    #[test]
    fn kit_files_reads_and_failed_writes_leave_no_record() {
        assert!(argv(
            "set_properties",
            json!({}),
            json!({ "path": "System/memory/x.md" })
        )
        .is_none());
        assert!(argv("tag_note", json!({}), json!({ "path": "A.md" })).is_none());
        assert!(receipt("System", "append_to_note", &Map::new(), "no json").is_none());
    }
}
