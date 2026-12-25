//! `kore read <note>...`: several notes in one call, whole or only their
//! frontmatter, for an agent comparing notes (a dream checking the transit
//! against the notes it names) without one round trip per note. Each note
//! resolves like `show`; one that does not resolve, or is private, is
//! reported under `missing` and the rest are still read. `--max-tokens`
//! caps each note; `kore show --from-line` reads on.

use serde::Serialize;

use crate::commands::output::print_json;
use crate::commands::reading::{AroundJson, Surroundings};
use crate::commands::{open_index_for_resolution, resolve_existing};
use crate::error::CliError;
use crate::graph::Graph;
use crate::note_file::read_note;
use crate::paths::date_from_daily_path;

/// Notes one call reads at most: a page an agent can still take in.
pub const MAX_NOTES: usize = 50;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ReadJson {
    notes: Vec<ReadNoteJson>,
    missing: Vec<MissingJson>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct ReadNoteJson {
    #[serde(skip_serializing_if = "Option::is_none")]
    date: Option<String>,
    path: String,
    title: String,
    /// The whole Markdown, unless only the frontmatter was asked for.
    #[serde(skip_serializing_if = "Option::is_none")]
    content: Option<String>,
    /// The YAML between the fences (empty when the note has none), with
    /// `--frontmatter`.
    #[serde(skip_serializing_if = "Option::is_none")]
    frontmatter: Option<String>,
    /// Where `kore show --from-line` goes on when `--max-tokens` cut the
    /// content short.
    #[serde(skip_serializing_if = "Option::is_none")]
    next_line: Option<usize>,
    /// The notes to follow, when the note itself was asked for.
    #[serde(flatten)]
    around: AroundJson,
}

#[derive(Serialize)]
struct MissingJson {
    note: String,
    error: String,
}

pub fn run(
    graph: &Graph,
    json: bool,
    notes: &[String],
    frontmatter_only: bool,
    max_tokens: Option<usize>,
) -> Result<(), CliError> {
    if notes.is_empty() || notes.len() > MAX_NOTES {
        return Err(CliError::Usage(format!(
            "name between 1 and {MAX_NOTES} notes"
        )));
    }
    let index = open_index_for_resolution(&graph.root);
    let conn = index.as_ref().map(|open| &open.conn);
    let surroundings = Surroundings::new(&graph.root, conn);
    let mut out = ReadJson {
        notes: Vec::new(),
        missing: Vec::new(),
    };
    for note_arg in notes {
        let read = resolve_existing(&graph.root, note_arg, conn)
            .and_then(|rel_path| Ok((read_note(&graph.root, &rel_path)?, rel_path)));
        match read {
            Ok((note, rel_path)) => {
                crate::agent_activity::record_read(&graph.root.join(&rel_path), &note.meta.title);
                let (content, frontmatter, next_line) = if frontmatter_only {
                    let raw = kore_note_policy::split_frontmatter(&note.content).raw;
                    (None, Some(raw.unwrap_or_default().to_string()), None)
                } else {
                    let cut = crate::budget::page(&note.content, 1, max_tokens);
                    (Some(cut.text.to_string()), None, cut.next_line)
                };
                out.notes.push(ReadNoteJson {
                    around: if json && !frontmatter_only {
                        surroundings.of(&rel_path)
                    } else {
                        AroundJson::default()
                    },
                    date: date_from_daily_path(&rel_path),
                    path: rel_path,
                    title: note.meta.title,
                    content,
                    frontmatter,
                    next_line,
                });
            }
            Err(err) => out.missing.push(MissingJson {
                note: note_arg.clone(),
                error: err.to_string(),
            }),
        }
    }
    if json {
        return print_json(&out);
    }
    for note in &out.notes {
        println!("==> {} <==", note.path);
        println!(
            "{}",
            note.content
                .as_deref()
                .or(note.frontmatter.as_deref())
                .unwrap_or_default()
        );
    }
    for missing in &out.missing {
        crate::commands::warn(format!("{}: {}", missing.note, missing.error));
    }
    Ok(())
}
