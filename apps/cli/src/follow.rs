//! The notes worth reading after one note, and why: the Rust side of
//! `packages/core/src/graph/follow-notes.ts`, which holds the reasons behind
//! the order. `fixtures/follow-parity.json` keeps the two the same.

use std::collections::{BTreeMap, HashMap, HashSet};

/// How many notes to follow come with a note an agent reads.
pub const FOLLOW_LIMIT: usize = 5;
/// Notes under one relation, so one long list never fills the answer.
const PER_RELATION: usize = 2;

/// A note around the one being read.
#[derive(Debug, Clone)]
pub struct FollowNote {
    pub path: String,
    /// The note's type (`type/meeting` is `meeting`).
    pub kind: Option<String>,
    /// When it last changed; only the order matters.
    pub updated: i64,
    pub daily: bool,
    /// Another note took its place.
    pub replaced: bool,
}

/// A link between two notes, as written: `from` links to `to`.
#[derive(Debug, Clone)]
pub struct FollowEdge {
    pub from: String,
    pub to: String,
    /// The property the link is the value of.
    pub relation: Option<String>,
}

/// A note worth reading next, and why.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NoteToFollow {
    pub path: String,
    pub why: String,
}

/// The key relations compare by: capitals, spaces and dashes don't tell two apart.
pub fn relation_key(relation: &str) -> String {
    relation
        .trim()
        .to_lowercase()
        .split(|character: char| character.is_whitespace() || character == '-')
        .filter(|word| !word.is_empty())
        .collect::<Vec<_>>()
        .join("_")
}

/// Whether a relation says that its note took the place of the one it names.
pub fn is_replaces_relation(relation: &str) -> bool {
    matches!(relation_key(relation).as_str(), "supersedes" | "replaces")
}

/// Whether a relation names the note that took this one's place.
pub fn is_replaced_by_relation(relation: &str) -> bool {
    matches!(
        relation_key(relation).as_str(),
        "superseded_by" | "replaced_by"
    )
}

/// One link seen from the center.
struct End<'a> {
    note: &'a FollowNote,
    relation: Option<&'a str>,
    is_out: bool,
}

/// The follow list as it fills: each note once, with its first reason.
#[derive(Default)]
struct Picked {
    paths: HashSet<String>,
    notes: Vec<NoteToFollow>,
}

impl Picked {
    fn add(&mut self, note: &FollowNote, why: impl Into<String>) {
        if self.paths.insert(note.path.clone()) {
            self.notes.push(NoteToFollow {
                path: note.path.clone(),
                why: why.into(),
            });
        }
    }
}

/// `ends` in groups by key, in the order the keys first appear.
fn grouped<'a, 'b>(
    ends: impl IntoIterator<Item = &'b End<'a>>,
    key_of: impl Fn(&End) -> String,
) -> Vec<Vec<&'b End<'a>>>
where
    'a: 'b,
{
    let mut position: BTreeMap<String, usize> = BTreeMap::new();
    let mut groups: Vec<Vec<&End>> = Vec::new();
    for end in ends {
        let index = *position.entry(key_of(end)).or_insert(groups.len());
        if index == groups.len() {
            groups.push(Vec::new());
        }
        groups[index].push(end);
    }
    groups
}

