//! `<note>` argument resolution for `show`/`path`. The order mirrors
//! `resolveWikiLink` (`packages/core/src/markdown/resolve.ts`) with a path
//! convenience first-class for a CLI: calendar-valid `YYYY-MM-DD` → explicit
//! graph path → frontmatter `id` → title fold-key → alias fold-key →
//! filename-stem fold-key.
//! Index-backed when the index is open, with a file scan deriving the same
//! keys on a miss (or with no index at all).

use std::path::{Component, Path, PathBuf};

use kore_graph_paths::eviction_placeholder;
use rusqlite::{params, Connection};

use crate::error::CliError;
use crate::keys::fold_key;
use crate::note_file::{checked_note_path, ensure_not_private, parse_note_meta, walk_notes};
use crate::paths::{daily_path, parse_calendar_date};

/// What a `<note>` argument resolved to.
pub enum ResolvedNote {
    /// A daily reference; the file may not exist yet (dailies are lazy).
    Daily { date: String, rel_path: String },
    /// An existing note file.
    File { rel_path: String },
}

impl ResolvedNote {
    pub fn rel_path(&self) -> &str {
        match self {
            ResolvedNote::Daily { rel_path, .. } | ResolvedNote::File { rel_path } => rel_path,
        }
    }
}

/// Interpret `arg` as an explicit note path (graph-relative, or absolute
/// inside the graph). Only existing eligible Markdown files qualify; anything
/// else falls through to title/alias matching. Symlinked path components are
/// refused even when their target happens to remain inside the graph.
fn as_graph_path(arg: &str, root: &Path) -> Option<String> {
    let candidate = Path::new(arg);
    let canonical_root = root.canonicalize().ok()?;
    let relative = if candidate.is_absolute() {
        absolute_graph_relative(candidate, &canonical_root)?
    } else {
        candidate.to_path_buf()
    };
    let rel_path = relative.to_str()?.replace(std::path::MAIN_SEPARATOR, "/");
    // User-typed arguments deserve shell-style tolerance (`./notes/a.md`,
    // `notes//a.md`); the wire form stays strict, so normalize before the
    // classifier sees it.
    let rel_path = rel_path
        .split('/')
        .filter(|component| !component.is_empty() && *component != ".")
        .collect::<Vec<_>>()
        .join("/");
    let current = checked_note_path(&canonical_root, &rel_path).ok()?;
    if !current.is_file() || !current.canonicalize().ok()?.starts_with(&canonical_root) {
        return None;
    }
    Some(rel_path)
}

/// Find the lexical graph boundary for an absolute path by canonicalizing its
/// ancestors. This accepts aliases of the graph root (for example macOS's
/// `/var` → `/private/var`) without canonicalizing away symlinks below it;
/// [`checked_note_path`] still inspects every component of the returned suffix.
fn absolute_graph_relative(candidate: &Path, canonical_root: &Path) -> Option<PathBuf> {
    if candidate
        .components()
        .any(|component| matches!(component, Component::ParentDir))
    {
        return None;
    }
    candidate.ancestors().find_map(|ancestor| {
        if ancestor.canonicalize().ok()?.as_path() != canonical_root {
            return None;
        }
        candidate.strip_prefix(ancestor).ok().map(Path::to_path_buf)
    })
}

/// The winning tier's claimants for a folded key. `note_claims` encodes the
/// desktop's precedence (date, authored title, alias, filename stem) and
/// templates claim nothing, so the CLI reads the same ranking instead of
/// restating it tier by tier.
fn index_lookup(conn: &Connection, key: &str) -> Result<Vec<String>, CliError> {
    collect_paths(
        conn,
        "SELECT note_path FROM note_claims
          WHERE key = ?1
            AND tier = (SELECT min(tier) FROM note_claims WHERE key = ?1)
          ORDER BY note_path",
        key,
    )
}

/// The note carrying frontmatter `id`; two claimants after a sync fork
/// resolve to the first path, the same rule as every other tier.
fn id_lookup(conn: &Connection, id: &str) -> Result<Option<String>, CliError> {
    Ok(collect_paths(
        conn,
        "SELECT path FROM notes WHERE id = ?1 AND kind != 'template' ORDER BY path LIMIT 1",
        id,
    )?
    .pop())
}

fn collect_paths(conn: &Connection, sql: &str, key: &str) -> Result<Vec<String>, CliError> {
    let mut statement = conn.prepare(sql)?;
    let rows = statement.query_map(params![key], |row| row.get::<_, String>(0))?;
    let mut paths = Vec::new();
    for row in rows {
        paths.push(row?);
    }
    Ok(paths)
}

/// Whether an indexed note is still at its path, evicted by iCloud or not.
fn on_disk(root: &Path, rel_path: &str) -> bool {
    let absolute = root.join(rel_path);
    absolute.is_file() || eviction_placeholder(&absolute).is_some_and(|path| path.is_file())
}

