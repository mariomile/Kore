//! The synced clone's `git`, and what the host reads from its history.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};

use kore_graph_paths::{classify, has_pruned_component, is_safe_visible, DESCRIPTION_SUFFIX};
use kore_index_schema::{KORE_DIR, SYNCED_SUBDIR};

use crate::error::CliError;

/// Who signs the host's commits.
const AUTHOR_NAME: &str = "Kore host";
const AUTHOR_EMAIL: &str = "kore-host@localhost";

/// The commit trailer holding the journaled operation's id: how the host
/// knows, after a crash or a rebase, which operations already landed.
pub(super) const OPERATION_TRAILER: &str = "Kore-Operation";

/// Thin wrapper over the `git` binary, rooted at the clone.
pub(super) struct Git {
    pub(super) root: PathBuf,
    /// The clone's git directory.
    pub(super) dir: PathBuf,
}

pub(super) struct GitOutput {
    pub(super) success: bool,
    pub(super) stdout: String,
    pub(super) stderr: String,
}

/// One commit as the journal compares it.
pub(super) struct Commit {
    pub(super) sha: String,
    pub(super) subject: String,
    /// The operations it carries, comma-separated when commits were squashed.
    pub(super) operations: String,
}

impl Git {
    /// The clone at `root`; `None` when it is not a git working tree.
    pub(super) fn open(root: &Path) -> Result<Option<Self>, CliError> {
        let mut git = Self {
            root: root.to_path_buf(),
            dir: PathBuf::new(),
        };
        let inside = git.run(&["rev-parse", "--is-inside-work-tree"])?;
        if !inside.success || inside.stdout != "true" {
            return Ok(None);
        }
        git.dir = PathBuf::from(git.ok(&["rev-parse", "--absolute-git-dir"])?);
        Ok(Some(git))
    }

    fn output(&self, args: &[&str], input: &[u8]) -> Result<Output, CliError> {
        let run = || {
            let mut child = Command::new("git")
                .arg("-C")
                .arg(&self.root)
                .args(["-c", &format!("user.name={AUTHOR_NAME}")])
                .args(["-c", &format!("user.email={AUTHOR_EMAIL}")])
                .args(["-c", "commit.gpgsign=false"])
                .args(args)
                .env("GIT_TERMINAL_PROMPT", "0")
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn()?;
            if let Some(mut stdin) = child.stdin.take() {
                // A git that stops reading says why in its own answer.
                let _ = stdin.write_all(input);
            }
            child.wait_with_output()
        };
        run().map_err(|err| CliError::runtime(format!("could not run git: {err}")))
    }

    pub(super) fn run(&self, args: &[&str]) -> Result<GitOutput, CliError> {
        self.run_with(args, &[])
    }

    fn run_with(&self, args: &[&str], input: &[u8]) -> Result<GitOutput, CliError> {
        let output = self.output(args, input)?;
        Ok(GitOutput {
            success: output.status.success(),
            stdout: String::from_utf8_lossy(&output.stdout).trim().to_string(),
            stderr: String::from_utf8_lossy(&output.stderr).trim().to_string(),
        })
    }

    /// Run and require success.
    pub(super) fn ok(&self, args: &[&str]) -> Result<String, CliError> {
        self.ok_with(args, &[])
    }

    fn ok_with(&self, args: &[&str], input: &[u8]) -> Result<String, CliError> {
        let output = self.run_with(args, input)?;
        if output.success {
            Ok(output.stdout)
        } else {
            Err(CliError::runtime(format!(
                "git {} failed: {}",
                args.join(" "),
                output.stderr
            )))
        }
    }

    pub(super) fn count(&self, range: &str) -> Result<usize, CliError> {
        let count = self.ok(&["rev-list", "--count", range])?;
        count
            .parse()
            .map_err(|_| CliError::runtime(format!("git rev-list gave {count:?}")))
    }

    /// Whether anything waits for a commit: a change to a file in the history,
    /// or a new file Kore syncs.
    pub(super) fn dirty(&self) -> Result<bool, CliError> {
        self.changed_since(&[])
    }

    /// The new files Kore syncs. Any other (a `.env`, a script) is left where
    /// it is: nobody asked for it to be on every device.
    pub(super) fn new_files(&self) -> Result<Vec<String>, CliError> {
        let mut files = self.untracked()?;
        files.retain(|path| is_synced(path));
        Ok(files)
    }

    /// How many new files stay in the clone because Kore does not sync them.
    pub(super) fn unpublished(&self) -> Result<usize, CliError> {
        let files = self.untracked()?;
        Ok(files.iter().filter(|path| !is_synced(path)).count())
    }

    fn untracked(&self) -> Result<Vec<String>, CliError> {
        self.paths(&["ls-files", "--others", "--exclude-standard", "-z"])
    }

    /// The paths a git command run with `-z` lists.
    fn paths(&self, args: &[&str]) -> Result<Vec<String>, CliError> {
        let output = self.output(args, &[])?;
        if !output.status.success() {
            let said = String::from_utf8_lossy(&output.stderr);
            let command = args.join(" ");
            return Err(CliError::runtime(format!("git {command} failed: {said}")));
        }
        Ok(output
            .stdout
            .split(|byte| *byte == 0)
            .filter(|path| !path.is_empty())
            .map(|path| String::from_utf8_lossy(path).into_owned())
            .collect())
    }

