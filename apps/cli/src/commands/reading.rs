//! What comes with a note an agent reads: the notes to follow and why
//! ([`crate::follow`]), and the other notes that share its title. Both come
//! from the index, so without one a note is read alone. Every note offered is
//! public in the index and, checked again, on disk.

use std::cell::OnceCell;
use std::collections::{HashMap, HashSet};
use std::path::Path;

use rusqlite::Connection;
use serde::Serialize;

use crate::commands::still_public_on_disk;
use crate::error::CliError;
use crate::follow::{
    is_replaced_by_relation, is_replaces_relation, notes_to_follow, FollowEdge, FollowNote,
};
use crate::link_context::links_have_relation;

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FollowJson {
    pub note: String,
    pub title: String,
    pub why: String,
    /// RFC 3339 UTC timestamp of the last indexed update.
    pub updated_at: String,
}

/// Flattened into the JSON of a note that is read.
#[derive(Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AroundJson {
    /// Absent without an index, empty when nothing is linked.
    #[serde(skip_serializing_if = "Option::is_none")]
    follow: Option<Vec<FollowJson>>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    same_title: Vec<String>,
}

/// What is around the notes one command reads.
pub struct Surroundings<'a> {
    root: &'a Path,
    conn: Option<&'a Connection>,
    /// The vault's replaced notes, looked up once for every note read.
    replaced: OnceCell<HashSet<String>>,
}

impl<'a> Surroundings<'a> {
    pub fn new(root: &'a Path, conn: Option<&'a Connection>) -> Self {
        Self {
            root,
            conn,
            replaced: OnceCell::new(),
        }
    }

    /// What comes with `rel_path`, or nothing without a usable index: a lookup
    /// that fails never keeps the note itself from being read.
    pub fn of(&self, rel_path: &str) -> AroundJson {
        let Some(conn) = self.conn else {
            return AroundJson::default();
        };
        AroundJson {
            // An index from before relations were kept can't tell `up` or a
            // replaced note from any other link.
            follow: links_have_relation(conn)
                .then(|| self.follow(conn, rel_path).ok())
                .flatten(),
            same_title: same_title(self.root, conn, rel_path).unwrap_or_default(),
        }
    }

    fn follow(&self, conn: &Connection, center: &str) -> Result<Vec<FollowJson>, CliError> {
        let replaced = match self.replaced.get() {
            Some(replaced) => replaced,
            None => {
                let found = replaced_paths(conn)?;
                self.replaced.get_or_init(|| found)
            }
        };
        follow(self.root, conn, replaced, center)
    }
}

fn same_title(root: &Path, conn: &Connection, rel_path: &str) -> Result<Vec<String>, CliError> {
    let mut statement = conn.prepare(
        "SELECT path FROM notes
         WHERE title_key = (SELECT title_key FROM notes WHERE path = ?1)
           AND path != ?1 AND is_private = 0 AND kind != 'template'
         ORDER BY path",
    )?;
    let paths = statement
        .query_map([rel_path], |row| row.get::<_, String>(0))?
        .collect::<Result<Vec<_>, _>>()?;
    Ok(paths
        .into_iter()
        .filter(|path| still_public_on_disk(root, path))
        .collect())
}

/// The links in and out of `center`, in the order they are written.
fn edges_around(conn: &Connection, center: &str) -> Result<Vec<FollowEdge>, CliError> {
    let mut statement = conn.prepare(
        "SELECT source_path, target_path, relation, pos_from FROM backlinks WHERE source_path = ?1
         UNION SELECT source_path, target_path, relation, 0 FROM backlinks WHERE target_path = ?1
         ORDER BY 4",
    )?;
    let edges = statement
        .query_map([center], |row| {
            Ok(FollowEdge {
                from: row.get(0)?,
                to: row.get(1)?,
                relation: row.get(2)?,
            })
        })?
        .collect::<Result<_, _>>()?;
    Ok(edges)
}

/// The notes another note took the place of: said by the newer one
/// (`supersedes:`), by the note itself (`superseded_by:`) or by its status.
fn replaced_paths(conn: &Connection) -> Result<HashSet<String>, CliError> {
    let mut replaced = HashSet::new();
    let mut marked = conn.prepare(
        "SELECT note_path FROM note_properties
         WHERE key = 'status' AND lower(value) = 'superseded'",
    )?;
    for path in marked.query_map([], |row| row.get::<_, String>(0))? {
        replaced.insert(path?);
    }
    // Few links carry these names: the filter runs before the view resolves them.
    let mut statement = conn.prepare(
        "SELECT source_path, target_path, relation FROM backlinks
         WHERE relation IS NOT NULL AND (relation LIKE '%supersede%' OR relation LIKE '%replace%')",
    )?;
    let rows = statement.query_map([], |row| {
        Ok((
            row.get::<_, String>(0)?,
            row.get::<_, String>(1)?,
            row.get::<_, String>(2)?,
        ))
    })?;
    for row in rows {
        let (source, target, relation) = row?;
        if is_replaces_relation(&relation) {
            replaced.insert(target);
        } else if is_replaced_by_relation(&relation) {
            replaced.insert(source);
        }
    }
    Ok(replaced)
}

fn follow(
    root: &Path,
    conn: &Connection,
    replaced: &HashSet<String>,
    center: &str,
) -> Result<Vec<FollowJson>, CliError> {
    let edges = edges_around(conn, center)?;
    let mut statement = conn.prepare(
        "SELECT title, updated_at, daily_date IS NOT NULL,
                (SELECT min(tag_key) FROM tags WHERE note_path = notes.path AND tag_key LIKE 'type/_%')
         FROM notes WHERE path = ?1 AND is_private = 0 AND kind != 'template'",
    )?;
    let mut titles: HashMap<String, String> = HashMap::new();
    let mut notes: Vec<FollowNote> = Vec::new();
    let paths: HashSet<&String> = edges
        .iter()
        .flat_map(|edge| [&edge.from, &edge.to])
        .collect();
    for path in paths {
        let mut rows = statement.query([path])?;
        let Some(row) = rows.next()? else { continue };
        let tag: Option<String> = row.get(3)?;
        titles.insert(path.clone(), row.get::<_, String>(0)?);
        notes.push(FollowNote {
            path: path.clone(),
            kind: tag.and_then(|tag| tag.strip_prefix("type/").map(str::to_string)),
            updated: row.get(1)?,
            daily: row.get(2)?,
            replaced: replaced.contains(path),
        });
    }

    // The files decide what is private: one marked since the last index run
    // leaves the list, and the next in line takes its place.
    let picked = loop {
        let picked = notes_to_follow(center, &notes, &edges);
        let hidden: HashSet<String> = picked
            .iter()
            .filter(|note| !still_public_on_disk(root, &note.path))
            .map(|note| note.path.clone())
            .collect();
        if hidden.is_empty() {
            break picked;
        }
        notes.retain(|note| !hidden.contains(&note.path));
    };
    let updated: HashMap<&str, i64> = notes
        .iter()
        .map(|note| (note.path.as_str(), note.updated))
        .collect();
    Ok(picked
        .into_iter()
        .map(|note| FollowJson {
            title: titles.get(&note.path).cloned().unwrap_or_default(),
            updated_at: updated
                .get(note.path.as_str())
                .and_then(|ms| jiff::Timestamp::from_millisecond(*ms).ok())
                .map(|stamp| stamp.to_string())
                .unwrap_or_default(),
            note: note.path,
            why: note.why,
        })
        .collect())
}
