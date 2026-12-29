//! The mass-deletion guard on the host's sync, the same rule the app's git
//! sync and Kore Cloud apply (`packages/core/src/sync/mass-deletion.ts`): an
//! integration or push that would delete much of the vault waits for the
//! owner's yes (`kore sync --confirm-deletions`) instead of running.
//!
//! On 27 Nov 2026 a commit holding only two files was merged by a sync job
//! that checked nothing and deleted 10,359 notes. This host runs unattended,
//! so it must never be the one that does that.

use serde::Serialize;

use super::Git;
use crate::error::CliError;

/// A deletion at least this large waits for the owner, whatever the vault's
/// size (20 since 2026-12-15, the apps' threshold).
const MASS_DELETION_FILES: usize = 20;

/// Which way a held-back deletion would have gone.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Direction {
    /// Taking the remote in would delete files in this clone.
    Incoming,
    /// Pushing would delete files on the remote, and so on every device.
    Outgoing,
}

/// A sync pass held back before a mass deletion; nothing was deleted.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Paused {
    pub direction: Direction,
    pub deleted: usize,
    pub tracked: usize,
}

impl Paused {
    pub fn message(&self) -> String {
        let share = format!("{} of {} files", self.deleted, self.tracked);
        match self.direction {
            Direction::Incoming => format!(
                "sync paused: the remote would delete {share} here. Nothing has been deleted; \
                 run `kore sync --confirm-deletions` if that is intended."
            ),
            Direction::Outgoing => format!(
                "sync paused: this host would delete {share} on the remote. Nothing has been \
                 pushed; run `kore sync --confirm-deletions` if that is intended."
            ),
        }
    }
}

/// Whether deleting `deleted` files needs the owner's yes.
pub fn is_mass_deletion(deleted: usize) -> bool {
    deleted >= MASS_DELETION_FILES
}

/// The pause `direction`'s move from the merge base of `HEAD` and `upstream`
/// to `side` calls for, if any. A remote started over has no history in common
/// with the clone, so it is compared with what the clone has.
pub(super) fn check(
    git: &Git,
    upstream: &str,
    side: &str,
    direction: Direction,
) -> Result<Option<Paused>, CliError> {
    let base = git.run(&["merge-base", "HEAD", upstream])?;
    let base = if base.success {
        base.stdout
    } else {
        "HEAD".to_string()
    };
    // A file moved unchanged is a rename, so moving a folder never reads as a wipe.
    let deleted = lines(&git.ok(&[
        "diff",
        "--name-only",
        "--diff-filter=D",
        "--find-renames=100%",
        &base,
        side,
    ])?);
    if !is_mass_deletion(deleted) {
        return Ok(None);
    }
    let tracked = lines(&git.ok(&["ls-tree", "-r", "--name-only", &base])?);
    Ok(Some(Paused {
        direction,
        deleted,
        tracked,
    }))
}

fn lines(text: &str) -> usize {
    text.lines().filter(|line| !line.is_empty()).count()
}

#[cfg(test)]
mod tests {
    use super::is_mass_deletion;

    #[test]
    fn matches_the_apps_threshold() {
        assert!(is_mass_deletion(20));
        assert!(!is_mass_deletion(19));
    }
}