/// The index-free fallback: derive every note's title/aliases from disk and
/// match the same fold keys (`walk_notes` returns paths sorted, so the
/// deterministic-first-match rule holds here too).
fn scan_lookup(root: &Path, key: &str) -> Result<Vec<String>, CliError> {
    let mut by_title = Vec::new();
    let mut by_alias = Vec::new();
    let mut by_stem = Vec::new();
    for note in walk_notes(root) {
        if note.rel_path.starts_with("templates/") {
            continue; // templates never resolve by title/alias
        }
        let Ok(content) = std::fs::read_to_string(root.join(&note.rel_path)) else {
            // An unreadable or evicted note hides itself, not the whole lookup.
            continue;
        };
        let meta = parse_note_meta(&note.rel_path, &content);
        if fold_key(&meta.title) == key {
            by_title.push(note.rel_path);
        } else if meta.aliases.iter().any(|alias| fold_key(alias) == key) {
            by_alias.push(note.rel_path);
        } else if fold_key(note_stem(&note.rel_path)) == key {
            by_stem.push(note.rel_path);
        }
    }
    Ok(if !by_title.is_empty() {
        by_title
    } else if !by_alias.is_empty() {
        by_alias
    } else {
        by_stem
    })
}

/// The filename stem a note answers to as its weakest address (the desktop's
/// `noteBasenameKey`, before folding).
fn note_stem(rel_path: &str) -> &str {
    let filename = rel_path.rsplit('/').next().unwrap_or(rel_path);
    filename.strip_suffix(".md").unwrap_or(filename)
}

/// Resolve a `<note>` argument. Ambiguous matches resolve to the first path
/// (deterministic) and note the others on stderr.
pub fn resolve_note(
    arg: &str,
    root: &Path,
    conn: Option<&Connection>,
) -> Result<ResolvedNote, CliError> {
    let trimmed = arg.trim();
    if trimmed.is_empty() {
        return Err(CliError::NotFound("empty note reference".to_string()));
    }
    if let Some(date) = parse_calendar_date(trimmed) {
        return Ok(ResolvedNote::Daily {
            date: date.to_string(),
            rel_path: daily_path(date),
        });
    }
    if let Some(rel_path) = as_graph_path(trimmed, root) {
        return Ok(ResolvedNote::File { rel_path });
    }
    // A frontmatter `id` — the form "Copy deep link" puts in `kore://note/…`
    // because it survives renames (`resolveNoteTarget` in core). Index-only:
    // ids are minted by the app, which indexes them as it writes.
    if let Some(conn) = conn {
        if let Some(rel_path) = id_lookup(conn, trimmed)? {
            return Ok(ResolvedNote::File { rel_path });
        }
    }
    let key = fold_key(trimmed);
    // The index answers first; a miss falls back to the files, because the
    // index lags every write by a re-index — a note created a moment ago is
    // exactly the one an agent addresses next.
    let mut matches = match conn {
        Some(conn) => index_lookup(conn, &key)?,
        None => Vec::new(),
    };
    matches.retain(|rel_path| on_disk(root, rel_path));
    if matches.is_empty() {
        matches = scan_lookup(root, &key)?;
    }
    // A title several notes share names the public one: a private twin
    // answers only when it is the one meant.
    matches.sort_by_key(|rel_path| ensure_not_private(root, rel_path).is_err());
    match matches.split_first() {
        None => {
            if let Some(conn) = conn {
                let near = near_misses(conn, &key)?;
                if !near.is_empty() {
                    eprintln!("kore: did you mean: {}", near.join(", "));
                }
            }
            Err(CliError::NotFound(format!(
                "no note matching '{trimmed}' (by date, path, id, title, or alias)"
            )))
        }
        Some((first, rest)) => {
            if !rest.is_empty() {
                eprintln!(
                    "kore: note: {} other match(es) for '{trimmed}': {}",
                    rest.len(),
                    rest.join(", ")
                );
            }
            Ok(ResolvedNote::File {
                rel_path: first.clone(),
            })
        }
    }
}

/// Up to three public titles that contain the failed key's first term at a
/// word start — the hint an agent needs to retry with the right spelling
/// (the search's title-recall rule, one term).
fn near_misses(conn: &Connection, key: &str) -> Result<Vec<String>, CliError> {
    let Some(term) = key.split_whitespace().next() else {
        return Ok(Vec::new());
    };
    let mut statement = conn.prepare(
        "SELECT title FROM notes
         WHERE is_private = 0 AND kind != 'template'
           AND instr(' ' || title_key, ?1) > 0
         ORDER BY length(title_key), title_key LIMIT 3",
    )?;
    let titles = statement
        .query_map([format!(" {term}")], |row| row.get::<_, String>(0))?
        .collect::<Result<Vec<_>, _>>()?;
    Ok(titles)
}

#[cfg(test)]
mod tests {
    use super::{as_graph_path, resolve_note};

