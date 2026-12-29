//! One process at a time on the clone: `kore mcp --sync` and a `kore sync`
//! from cron are two, and either would take the other's half-written tree and
//! journal for what a dead one left. Whoever holds the lock reads the journal
//! anew and first undoes what a process that died in the middle left behind.

use std::fs;
use std::path::{Path, PathBuf};

use super::git::Git;
use super::journal::Journal;
use crate::error::CliError;

/// Kore's own folder in the clone's git directory (`.git/kore-sync`).
pub(super) struct StateDir(PathBuf);

/// The clone, taken until this is dropped. The system lets go of the lock when
/// the process dies, however it dies.
pub(super) struct Hold {
    pub(super) journal: Journal,
    _lock: fs::File,
}

impl StateDir {
    pub(super) fn of(git: &Git) -> Result<Self, CliError> {
        let dir = git.dir.join("kore-sync");
        fs::create_dir_all(&dir)?;
        Ok(Self(dir))
    }

    /// Wait for the process that has the clone, then take it. Refused while a
    /// rebase, merge or cherry-pick someone started by hand is not finished:
    /// it is theirs to settle.
    pub(super) fn hold(&self, git: &Git) -> Result<Hold, CliError> {
        let lock = fs::File::create(self.0.join("lock"))?;
        lock.lock()?;
        self.recover(git)?;
        if let Some(command) = git.unfinished()? {
            return Err(CliError::Usage(format!(
                "a git {command} in {} is not finished: finish it or undo it \
                 (`git status` says how), and Kore syncs again",
                git.root.display()
            )));
        }
        Ok(Hold {
            journal: Journal::load(self.0.join("journal.jsonl"))?,
            _lock: lock,
        })
    }

    fn marker(&self) -> PathBuf {
        self.0.join("integrating")
    }

    fn writing(&self) -> PathBuf {
        self.0.join("writing")
    }

    /// Say that `command` is changing the clone, until [`Self::end_write`].
    pub(super) fn begin_write(&self, command: &str) -> Result<(), CliError> {
        Ok(fs::write(self.writing(), command)?)
    }

    /// Say that what was written has its commit, or was undone.
    pub(super) fn end_write(&self) -> Result<(), CliError> {
        remove(&self.writing())
    }

    /// The command a process died in, whose changes may still be in the clone.
    pub(super) fn interrupted(&self) -> Result<Option<String>, CliError> {
        read(&self.writing())
    }

    /// Say that Kore is moving its commits onto the remote's, with `HEAD` off
    /// `branch` until they are all there.
    pub(super) fn begin(&self, branch: &str) -> Result<(), CliError> {
        Ok(fs::write(self.marker(), branch)?)
    }

    /// Say that `HEAD` is on its branch again.
    pub(super) fn end(&self) -> Result<(), CliError> {
        remove(&self.marker())
    }

    /// Put `HEAD` back on its branch when a process died between
    /// [`Self::begin`] and [`Self::end`]. The branch only moves once every
    /// commit is in place, so it still has them all as they were.
    pub(super) fn recover(&self, git: &Git) -> Result<(), CliError> {
        let Some(branch) = read(&self.marker())? else {
            return Ok(());
        };
        if git.unfinished()? == Some("rebase") {
            git.ok(&["rebase", "--quit"])?;
        }
        if !git.run(&["symbolic-ref", "--quiet", "HEAD"])?.success {
            let _ = git.run(&["cherry-pick", "--quit"]);
            git.ok(&["checkout", "--force", "--quiet", branch.trim()])?;
            // A new note an operation had just made again is still there.
            self.begin_write("replay")?;
        }
        self.end()
    }
}

fn read(path: &Path) -> Result<Option<String>, CliError> {
    match fs::read_to_string(path) {
        Ok(text) => Ok(Some(text)),
        Err(err) if err.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(err) => Err(err.into()),
    }
}

fn remove(path: &Path) -> Result<(), CliError> {
    match fs::remove_file(path) {
        Err(err) if err.kind() != std::io::ErrorKind::NotFound => Err(err.into()),
        _ => Ok(()),
    }
}
