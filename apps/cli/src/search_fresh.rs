//! Search that never answers from an index behind the disk.
//!
//! The index is the app's to build, and it lags: an agent's write lands on
//! disk at once but in the index only when the app (if it is running at all)
//! gets to it. So a search right after a write used to miss the very notes
//! the agent had just written and say `stale: true`, and agents stopped
//! trusting it. Here the notes the index is behind on ([`Staleness::behind`])
//! are read from disk instead: their outdated index hits are dropped, and
//! the ones holding every word of the query come first, marked fresh.
//!
//! Only plain word queries are freshened (operators filter on indexed
//! fields this cannot see), and only while the notes behind stay few
//! ([`MAX_BEHIND`]); otherwise the answer keeps saying `stale`.
//!
//! [`Staleness::behind`]: crate::index::Staleness::behind

use std::collections::HashSet;
use std::path::Path;

use crate::index::Staleness;
use crate::note_file::read_note;
use crate::search::SearchHit;

/// Notes behind the index that a search still reads from disk; past this
/// the index is far behind (the app has not run for a while) and reading
/// them all would make every search slow.
pub const MAX_BEHIND: usize = 300;

/// Snippets cut at this many characters, like the index's own.
const SNIPPET_CHARS: usize = 160;

/// A search's hits once the notes behind the index were read from disk.
pub struct Freshened {
    pub hits: Vec<SearchHit>,
    /// The hits read from disk.
    pub fresh: HashSet<String>,
    /// The answer may still miss changes: the query or the backlog was out
    /// of reach (see the module docs).
    pub stale: bool,
}

/// `hits` for the plain-word query `text` (`None` when it has operators)
/// with the notes the index is behind on read from disk.
pub fn freshen(
    root: &Path,
    staleness: &Staleness,
    text: Option<&str>,
    hits: Vec<SearchHit>,
    limit: usize,
) -> Freshened {
    let words: Vec<String> = text
        .unwrap_or_default()
        .split_whitespace()
        .map(str::to_lowercase)
        .collect();
    let behind = &staleness.behind;
    if !staleness.is_stale() || words.is_empty() || behind.len() > MAX_BEHIND {
        return Freshened {
            hits,
            fresh: HashSet::new(),
            stale: staleness.is_stale(),
        };
    }
    let behind_set: HashSet<&str> = behind.iter().map(String::as_str).collect();
    let mut fresh_hits: Vec<SearchHit> = behind
        .iter()
        .filter_map(|path| fresh_hit(root, path, &words))
        .collect();
    fresh_hits.sort_by(|left, right| left.path.cmp(&right.path));
    let fresh: HashSet<String> = fresh_hits.iter().map(|hit| hit.path.clone()).collect();
    let hits = fresh_hits
        .into_iter()
        .chain(
            hits.into_iter()
                .filter(|hit| !behind_set.contains(hit.path.as_str())),
        )
        .take(limit)
        .collect();
    Freshened {
        hits,
        fresh,
        stale: false,
    }
}

/// The note at `path` as a hit when its title or text holds every word.
/// Private and unreadable notes are skipped, as everywhere.
fn fresh_hit(root: &Path, path: &str, words: &[String]) -> Option<SearchHit> {
    let note = read_note(root, path).ok()?;
    let haystack = format!("{}\n{}", note.meta.title, note.content).to_lowercase();
    if !words.iter().all(|word| haystack.contains(word.as_str())) {
        return None;
    }
    // The line holding the most query words, the first one on a tie.
    let snippet = note
        .content
        .lines()
        .map(|line| {
            let folded = line.to_lowercase();
            let found = words
                .iter()
                .filter(|word| folded.contains(word.as_str()))
                .count();
            (found, line)
        })
        .filter(|(found, _)| *found > 0)
        .fold(
            None,
            |best: Option<(usize, &str)>, (found, line)| match best {
                Some((most, _)) if most >= found => best,
                _ => Some((found, line)),
            },
        )
        .map(|(_, line)| line.trim().chars().take(SNIPPET_CHARS).collect())
        .unwrap_or_default();
    Some(SearchHit {
        path: path.to_string(),
        title: note.meta.title,
        snippet,
        heading: None,
        score: 0.0,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    fn hit(path: &str) -> SearchHit {
        SearchHit {
            path: path.to_string(),
            title: path.to_string(),
            snippet: String::new(),
            heading: None,
            score: -1.0,
        }
    }

    #[test]
    fn notes_behind_the_index_are_read_from_disk_and_come_first() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join("Ada.md"),
            "# Ada\n\nAda now runs the pricing team\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("Bob.md"),
            "# Bob\n\nno longer about pricing\n",
        )
        .unwrap();
        fs::write(
            dir.path().join("Secret.md"),
            "---\nprivate: true\n---\n# Secret\n\npricing team\n",
        )
        .unwrap();
        let behind = behind(&["Ada.md", "Bob.md", "Secret.md"]);
        // The index still has Bob's old text matching, and an older note.
        let indexed = vec![hit("Bob.md"), hit("Old.md")];

        let out = freshen(dir.path(), &behind, Some("Pricing TEAM"), indexed, 10);
        assert!(!out.stale);
        let paths: Vec<&str> = out.hits.iter().map(|hit| hit.path.as_str()).collect();
        assert_eq!(paths, ["Ada.md", "Old.md"]);
        assert_eq!(out.fresh, HashSet::from(["Ada.md".to_string()]));
        assert_eq!(out.hits[0].snippet, "Ada now runs the pricing team");
    }

    #[test]
    fn operators_or_a_long_backlog_are_left_to_the_stale_flag() {
        let dir = tempfile::tempdir().unwrap();
        let one = behind(&["Ada.md"]);
        assert!(freshen(dir.path(), &one, None, Vec::new(), 10).stale);
        let paths: Vec<String> = (0..=MAX_BEHIND).map(|n| format!("n{n}.md")).collect();
        let many = behind(&paths.iter().map(String::as_str).collect::<Vec<_>>());
        assert!(freshen(dir.path(), &many, Some("pricing"), Vec::new(), 10).stale);
        let current = Staleness::default();
        let untouched = freshen(
            dir.path(),
            &current,
            Some("pricing"),
            vec![hit("Ada.md")],
            10,
        );
        assert!(!untouched.stale && untouched.fresh.is_empty() && untouched.hits.len() == 1);
    }

    fn behind(paths: &[&str]) -> Staleness {
        Staleness {
            changed: paths.len(),
            behind: paths.iter().map(|path| path.to_string()).collect(),
            ..Staleness::default()
        }
    }
}