    /// What `commit` did that `HEAD` does not have: the files it changed that
    /// read otherwise there, except those the commit `again` changed too.
    pub(super) fn left_out(
        &self,
        commit: &str,
        again: Option<&str>,
    ) -> Result<Vec<String>, CliError> {
        let diff = ["diff-tree", "--no-commit-id", "--name-only", "--root"];
        let changed = |trees: &[&str]| self.paths(&[&diff[..], &["-r", "-z"], trees].concat());
        let mut files = changed(&[commit])?;
        let differ = changed(&[commit, "HEAD"])?;
        let redone = again.map_or(Ok(Vec::new()), |again| changed(&[again]))?;
        files.retain(|file| differ.contains(file) && !redone.contains(file));
        Ok(files)
    }

    /// Stage what [`Self::dirty`] counts.
    pub(super) fn stage(&self) -> Result<(), CliError> {
        self.ok(&["add", "--update"])?;
        let files = self.new_files()?;
        if files.is_empty() {
            return Ok(());
        }
        let from_stdin = ["--pathspec-from-file=-", "--pathspec-file-nul"];
        let add = [&["--literal-pathspecs", "add"], &from_stdin[..]].concat();
        self.ok_with(&add, files.join("\0").as_bytes()).map(drop)
    }

    /// Whether [`Self::dirty`] counts more than the `earlier` new files.
    pub(super) fn changed_since(&self, earlier: &[String]) -> Result<bool, CliError> {
        let changed = self.ok(&["status", "--porcelain", "--untracked-files=no"])?;
        Ok(!changed.is_empty() || self.new_files()? != earlier)
    }

    /// Drop what [`Self::dirty`] counts, except the `earlier` new files.
    pub(super) fn restore(&self, earlier: &[String]) -> Result<(), CliError> {
        self.ok(&["reset", "--hard", "--quiet"])?;
        for file in self.new_files()? {
            if !earlier.contains(&file) {
                std::fs::remove_file(self.root.join(file))?;
            }
        }
        Ok(())
    }

    /// The git command that stopped half way in the clone, if any. Its files
    /// may hold conflict markers, so nothing is committed until it is settled.
    pub(super) fn unfinished(&self) -> Result<Option<&'static str>, CliError> {
        let states = [
            ("rebase-merge", "rebase"),
            ("rebase-apply", "rebase"),
            ("CHERRY_PICK_HEAD", "cherry-pick"),
            ("REVERT_HEAD", "revert"),
            ("MERGE_HEAD", "merge"),
        ];
        if let Some((_, command)) = states.iter().find(|(file, _)| self.dir.join(file).exists()) {
            return Ok(Some(command));
        }
        let unmerged = self.ok(&["ls-files", "--unmerged"])?;
        Ok((!unmerged.is_empty()).then_some("merge"))
    }

    /// The commits `git log` lists for `selection`, oldest first. A merge is
    /// not one of them: what it brings together is, commit by commit.
    pub(super) fn commits(&self, selection: &[&str]) -> Result<Vec<Commit>, CliError> {
        self.log(&[&["--no-merges"], selection].concat())
    }

    /// The merges in `range` that hold more than git's own merge of their
    /// parents: a conflict settled by hand, or a change slipped in.
    pub(super) fn merges_by_hand(&self, range: &str) -> Result<Vec<Commit>, CliError> {
        let mut by_hand = Vec::new();
        for merge in self.log(&["--merges", range])? {
            let of = |what: &str| self.ok(&["rev-parse", &format!("{}{what}", merge.sha)]);
            let parents = of("^@")?;
            let parents: Vec<&str> = parents.lines().collect();
            let merge_tree = ["merge-tree", "--write-tree", "--no-messages"];
            let own = self.run(&[&merge_tree[..], &parents].concat())?;
            if !own.success || own.stdout != of("^{tree}")? {
                by_hand.push(merge);
            }
        }
        Ok(by_hand)
    }

    fn log(&self, selection: &[&str]) -> Result<Vec<Commit>, CliError> {
        let format = format!(
            "--format=%H%x09%(trailers:key={OPERATION_TRAILER},valueonly,separator=%x2C)%x09%s"
        );
        let log = self.ok(&[&["log", "--reverse", &format], selection].concat())?;
        Ok(log
            .lines()
            .filter_map(|line| {
                let mut fields = line.splitn(3, '\t').map(str::to_string);
                Some(Commit {
                    sha: fields.next()?,
                    operations: fields.next()?,
                    subject: fields.next()?,
                })
            })
            .collect())
    }

    /// Put `commit` on top of `HEAD`; `false`, changing nothing, when it does
    /// not go there. A commit whose change is already there counts as applied.
    pub(super) fn pick(&self, commit: &Commit) -> Result<bool, CliError> {
        if self.run(&["cherry-pick", &commit.sha])?.success {
            return Ok(true);
        }
        let applied = !self.dirty()?;
        let leave = if applied { "--skip" } else { "--abort" };
        Ok(self.run(&["cherry-pick", leave])?.success && applied)
    }
}

/// Whether Kore syncs the file at `path`: a note, an attachment, an asset's
/// description or a proposal.
fn is_synced(path: &str) -> bool {
    if path.starts_with(&format!("{KORE_DIR}/{SYNCED_SUBDIR}/")) {
        return true;
    }
    let is_description = path.ends_with(DESCRIPTION_SUFFIX) && is_safe_visible(path);
    !has_pruned_component(path) && (is_description || classify(path).is_some())
}
