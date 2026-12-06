//! `kore grep <text>`: every line that contains an exact text, across every
//! note on disk, with its line number. For what ranked search would cut off
//! at its top results: every open task naming a person, every mention of an
//! amount. Works without an index (it walks the files). Private notes and
//! iCloud placeholders are skipped, since neither can be read safely.
//!
//! The walk can be narrowed to some folders (`--path`) and kept out of
//! others (`--exclude`). The memory kit's run log and per-agent transit are
//! left out unless a `--path` reaches into them: they repeat every fact the
//! notes hold, so a plain grep would mostly return log lines. Matches come
//! in path then line order, so a page ends at a `nextCursor` the next call
//! resumes after.

use globset::{GlobBuilder, GlobSet, GlobSetBuilder};

use crate::commands::output::{print_json, GrepJson, GrepMatchJson};
use crate::error::CliError;
use crate::graph::Graph;
use crate::note_file::{read_note, walk_notes};

/// Folders a grep skips unless a `--path` names them: the cyber-brain kit's
/// run log and per-agent transit (its SPEC, section 3), which copy what the
/// notes already say.
pub const DEFAULT_EXCLUDES: [&str; 2] = ["System/runs/", "System/memory/inbox/"];

/// What to look for and where.
pub struct Query<'a> {
    pub text: &'a str,
    pub ignore_case: bool,
    pub limit: usize,
    /// Folders or globs to search in; empty means the whole vault.
    pub paths: &'a [String],
    /// Folders or globs to leave out, on top of [`DEFAULT_EXCLUDES`].
    pub excludes: &'a [String],
    /// `nextCursor` of the previous page.
    pub cursor: Option<&'a str>,
}

pub fn run(graph: &Graph, json: bool, query: &Query) -> Result<(), CliError> {
    if query.text.is_empty() {
        return Err(CliError::Usage("the text to find is empty".to_string()));
    }
    let needle = if query.ignore_case {
        query.text.to_lowercase()
    } else {
        query.text.to_string()
    };
    let scope = Scope::new(query.paths, query.excludes)?;
    let after = query.cursor.map(parse_cursor).transpose()?;

    let mut notes = walk_notes(&graph.root);
    notes.retain(|note| !note.placeholder && scope.admits(&note.rel_path));
    if let Some((path, _)) = &after {
        notes.retain(|note| note.rel_path.as_str() >= path.as_str());
    }
    notes.sort_by(|left, right| left.rel_path.cmp(&right.rel_path));

    let mut matches: Vec<GrepMatchJson> = Vec::new();
    let mut truncated = false;
    'notes: for disk_note in notes {
        let Ok(note) = read_note(&graph.root, &disk_note.rel_path) else {
            continue;
        };
        let skip_to = match &after {
            Some((path, line)) if *path == disk_note.rel_path => *line,
            _ => 0,
        };
        for (index, line) in note.content.lines().enumerate().skip(skip_to) {
            let found = if query.ignore_case {
                line.to_lowercase().contains(&needle)
            } else {
                line.contains(&needle)
            };
            if !found {
                continue;
            }
            if matches.len() == query.limit {
                truncated = true;
                break 'notes;
            }
            matches.push(GrepMatchJson {
                path: disk_note.rel_path.clone(),
                title: note.meta.title.clone(),
                line: index + 1,
                text: line.to_string(),
            });
        }
    }
    let next_cursor = truncated
        .then(|| {
            matches
                .last()
                .map(|last| format!("{}#{}", last.path, last.line))
        })
        .flatten();

    if json {
        return print_json(&GrepJson {
            text: query.text,
            truncated,
            next_cursor,
            excluded: scope.skipped_defaults,
            matches,
        });
    }
    for found in &matches {
        println!("{}:{}:{}", found.path, found.line, found.text);
    }
    if let Some(cursor) = next_cursor {
        crate::commands::warn(format!(
            "stopped at {} matches; continue with --cursor={cursor}",
            query.limit
        ));
    }
    Ok(())
}

/// `path#line`: the last match of a page. The line is split off the end, so
/// a `#` in the path stays in the path.
fn parse_cursor(cursor: &str) -> Result<(String, usize), CliError> {
    cursor
        .rsplit_once('#')
        .and_then(|(path, line)| Some((path.to_string(), line.parse().ok()?)))
        .filter(|(path, _)| !path.is_empty())
        .ok_or_else(|| CliError::Usage(format!("not a grep cursor: {cursor:?}")))
}