    #[test]
    fn a_note_moved_since_the_index_was_built_is_found_where_it_is() {
        let vault = tempfile::tempdir().expect("tempdir");
        std::fs::create_dir(vault.path().join("New")).expect("mkdir");
        std::fs::write(vault.path().join("New/plan.md"), "# Plan\n").expect("write");
        let index = rusqlite::Connection::open_in_memory().expect("index");
        index
            .execute_batch(
                "CREATE TABLE notes (id TEXT, path TEXT, kind TEXT);
                 CREATE TABLE note_claims (note_path TEXT, key TEXT, tier INTEGER);
                 INSERT INTO note_claims VALUES ('Old/plan.md', 'plan', 1);",
            )
            .expect("schema");
        let found = resolve_note("Plan", vault.path(), Some(&index)).expect("found");
        assert_eq!(found.rel_path(), "New/plan.md");
    }

    #[test]
    fn explicit_paths_accept_root_and_nested_notes_only() {
        let temp = tempfile::tempdir().expect("tempdir");
        std::fs::write(temp.path().join("README.md"), "root").expect("write");
        std::fs::create_dir_all(temp.path().join("Projects/.hidden")).expect("mkdir");
        std::fs::write(temp.path().join("Projects/plan.md"), "plan").expect("write");
        std::fs::write(temp.path().join("Projects/.hidden/secret.md"), "secret").expect("write");
        std::fs::create_dir_all(temp.path().join("assets")).expect("mkdir");
        std::fs::write(temp.path().join("assets/caption.md"), "caption").expect("write");
        std::fs::write(temp.path().join("assets/photo.png.kore.md"), "described").expect("write");
        let root = temp.path().canonicalize().expect("canonical root");

        assert_eq!(
            as_graph_path("README.md", &root).as_deref(),
            Some("README.md")
        );
        assert_eq!(
            as_graph_path("Projects/plan.md", &root).as_deref(),
            Some("Projects/plan.md")
        );
        assert_eq!(as_graph_path("Projects/.hidden/secret.md", &root), None);
        assert_eq!(
            as_graph_path("assets/caption.md", &root).as_deref(),
            Some("assets/caption.md")
        );
        assert_eq!(as_graph_path("assets/photo.png.kore.md", &root), None);
    }

    #[test]
    fn normalizes_dot_and_doubled_separators_in_explicit_arguments() {
        let dir = tempfile::tempdir().expect("tempdir");
        std::fs::create_dir_all(dir.path().join("notes")).expect("mkdir");
        std::fs::write(dir.path().join("notes/idea.md"), "# Idea\n").expect("write");
        assert_eq!(
            as_graph_path("./notes/idea.md", dir.path()).as_deref(),
            Some("notes/idea.md")
        );
        assert_eq!(
            as_graph_path("notes//idea.md", dir.path()).as_deref(),
            Some("notes/idea.md")
        );
    }

    #[cfg(unix)]
    #[test]
    fn explicit_paths_refuse_symlinks() {
        use std::os::unix::fs::symlink;

        let temp = tempfile::tempdir().expect("tempdir");
        std::fs::write(temp.path().join("real.md"), "real").expect("write");
        symlink(temp.path().join("real.md"), temp.path().join("linked.md")).expect("symlink");
        let root = temp.path().canonicalize().expect("canonical root");

        assert_eq!(as_graph_path("linked.md", &root), None);
    }

    #[cfg(unix)]
    #[test]
    fn absolute_paths_accept_different_aliases_of_the_graph_root() {
        use std::os::unix::fs::symlink;

        let temp = tempfile::tempdir().expect("tempdir");
        let real_root = temp.path().join("real-vault");
        let alias_root = temp.path().join("vault-alias");
        std::fs::create_dir(&real_root).expect("mkdir");
        std::fs::write(real_root.join("README.md"), "root").expect("write");
        symlink(&real_root, &alias_root).expect("symlink");

        assert_eq!(
            as_graph_path(
                real_root.join("README.md").to_str().expect("UTF-8 path"),
                &alias_root,
            )
            .as_deref(),
            Some("README.md")
        );
        assert_eq!(
            as_graph_path(
                alias_root.join("README.md").to_str().expect("UTF-8 path"),
                &real_root,
            )
            .as_deref(),
            Some("README.md")
        );
    }

    #[cfg(unix)]
    #[test]
    fn absolute_paths_still_refuse_symlinks_below_the_graph_root() {
        use std::os::unix::fs::symlink;

        let temp = tempfile::tempdir().expect("tempdir");
        std::fs::create_dir(temp.path().join("Projects")).expect("mkdir");
        std::fs::write(temp.path().join("Projects/plan.md"), "plan").expect("write");
        symlink(
            temp.path().join("Projects"),
            temp.path().join("linked-projects"),
        )
        .expect("symlink");

        assert_eq!(
            as_graph_path(
                temp.path()
                    .join("linked-projects/plan.md")
                    .to_str()
                    .expect("UTF-8 path"),
                temp.path(),
            ),
            None
        );
    }
}
