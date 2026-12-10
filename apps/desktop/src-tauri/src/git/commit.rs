//! Stage-everything commit with the large-file guardrail.

use std::cell::RefCell;
use std::path::Path;

use git2::{DiffOptions, Index, IndexAddOption, Repository};
use serde::Serialize;

use crate::error::AppResult;

use super::commit_message::message_for_commit;
use super::repo::{ensure_clean_state, open_for_write, signature};

/// A file whose *changes* were withheld from staging because it is at/above
/// the size guardrail. Oversized-but-unchanged files are not reported — their
/// old version is already in the backup.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SkippedFile {
    /// Graph-relative path (forward-slashed) of the withheld file.
    pub path: String,
    pub size: u64,
}

/// Result of a commit attempt. `committed: false` means the tree was clean.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CommitOutcome {
    pub committed: bool,
    pub sha: Option<String>,
    /// Commits the local branch is ahead of the last-fetched remote (no
    /// network). The sync engine skips the push entirely when a debounced
    /// pass finds nothing committed and nothing ahead — pull-applied watcher
    /// events would otherwise buy a pointless network negotiation each time.
    pub ahead: usize,
    pub skipped_large_files: Vec<SkippedFile>,
}

/// Stage every change under the graph and commit. Returns `committed: false`
/// when the staged tree already matches HEAD — the sync engine uses that
/// (with `ahead`) to skip the network entirely, which is what makes the loop
/// safe: pull-applied writes match HEAD and produce no-ops.
pub(super) fn commit_all(
    root: &Path,
    fallback_message: &str,
    max_file_bytes: u64,
) -> AppResult<CommitOutcome> {
    let repo = open_for_write(root)?;
    ensure_clean_state(&repo)?;
    // In-memory hard guarantee, independent of any on-disk ignore file: the
    // runtime directory must never enter a backup commit (Plan 21 — a synced
    // `.kore/` is index corruption on every other device). Its `proposals/`
    // subtree is the one exception: it syncs by design (Plan 33, A2).
    repo.add_ignore_rule(&kore_index_schema::IGNORE_RULES.join("\n"))?;

    let mut index = repo.index()?;
    refresh_stat_cache(&repo, &index)?;
    let skipped = add_all_with_size_guard(&mut index, root, max_file_bytes)?;

    let parent = repo.head().ok().and_then(|head| head.peel_to_commit().ok());
    commit_index(
        &repo,
        &mut index,
        parent.as_ref(),
        None,
        fallback_message,
        skipped,
    )
}

/// Bring the index's cached file stats up to date with the working tree.
///
/// libgit2 decides "unchanged" from the stat data the index recorded (mtime,
/// ctime, size, inode). When that data goes stale while the contents do not
/// (the files were touched, restored, or moved with the app container on an
/// iPhone update), `add_all`/`update_all` hash every such file to prove it
/// unchanged, and never write the fresh stats back. Every commit then
/// re-reads the whole vault: about 13 s for a 2.2 GB vault on a fast Linux
/// box, minutes on a phone, which held `Syncing` on for good. A diff with
/// `update_index` pays that hash once and records the fresh stats, which
/// the caller's `index.write()` persists, so the next commit is back to
/// milliseconds.
fn refresh_stat_cache(repo: &Repository, index: &Index) -> AppResult<()> {
    let mut opts = DiffOptions::new();
    opts.update_index(true);
    repo.diff_index_to_workdir(Some(index), Some(&mut opts))?;
    Ok(())
}

/// Stage every change (adds, edits, deletes — `.gitignore` respected) into
/// `index` and write it, withholding files at/above `max_file_bytes`: GitHub
/// rejects >100 MB files and the rejection fails the *whole* push, so one
/// oversized video must not break backup for everything else. Returns the
/// files whose changes were withheld.
fn add_all_with_size_guard(
    index: &mut Index,
    root: &Path,
    max_file_bytes: u64,
) -> AppResult<Vec<SkippedFile>> {
    // Size + mtime already in the index, so the guard can tell "oversized and
    // unchanged" (skip silently — its old version is already backed up) from
    // "oversized changes being withheld" (skip and report). Size alone would
    // miss a same-length edit; matching git's own stat-based change detection
    // (mtime, at nanosecond precision where the index recorded it) closes
    // that without hashing gigabytes. When the index entry carries no nsec
    // component (libgit2 built without USE_NSEC), the comparison falls back
    // to whole seconds — a same-length edit inside that second is then
    // reported as withheld rather than silently matched, erring toward the
    // warning.
    let tracked_stats: std::collections::HashMap<String, (u32, i32, u32)> = index
        .iter()
        .map(|entry| {
            (
                String::from_utf8_lossy(&entry.path).into_owned(),
                (
                    entry.file_size,
                    entry.mtime.seconds(),
                    entry.mtime.nanoseconds(),
                ),
            )
        })
        .collect();

    let skipped: RefCell<Vec<SkippedFile>> = RefCell::new(Vec::new());
    let mut size_guard = |path: &Path, _spec: &[u8]| -> i32 {
        let Ok(meta) = root.join(path).metadata() else {
            // Deleted file: let the staging proceed so the removal is recorded.
            return 0;
        };
        if !meta.is_file() || meta.len() < max_file_bytes {
            return 0;
        }
        let rel = path.to_string_lossy().replace('\\', "/");
        let mtime = meta
            .modified()
            .ok()
            .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok());
        let (file_secs, file_nsecs) = mtime
            .map(|duration| (duration.as_secs() as i32, duration.subsec_nanos()))
            .unwrap_or((0, 0));
        let unchanged = match tracked_stats.get(&rel) {
            Some(&(size, secs, nsecs)) => {
                size == meta.len() as u32
                    && secs == file_secs
                    && (nsecs == 0 || nsecs == file_nsecs)
            }
            None => false,
        };
        let mut skipped = skipped.borrow_mut();
        if !unchanged && !skipped.iter().any(|file| file.path == rel) {
            skipped.push(SkippedFile {
                path: rel,
                size: meta.len(),
            });
        }
        1 // keep the oversized content out of the index either way
    };

    index.add_all(["*"], IndexAddOption::DEFAULT, Some(&mut size_guard))?;
    // add_all stages new + modified paths; update_all records deletions of
    // tracked files whose working copy is gone (and re-checks sizes for
    // tracked files that have since grown past the guardrail).
    index.update_all(["*"], Some(&mut size_guard))?;
    index.write()?;
    Ok(skipped.into_inner())
}