/// The notes to follow from `center`, best first. `notes` holds the notes
/// that may be offered: private ones are left out by the caller, and an edge
/// to a note that is not there counts for nothing.
pub fn notes_to_follow(
    center: &str,
    notes: &[FollowNote],
    edges: &[FollowEdge],
) -> Vec<NoteToFollow> {
    let by_path: HashMap<&str, &FollowNote> = notes
        .iter()
        .map(|note| (note.path.as_str(), note))
        .collect();
    let mut ends: Vec<End> = edges
        .iter()
        .filter(|edge| edge.relation.as_deref().map(relation_key).as_deref() != Some("up"))
        .filter_map(|edge| {
            let is_out = edge.from == center;
            if !is_out && edge.to != center {
                return None;
            }
            let other = if is_out { &edge.to } else { &edge.from };
            let note = by_path.get(other.as_str()).copied()?;
            (note.path != center).then_some(End {
                note,
                relation: edge.relation.as_deref(),
                is_out,
            })
        })
        .collect();
    ends.sort_by(|left, right| {
        (right.note.updated.cmp(&left.note.updated)).then(left.note.path.cmp(&right.note.path))
    });

    let mut picked = Picked::default();
    for end in &ends {
        let newer = end.relation.is_some_and(|relation| {
            if end.is_out {
                is_replaced_by_relation(relation)
            } else {
                is_replaces_relation(relation)
            }
        });
        if newer && !end.note.daily {
            picked.add(end.note, "newer version of this note");
        }
    }

    let is_offered = |note: &FollowNote| !note.daily && !note.replaced;
    let relations: Vec<&End> = ends
        .iter()
        .filter(|end| {
            is_offered(end.note)
                && end.relation.is_some_and(|relation| {
                    !is_replaces_relation(relation) && !is_replaced_by_relation(relation)
                })
        })
        .collect();
    let relation_of = |end: &End| relation_key(end.relation.unwrap_or_default());

    // The note's own relations, in the order its properties are written.
    let mut outgoing: Vec<&End> = relations.iter().copied().filter(|end| end.is_out).collect();
    outgoing.sort_by_key(|end| {
        edges
            .iter()
            .filter(|edge| edge.from == center)
            .position(|edge| edge.relation.as_deref() == end.relation)
    });
    for group in grouped(outgoing, relation_of) {
        for end in group.iter().take(PER_RELATION) {
            picked.add(end.note, end.relation.unwrap_or_default());
        }
    }

    let incoming = relations.iter().copied().filter(|end| !end.is_out);
    let by_kind = grouped(incoming, |end| {
        format!(
            "{}/{}",
            relation_of(end),
            end.note.kind.as_deref().unwrap_or_default()
        )
    });
    for group in by_kind {
        let latest = group[0];
        let kind = latest.note.kind.as_deref().unwrap_or("note");
        let count = group
            .iter()
            .map(|end| &end.note.path)
            .collect::<HashSet<_>>()
            .len();
        let why = if count > 1 {
            format!("latest {kind} of {count}")
        } else {
            format!(
                "{kind}, with this as {}",
                latest.relation.unwrap_or_default()
            )
        };
        picked.add(latest.note, why);
    }

    for end in &ends {
        if end.relation.is_none() && is_offered(end.note) {
            picked.add(end.note, "linked in the text");
        }
    }
    picked.notes.truncate(FOLLOW_LIMIT);
    picked.notes
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::Deserialize;

    #[derive(Deserialize)]
    struct Case {
        name: String,
        center: String,
        notes: Vec<CaseNote>,
        edges: Vec<CaseEdge>,
        follow: Vec<CaseFollow>,
    }

    #[derive(Deserialize)]
    struct CaseNote {
        path: String,
        r#type: Option<String>,
        updated: i64,
        #[serde(default)]
        daily: bool,
        #[serde(default)]
        replaced: bool,
    }

    #[derive(Deserialize)]
    struct CaseEdge {
        from: String,
        to: String,
        relation: Option<String>,
    }

    #[derive(Deserialize)]
    struct CaseFollow {
        path: String,
        why: String,
    }

    #[test]
    fn follows_the_same_notes_as_the_core() {
        let cases: Vec<Case> =
            serde_json::from_str(include_str!("../../../fixtures/follow-parity.json")).unwrap();
        for case in cases {
            let notes: Vec<FollowNote> = case
                .notes
                .into_iter()
                .map(|note| FollowNote {
                    path: note.path,
                    kind: note.r#type,
                    updated: note.updated,
                    daily: note.daily,
                    replaced: note.replaced,
                })
                .collect();
            let edges: Vec<FollowEdge> = case
                .edges
                .into_iter()
                .map(|edge| FollowEdge {
                    from: edge.from,
                    to: edge.to,
                    relation: edge.relation,
                })
                .collect();
            let want: Vec<NoteToFollow> = case
                .follow
                .into_iter()
                .map(|note| NoteToFollow {
                    path: note.path,
                    why: note.why,
                })
                .collect();
            assert_eq!(
                notes_to_follow(&case.center, &notes, &edges),
                want,
                "{}",
                case.name
            );
        }
    }
}