/// The [`DEFAULT_EXCLUDES`] still in force when the walk is narrowed to
/// `paths`: a path in one of those folders (or the folder itself) lifts it.
/// Search leaves out the same folders.
pub fn defaults_in_force(paths: &[String]) -> Vec<&'static str> {
    let paths: Vec<String> = paths.iter().map(|path| pattern(path)).collect();
    DEFAULT_EXCLUDES
        .into_iter()
        .filter(|folder| !paths.iter().any(|path| path.starts_with(folder)))
        .collect()
}

/// Which graph-relative paths a grep reads.
struct Scope {
    include: Option<GlobSet>,
    exclude: GlobSet,
    /// The default exclusions in force, reported so an agent knows what it
    /// did not see and how to reach it.
    skipped_defaults: Vec<&'static str>,
}

impl Scope {
    fn new(paths: &[String], excludes: &[String]) -> Result<Self, CliError> {
        let skipped_defaults = defaults_in_force(paths);
        let paths: Vec<String> = paths.iter().map(|path| pattern(path)).collect();
        let excludes: Vec<String> = excludes
            .iter()
            .map(|exclude| pattern(exclude))
            .chain(skipped_defaults.iter().map(|folder| pattern(folder)))
            .collect();
        Ok(Self {
            include: (!paths.is_empty()).then(|| glob_set(&paths)).transpose()?,
            exclude: glob_set(&excludes)?,
            skipped_defaults,
        })
    }

    fn admits(&self, rel_path: &str) -> bool {
        self.include
            .as_ref()
            .is_none_or(|set| set.is_match(rel_path))
            && !self.exclude.is_match(rel_path)
    }
}

/// A glob as given, or a folder (`CRM`, `CRM/`, `./CRM`) as everything
/// under it. A pattern is a glob when it holds a glob character.
fn pattern(value: &str) -> String {
    let value = value
        .trim()
        .trim_start_matches("./")
        .trim_start_matches('/');
    if value.contains(['*', '?', '[', '{']) || value.ends_with(".md") {
        value.to_string()
    } else {
        format!("{}/**", value.trim_end_matches('/'))
    }
}

fn glob_set(patterns: &[String]) -> Result<GlobSet, CliError> {
    let mut builder = GlobSetBuilder::new();
    for pattern in patterns {
        let glob = GlobBuilder::new(pattern)
            .literal_separator(true)
            .build()
            .map_err(|err| CliError::Usage(format!("not a path pattern: {pattern:?} ({err})")))?;
        builder.add(glob);
    }
    builder
        .build()
        .map_err(|err| CliError::Usage(format!("bad path patterns: {err}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scope(paths: &[&str], excludes: &[&str]) -> Scope {
        let owned = |values: &[&str]| values.iter().map(|v| v.to_string()).collect::<Vec<_>>();
        Scope::new(&owned(paths), &owned(excludes)).unwrap()
    }

    #[test]
    fn a_folder_means_everything_under_it_and_a_glob_means_itself() {
        let crm = scope(&["CRM"], &[]);
        assert!(crm.admits("CRM/People/Ada.md"));
        assert!(!crm.admits("CRMx/Ada.md"));
        assert!(!crm.admits("Notes/CRM.md"));
        let people = scope(&["CRM/*/Ada.md"], &[]);
        assert!(people.admits("CRM/People/Ada.md"));
        assert!(!people.admits("CRM/People/Deep/Ada.md"));
    }

    #[test]
    fn the_run_log_and_transit_are_left_out_unless_a_path_reaches_in() {
        let everywhere = scope(&[], &[]);
        assert!(!everywhere.admits("System/runs/2026-12.md"));
        assert!(!everywhere.admits("System/memory/inbox/grok/2026-12-06.md"));
        assert!(everywhere.admits("System/memory/facts.md"));
        assert_eq!(everywhere.skipped_defaults, DEFAULT_EXCLUDES);

        let runs = scope(&["System/runs"], &[]);
        assert!(runs.admits("System/runs/2026-12.md"));
        assert_eq!(runs.skipped_defaults, ["System/memory/inbox/"]);
    }

    #[test]
    fn an_exclude_wins_over_a_path() {
        let crm = scope(&["CRM"], &["CRM/Archive", "**/draft-*.md"]);
        assert!(crm.admits("CRM/People/Ada.md"));
        assert!(!crm.admits("CRM/Archive/Old.md"));
        assert!(!crm.admits("CRM/People/draft-Bob.md"));
    }

    #[test]
    fn a_cursor_keeps_a_hash_in_the_path() {
        assert_eq!(
            parse_cursor("Notes/C#/Intro.md#12").unwrap(),
            ("Notes/C#/Intro.md".to_string(), 12)
        );
        assert!(parse_cursor("Notes/Intro.md").is_err());
        assert!(parse_cursor("#3").is_err());
    }
}