/// Ahead-count vs the last-fetched remote branch. When it can't be computed
/// it reports `1` so the engine errs toward pushing, never toward skipping.
fn ahead_of_remote(repo: &git2::Repository) -> usize {
    super::remote::local_delta(repo)
        .map(|delta| delta.ahead)
        .unwrap_or(1)
}

/// Who a [`commit_paths`] commit is authored by, and the trailer naming them.
pub(super) struct CommitAuthor {
    pub name: String,
    pub email: String,
    /// `Key: value` lines closing the message (e.g. `Kore-Agent: Grok`,
    /// then `Kore-Why: …` when the agent gave a reason).
    pub trailer: String,
}

/// Commit only `paths` (graph-relative; adds, edits and deletions), authored
/// by `author` and committed by the repository's own identity. Everything
/// else in the working tree stays uncommitted for the next
/// [`commit_all`]. Paths inside `.kore/` (other than `proposals/`), absolute paths, paths that
/// climb out of the graph, and files at/above the size guardrail are
/// ignored. `committed: false` when the paths match HEAD.
pub(super) fn commit_paths(
    root: &Path,
    paths: &[String],
    author: &CommitAuthor,
    fallback_message: &str,
    max_file_bytes: u64,
) -> AppResult<CommitOutcome> {
    let repo = open_for_write(root)?;
    ensure_clean_state(&repo)?;
    let parent = repo.head().ok().and_then(|head| head.peel_to_commit().ok());
    let mut index = repo.index()?;
    // Start from HEAD, so nothing staged earlier rides along.
    match &parent {
        Some(parent) => index.read_tree(&parent.tree()?)?,
        None => index.clear()?,
    }
    for rel in paths {
        if !is_committable(rel) {
            continue;
        }
        let rel_path = Path::new(rel);
        match root.join(rel_path).metadata() {
            Ok(meta) if meta.is_file() && meta.len() < max_file_bytes => {
                index.add_path(rel_path)?;
            }
            Ok(_) => {}
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => {
                // Already absent from HEAD is fine: nothing to record.
                let _ = index.remove_path(rel_path);
            }
            Err(err) => return Err(err.into()),
        }
    }
    commit_index(
        &repo,
        &mut index,
        parent.as_ref(),
        Some(author),
        fallback_message,
        Vec::new(),
    )
}

/// Commit `index` on HEAD unless its tree matches `parent`'s (or it is empty
/// on an unborn branch). `author` signs it with its trailer closing the
/// message; `None` is the repository's own identity. The on-disk index is
/// written so it matches the new HEAD.
fn commit_index(
    repo: &git2::Repository,
    index: &mut Index,
    parent: Option<&git2::Commit<'_>>,
    author: Option<&CommitAuthor>,
    fallback_message: &str,
    skipped_large_files: Vec<SkippedFile>,
) -> AppResult<CommitOutcome> {
    let tree_id = index.write_tree()?;
    let unchanged = match parent {
        Some(parent) => parent.tree_id() == tree_id,
        None => index.is_empty(),
    };
    if unchanged {
        return Ok(CommitOutcome {
            committed: false,
            sha: None,
            ahead: ahead_of_remote(repo),
            skipped_large_files,
        });
    }
    let tree = repo.find_tree(tree_id)?;
    let subject = message_for_commit(repo, parent, &tree, fallback_message)?;
    let committer = signature(repo)?;
    let (author_sig, message) = match author {
        Some(author) => (
            git2::Signature::now(&author.name, &author.email)?,
            format!("{subject}\n\n{}", author.trailer),
        ),
        None => (committer.clone(), subject),
    };
    let parents: Vec<&git2::Commit> = parent.into_iter().collect();
    let oid = repo.commit(
        Some("HEAD"),
        &author_sig,
        &committer,
        &message,
        &tree,
        &parents,
    )?;
    index.write()?;
    Ok(CommitOutcome {
        committed: true,
        sha: Some(oid.to_string()),
        ahead: ahead_of_remote(repo),
        skipped_large_files,
    })
}

/// A plain graph-relative path outside `.kore/`, or inside its synced
/// `proposals/` subtree.
fn is_committable(rel: &str) -> bool {
    let path = Path::new(rel);
    let mut components = path.components();
    !rel.is_empty()
        && path
            .components()
            .all(|component| matches!(component, std::path::Component::Normal(_)))
        && match components.next() {
            Some(first) if first.as_os_str() == kore_index_schema::KORE_DIR => components
                .next()
                .is_some_and(|second| second.as_os_str() == kore_index_schema::SYNCED_SUBDIR),
            Some(_) => true,
            None => false,
        }
}
