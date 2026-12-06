//! Stale lock recovery.
//!
//! Git guards every write with a `<file>.lock` it creates first and renames
//! into place last. A process killed between those two steps (iOS suspending
//! Kore mid-sync, a crash, a terminal git command killed with Ctrl-C) leaves
//! the lock behind, and from then on every commit fails with "the index is
//! locked" until a person deletes the file by hand. The phone has no way to
//! do that, so sync stayed on "Needs attention" forever.
//!
//! Before each write, Kore removes the locks nobody can still be holding:
//! - any lock older than [`STALE_LOCK_AGE`]: a real git write holds its lock
//!   for milliseconds, so ten minutes is far past any live writer;
//! - on iOS, any lock older than this process: the sandbox lets no other
//!   process write the repository, so a lock from before launch was left by a
//!   killed run of Kore itself.

use std::fs;
use std::path::Path;
use std::sync::LazyLock;
use std::time::{Duration, SystemTime};

/// How old a lock must be before Kore treats it as abandoned on a machine
/// where other programs (the git CLI, scripts) may write the repository too.
const STALE_LOCK_AGE: Duration = Duration::from_secs(10 * 60);

/// When this process started touching repositories. Forced at startup by
/// [`mark_process_start`] so it predates every lock Kore itself creates.
static PROCESS_START: LazyLock<SystemTime> = LazyLock::new(SystemTime::now);

/// Record the process start. Call once at startup, before any git command.
pub(crate) fn mark_process_start() {
    LazyLock::force(&PROCESS_START);
}

/// Lock files directly inside `.git` that a crashed write can leave behind.
const TOP_LEVEL_LOCKS: [&str; 6] = [
    "index.lock",
    "HEAD.lock",
    "ORIG_HEAD.lock",
    "FETCH_HEAD.lock",
    "packed-refs.lock",
    "config.lock",
];

/// Remove the abandoned locks in the repository at `git_dir`, logging each
/// one. Best effort: a lock that can't be read or removed is left for the
/// write to report as before.
pub(super) fn clear_stale_locks(git_dir: &Path) {
    clear_stale_locks_at(git_dir, SystemTime::now(), launch_cutoff());
}

/// On iOS nothing but Kore writes the repository, so a lock from before this
/// launch is abandoned whatever its age. Elsewhere only age decides.
fn launch_cutoff() -> Option<SystemTime> {
    if cfg!(target_os = "ios") {
        Some(*PROCESS_START)
    } else {
        None
    }
}

fn clear_stale_locks_at(git_dir: &Path, now: SystemTime, launch: Option<SystemTime>) {
    let mut candidates: Vec<_> = TOP_LEVEL_LOCKS
        .iter()
        .map(|name| git_dir.join(name))
        .collect();
    // `next-index-<pid>.lock`: libgit2's scratch index during a commit.
    if let Ok(entries) = fs::read_dir(git_dir) {
        candidates.extend(entries.flatten().map(|entry| entry.path()).filter(|path| {
            path.file_name()
                .and_then(|name| name.to_str())
                .is_some_and(|name| name.starts_with("next-index-") && name.ends_with(".lock"))
        }));
    }
    collect_ref_locks(&git_dir.join("refs"), &mut candidates);

    for path in candidates {
        let Ok(modified) = fs::metadata(&path).and_then(|meta| meta.modified()) else {
            continue;
        };
        if !is_stale(modified, now, launch) {
            continue;
        }
        match fs::remove_file(&path) {
            Ok(()) => tracing::warn!(lock = %path.display(), "removed stale git lock"),
            Err(err) => {
                tracing::warn!(lock = %path.display(), %err, "could not remove stale git lock")
            }
        }
    }
}

/// Every `*.lock` under `refs/` (a branch or remote-tracking ref mid-update).
fn collect_ref_locks(dir: &Path, out: &mut Vec<std::path::PathBuf>) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        match entry.file_type() {
            Ok(kind) if kind.is_dir() => collect_ref_locks(&path, out),
            Ok(kind) if kind.is_file() && path.extension().is_some_and(|ext| ext == "lock") => {
                out.push(path)
            }
            _ => {}
        }
    }
}

fn is_stale(modified: SystemTime, now: SystemTime, launch: Option<SystemTime>) -> bool {
    let old = now
        .duration_since(modified)
        .is_ok_and(|age| age >= STALE_LOCK_AGE);
    old || launch.is_some_and(|launch| modified < launch)
}

#[cfg(test)]
mod tests {
    use std::fs::File;

    use tempfile::tempdir;

    use super::*;

    fn lock_at(path: &Path, modified: SystemTime) {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        File::create(path).unwrap().set_modified(modified).unwrap();
    }

    #[test]
    fn removes_old_locks_and_keeps_fresh_ones() {
        let dir = tempdir().unwrap();
        let git = dir.path();
        let now = SystemTime::now();
        let old = now - Duration::from_secs(11 * 60);
        let fresh = now - Duration::from_secs(5);
        lock_at(&git.join("index.lock"), old);
        lock_at(&git.join("next-index-41.lock"), old);
        lock_at(&git.join("refs/heads/main.lock"), old);
        lock_at(&git.join("refs/remotes/origin/main.lock"), fresh);
        lock_at(&git.join("HEAD.lock"), fresh);
        // Not a lock: never touched, however old.
        lock_at(&git.join("refs/heads/main"), old);

        clear_stale_locks_at(git, now, None);

        assert!(!git.join("index.lock").exists());
        assert!(!git.join("next-index-41.lock").exists());
        assert!(!git.join("refs/heads/main.lock").exists());
        assert!(git.join("refs/remotes/origin/main.lock").exists());
        assert!(git.join("HEAD.lock").exists());
        assert!(git.join("refs/heads/main").exists());
    }

    #[test]
    fn launch_cutoff_clears_young_locks_left_by_a_previous_run() {
        let dir = tempdir().unwrap();
        let git = dir.path();
        let now = SystemTime::now();
        let launch = now - Duration::from_secs(30);
        lock_at(&git.join("index.lock"), now - Duration::from_secs(60));
        lock_at(&git.join("HEAD.lock"), now - Duration::from_secs(1));

        clear_stale_locks_at(git, now, Some(launch));

        assert!(!git.join("index.lock").exists());
        assert!(git.join("HEAD.lock").exists());
    }
}
