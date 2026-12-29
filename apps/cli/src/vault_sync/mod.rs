//! `kore mcp --sync` and `kore sync` — keep a git clone of the vault in step
//! with its remote, so `kore mcp --http` can run on an always-on host while
//! the Mac keeps editing the same vault (Plan 32, slice 2).
//!
//! Two writers share one git remote: the Mac (the app's git sync, or any job
//! that commits and pushes) and the host, whose only writer is this module.
//! The host never merges text. Every write an agent makes is a *structural*
//! CLI operation (append a bullet, claim a new file, splice one frontmatter
//! key, one tag line, one task marker), so the host records the operation
//! itself in a journal next to its commit. This module is the only one that
//! commits here: the memory kit's script, which commits on its own
//! elsewhere, is told not to ([`leaving_the_commit`]). When the remote has
//! moved:
//!
//! 1. no unpushed host commits: fast-forward;
//! 2. unpushed commits that rebase cleanly: rebase;
//! 3. a rebase that conflicts: abort, reset to the remote, and **replay** the
//!    journal's operations through the CLI on top of the Mac's version.
//!    Commits the journal does not know (made by hand, or by an older host)
//!    are picked back on top first.
//!
//! Whatever was written here and is not in the result (a commit that conflicts,
//! an operation that no longer applies, a note edited by hand while one ran)
//! stays on a `kore-kept/…` branch of the clone and is reported.
//!
//! Replay re-runs the same subcommand with the same arguments, so privacy,
//! path and write rules stay the CLI's, and the result is what the agent
//! would have got had it written a moment later. The host therefore never
//! commits conflict markers and never wedges. Conflicts can still happen on the
//! *Mac*, where the app's git sync already commits them as markers (Plan 12).
//!
//! The journal is the source of truth after a crash. A write runs, enters the
//! journal, then is committed with its id in a `Kore-Operation` trailer, and
//! leaves the journal only once pushed. So a journaled operation whose id is
//! nowhere in the history still has to be replayed, and one whose id is there
//! landed already, whatever moment the process died at. One that died before it
//! was journaled left a marker ([`StateDir::begin_write`]), and what it wrote is
//! committed as it is. The agent gets the answer of the last run: a claim that
//! lost to one pushed meanwhile is answered as refused.
//!
//! After every pull that changed files, and after every write, the index is
//! refreshed with `kore index` so search sees the new state.
//!
//! One process works on the clone at a time ([`hold`]), so a `kore sync` from
//! cron can run beside the server.
//!
//! The clone must be dedicated to the host: a dirty working tree at start is
//! refused, only what Kore syncs is ever committed ([`Git::stage`]), and `.kore/` (bar `proposals/`) is added to `.git/info/exclude` (never to the
//! vault's own `.gitignore`) so the index is never committed.

use std::collections::HashMap;
use std::fs;
use std::io::Write;
use std::path::Path;
use std::sync::RwLock;

use serde::Serialize;

use crate::agent_identity::AgentIdentity;
use crate::error::CliError;
use crate::mcp::kit::leaving_the_commit;
use crate::mcp::task_tools::only_reads;
use crate::mcp::{RunOutput, Runner};

mod deletions;
mod git;
mod hold;
mod journal;
use deletions::Direction;
pub use deletions::Paused;
use git::{Git, GitOutput, OPERATION_TRAILER};
use hold::StateDir;
pub use journal::Operation;
use journal::{new_id, Journal};

/// Subcommands that only read. Anything else (including subcommands added
/// later) is treated as a write: serialized, committed when it changed the
/// tree, and journaled. A test holds the list to the effect each MCP tool
/// declares.
const READS: &[&str] = &[
    "today",
    "search",
    "show",
    "read",
    "path",
    "open",
    "tasks",
    "backlinks",
    "recent",
    "collection",
    "info",
    "guide",
    "tags",
    "list",
    "properties",
    "links",
    "grep",
    "route",
    "explain",
    "skills",
    "active",
    "coverage",
    "neighborhood",
    "lint",
    "library",
];

/// Attempts at fetch → integrate → push before giving up until the next sync.
const PUSH_ATTEMPTS: usize = 3;

pub(crate) fn is_read(args: &[String]) -> bool {
    let Some(subcommand) = args.first() else {
        return true;
    };
    if subcommand == "task" {
        let tool = args.iter().skip(1).find(|arg| !arg.starts_with('-'));
        return tool.is_some_and(|tool| only_reads(tool));
    }
    READS.contains(&subcommand.as_str()) && !args.iter().any(|arg| arg == "--init")
}

/// Where the host's clone syncs to.
#[derive(Debug, Clone)]
pub struct SyncOptions {
    /// The git remote (default `origin`).
    pub remote: String,
    /// The branch; `None` means the clone's current branch.
    pub branch: Option<String>,
}

impl Default for SyncOptions {
    fn default() -> Self {
        Self {
            remote: "origin".into(),
            branch: None,
        }
    }
}

/// What one sync pass did, for logs and `kore sync --json`.
#[derive(Debug, Default, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SyncReport {
    /// Remote commits taken in.
    pub pulled: usize,
    /// Host commits pushed.
    pub pushed: usize,
    /// Operations re-run on top of the remote after a conflicting rebase.
    pub replayed: usize,
    /// What was written here and is not on the remote, with the branch of the
    /// clone that keeps it: a refused operation with the reason, an edit made
    /// while an operation ran, a commit made outside kore.
    pub dropped: Vec<String>,
    /// New files here that Kore does not sync, so nobody else has them.
    pub unpublished: usize,
    /// Whether the index was refreshed.
    pub reindexed: bool,
    /// Set when the remote could not be reached; writes stay journaled.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub offline: Option<String>,
    /// Set when the pass stopped before a mass deletion; nothing was deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub paused: Option<Paused>,
}

impl SyncReport {
    /// The line about new files that stay here, when there are any.
    pub fn unpublished_line(&self) -> Option<String> {
        let what = match self.unpublished {
            0 => return None,
            1 => "1 new file here is not a note or an attachment, so it was".to_string(),
            count => format!("{count} new files here are not notes or attachments, so they were"),
        };
        Some(format!("{what} not published"))
    }

    /// This report and the one of what came after it, as one.
    pub fn then(mut self, later: Self) -> Self {
        self.pulled += later.pulled;
        self.pushed += later.pushed;
        self.replayed += later.replayed;
        self.dropped.extend(later.dropped);
        self.reindexed |= later.reindexed;
        Self {
            unpublished: later.unpublished,
            offline: later.offline,
            paused: later.paused,
            ..self
        }
    }
}

/// One pass under way: what it did, and what each replayed operation answered.
#[derive(Default)]
struct Pass {
    report: SyncReport,
    answers: HashMap<String, RunOutput>,
}

/// A git-synced vault in front of a [`Runner`]. Reads run concurrently;
/// writes and syncs are exclusive, so nothing reads a tree mid-reset.
pub struct VaultSync<R: Runner> {
    inner: R,
    git: Git,
    remote: String,
    branch: String,
    /// Exclusive for writes and syncs, shared for reads.
    tree: RwLock<()>,
    /// The same between processes, and what outlives them.
    state: StateDir,
    /// Print what each sync did on stderr (the long-running server does).
    pub log: bool,
}

impl<R: Runner> VaultSync<R> {
    /// Prepare `root` (a git clone) for syncing through `inner`, which runs
    /// `kore` subcommands against the same folder.
    pub fn open(root: &Path, inner: R, options: SyncOptions) -> Result<Self, CliError> {
        let git = Git::open(root)?.ok_or_else(|| {
            CliError::Usage(format!(
                "--sync needs the graph to be a git clone; {} is not one",
                root.display()
            ))
        })?;
        if !git.run(&["remote", "get-url", &options.remote])?.success {
            return Err(CliError::Usage(format!(
                "the clone has no git remote named {}",
                options.remote
            )));
        }
        let state = StateDir::of(&git)?;
        let hold = state.hold(&git)?;
        let branch = match options.branch {
            Some(branch) => branch,
            None => git.ok(&["symbolic-ref", "--short", "HEAD"]).map_err(|_| {
                CliError::Usage("--sync needs a checked-out branch (HEAD is detached)".into())
            })?,
        };
        exclude_index(&git)?;
        // Changes left by a write that was cut short are still to be committed.
        let is_ours = state.interrupted()?.is_some()
            || !missing(&git, &options.remote, &hold.journal)?.is_empty();
        if git.dirty()? && !is_ours {
            return Err(CliError::Usage(format!(
                "{} has uncommitted changes; the synced clone must only be written by kore \
                 (commit or discard them first)",
                root.display()
            )));
        }
        Ok(Self {
            inner,
            git,
            remote: options.remote,
            branch,
            tree: RwLock::new(()),
            state,
            log: false,
        })
    }

    fn upstream(&self) -> String {
        format!("{}/{}", self.remote, self.branch)
    }

    /// Fetch, integrate the remote, push what the host wrote, and refresh
    /// the index when anything changed.
    /// A pass that would delete much of the vault, either way, stops with
    /// [`SyncReport::paused`] set instead.
    pub fn sync(&self) -> Result<SyncReport, CliError> {
        self.pass(false)
    }

    /// [`VaultSync::sync`] with the owner's yes to a mass deletion.
    pub fn sync_confirming_deletions(&self) -> Result<SyncReport, CliError> {
        self.pass(true)
    }

    fn pass(&self, confirm_deletions: bool) -> Result<SyncReport, CliError> {
        let _tree = self.tree.write().unwrap_or_else(|err| err.into_inner());
        let mut hold = self.state.hold(&self.git)?;
        let mut pass = Pass::default();
        self.integrate(&mut hold.journal, &mut pass, confirm_deletions)?;
        self.finish(&mut pass, false);
        Ok(pass.report)
    }

    /// Refresh the index when the pass, or the write it carried, `changed`
    /// the tree, and say what happened.
    fn finish(&self, pass: &mut Pass, changed: bool) {
        let report = &mut pass.report;
        if changed || report.pulled > 0 || report.replayed > 0 {
            report.reindexed = self.reindex();
        }
        report.unpublished = self.git.unpublished().unwrap_or_default();
        if self.log {
            log_report(report);
        }
    }

    fn integrate(
        &self,
        journal: &mut Journal,
        pass: &mut Pass,
        confirm_deletions: bool,
    ) -> Result<(), CliError> {
        let upstream = self.upstream();
        let guard = |side: &str, direction| {
            if confirm_deletions {
                Ok(None)
            } else {
                deletions::check(&self.git, &upstream, side, direction)
            }
        };
        self.settle(journal, pass)?;
        for _ in 0..PUSH_ATTEMPTS {
            let fetch = self
                .git
                .run(&["fetch", "--quiet", &self.remote, &self.branch])?;
            if !fetch.success {
                pass.report.offline = Some(fetch.stderr);
                return Ok(());
            }
            let behind = self.git.count(&format!("HEAD..{upstream}"))?;
            if behind > 0 {
                if let Some(paused) = guard(&upstream, Direction::Incoming)? {
                    pass.report.paused = Some(paused);
                    return Ok(());
                }
                pass.report.pulled += behind;
                if self.git.count(&format!("{upstream}..HEAD"))? == 0 {
                    self.git.ok(&["merge", "--ff-only", "--quiet", &upstream])?;
                } else {
                    self.go_on_top_of(&upstream, journal, pass)?;
                }
            }
            let ahead = self.git.count(&format!("{upstream}..HEAD"))?;
            if ahead == 0 {
                return journal.clear();
            }
            if let Some(paused) = guard("HEAD", Direction::Outgoing)? {
                pass.report.paused = Some(paused);
                return Ok(());
            }
            let refspec = format!("HEAD:refs/heads/{}", self.branch);
            let push = self
                .git
                .run(&["push", "--quiet", "--porcelain", &self.remote, &refspec])?;
            if push.success {
                // Update the remote-tracking ref the push moved.
                let _ = self
                    .git
                    .run(&["fetch", "--quiet", &self.remote, &self.branch]);
                pass.report.pushed += ahead;
                return journal.clear();
            }
            if !rejected(&push) {
                pass.report.offline = Some(push.stderr);
                return Ok(());
            }
            // Someone pushed in between: fetch and integrate again.
        }
        Err(CliError::runtime(format!(
            "the remote kept moving; {} write(s) stay journaled for the next sync",
            journal.operations.len()
        )))
    }

    /// Put the host's commits on top of the remote's.
    fn go_on_top_of(
        &self,
        upstream: &str,
        journal: &mut Journal,
        pass: &mut Pass,
    ) -> Result<(), CliError> {
        // A rebase leaves merges out, and with them what was settled in one.
        let by_hand = self.git.merges_by_hand(&format!("{upstream}..HEAD"))?;
        self.state.begin(&self.branch)?;
        if by_hand.is_empty() && self.rebase(upstream)? {
            return self.state.end();
        }
        let moved = self.start_over(upstream, &by_hand, journal, pass);
        if moved.is_err() {
            self.state.recover(&self.git)?;
        }
        moved
    }

    /// Rebase the host's commits; `false`, changing nothing, on a conflict.
    /// A commit whose change the remote already has is kept, empty, because
    /// its trailer is what says the operation landed.
    fn rebase(&self, upstream: &str) -> Result<bool, CliError> {
        let keep = ["--empty=keep", "--reapply-cherry-picks"];
        let rebase = [&["rebase", "--quiet"], &keep[..], &[upstream]].concat();
        if self.git.run(&rebase)?.success {
            return Ok(true);
        }
        let _ = self.git.run(&["rebase", "--abort"]);
        Ok(false)
    }

    /// Start from the remote and put the host's work back on top: the commits
    /// the journal does not know as they are, then the journaled operations by
    /// running them again. The branch moves only when all of it is there.
    fn start_over(
        &self,
        upstream: &str,
        by_hand: &[git::Commit],
        journal: &mut Journal,
        pass: &mut Pass,
    ) -> Result<(), CliError> {
        let mut unknown = self.git.commits(&[&format!("{upstream}..HEAD")])?;
        unknown.retain(|commit| !journal.operations.iter().any(|known| known.is_in(commit)));
        let head = self.git.ok(&["rev-parse", "HEAD"])?;
        self.git
            .ok(&["checkout", "--quiet", "--detach", upstream])?;
        let mut lost = Vec::new();
        for commit in &unknown {
            if !self.git.pick(commit)? {
                lost.push(format!(
                    "commit \"{}\", made outside kore, conflicts with the remote",
                    commit.subject
                ));
            }
        }
        lost.extend(by_hand.iter().map(|merge| {
            format!(
                "merge \"{}\" has changes made by hand, which cannot be put on top of the remote",
                merge.subject
            )
        }));
        for what in lost {
            self.keep(what, &head, pass)?;
        }
        let refused = self.replay_missing(journal, pass, Some(&head))?;
        self.git.ok(&["checkout", "--quiet", "-B", &self.branch])?;
        self.state.end()?;
        forget(journal, &refused)
    }

    /// Report `what` was left out of the result, and keep `commit`, which has
    /// it, on a branch of the clone.
    fn keep(&self, what: String, commit: &str, pass: &mut Pass) -> Result<(), CliError> {
        let name = self.git.ok(&["rev-parse", "--short", commit])?;
        let branch = format!("kore-kept/{name}");
        self.git.ok(&["branch", "--force", &branch, commit])?;
        let dropped = format!("{what}; it is kept on the branch {branch}");
        pass.report.dropped.push(dropped);
        Ok(())
    }

    /// Give everything the clone holds its commit: changes left uncommitted
    /// (a crash, a failed commit, a note edited here by hand), then the
    /// journaled operations whose commit is missing.
    fn settle(&self, journal: &mut Journal, pass: &mut Pass) -> Result<(), CliError> {
        let interrupted = self.state.interrupted()?;
        if self.git.dirty()? {
            // Operations run in order, so the changes are the first missing one's.
            let missing = missing(&self.git, &self.remote, journal)?;
            match (missing.first(), &interrupted) {
                (Some(&index), _) => self.commit_operation(journal, index)?,
                // How far it got is not known, so it is not run again.
                (None, Some(command)) => {
                    let subject = format!("kore: left by an interrupted {command}");
                    self.commit(&subject, None, None)?;
                }
                (None, None) => self.commit("kore: files changed outside kore", None, None)?,
            }
        }
        if interrupted.is_some() {
            self.state.end_write()?;
        }
        let refused = self.replay_missing(journal, pass, None)?;
        forget(journal, &refused)
    }

    /// Run again, one commit each, the journaled operations that have none.
    /// Answers with the ones that no longer apply. What an operation's first
    /// commit has and the result has not is kept with that commit, or with
    /// `head`, the host's last one, when the replay starts over from it.
    fn replay_missing(
        &self,
        journal: &mut Journal,
        pass: &mut Pass,
        head: Option<&str>,
    ) -> Result<Vec<usize>, CliError> {
        let missing = missing(&self.git, &self.remote, journal)?;
        let mut refused = Vec::new();
        if missing.is_empty() {
            return Ok(refused);
        }
        let not_remote = format!("--remotes={}", self.remote);
        let ever_here = ["--reflog", "--branches", "--not", &not_remote];
        let earlier = self.git.commits(&ever_here)?;
        for index in missing {
            let operation = &journal.operations[index];
            let first = earlier.iter().rfind(|commit| operation.is_in(commit));
            let mut left_out = format!("kore {}: ", operation.args.join(" "));
            let new_before = self.git.new_files()?;
            let output = self.run_inner(operation);
            let is_replayed = output.success && self.git.changed_since(&new_before)?;
            if is_replayed {
                self.commit_operation(journal, index)?;
                pass.report.replayed += 1;
            } else {
                // A failed write leaves the tree as it was; make sure of it.
                self.git.restore(&new_before)?;
                refused.push(index);
                left_out += if output.success {
                    "no change"
                } else {
                    output.text.trim()
                };
            }
            let lost = match first {
                Some(first) => {
                    let again = is_replayed.then_some("HEAD");
                    self.git.left_out(&first.sha, again)?
                }
                None => Vec::new(),
            };
            match first {
                Some(first) if !lost.is_empty() => {
                    if is_replayed {
                        let files = lost.join(", ");
                        left_out +=
                            &format!("run again without the change made to {files} meanwhile");
                    }
                    self.keep(left_out, head.unwrap_or(&first.sha), pass)?;
                }
                _ if !is_replayed => pass.report.dropped.push(left_out),
                _ => {}
            }
            let id = journal.operations[index].id.clone();
            pass.answers.insert(id, output);
        }
        Ok(refused)
    }

    /// Commit what a journaled operation changed, under its id.
    fn commit_operation(&self, journal: &mut Journal, index: usize) -> Result<(), CliError> {
        if journal.operations[index].id.is_empty() {
            journal.operations[index].id = new_id();
            journal.save()?;
        }
        let operation = &journal.operations[index];
        self.commit(
            &operation.subject(),
            operation.agent.as_ref(),
            Some(&operation.id),
        )
    }

    /// Commit every change Kore syncs, signed by `agent` or by the host.
    fn commit(
        &self,
        subject: &str,
        agent: Option<&AgentIdentity>,
        operation: Option<&str>,
    ) -> Result<(), CliError> {
        if let Some(command) = self.git.unfinished()? {
            return Err(CliError::runtime(format!(
                "a git {command} is not finished"
            )));
        }
        self.git.stage()?;
        let trailers: Vec<String> = agent
            .map(AgentIdentity::trailer)
            .into_iter()
            .chain(operation.map(|id| format!("{OPERATION_TRAILER}: {id}")))
            .collect();
        let message = format!("{subject}\n\n{}", trailers.join("\n"));
        let author = agent.map(|agent| {
            [
                format!("user.name={}", agent.name),
                format!("user.email={}", agent.email),
            ]
        });
        let mut command = Vec::new();
        for setting in author.iter().flatten() {
            command.extend(["-c", setting.as_str()]);
        }
        command.extend(["commit", "--quiet", "--no-verify", "-m", message.trim_end()]);
        self.git.ok(&command).map(drop)
    }

    /// `kore index` over the clone; a failure is logged, never fatal.
    fn reindex(&self) -> bool {
        let output = self.inner.run(&["index".to_string()], None);
        if !output.success && self.log {
            eprintln!("kore sync: index refresh failed: {}", output.text.trim());
        }
        output.success
    }

    /// Run `operation` as whoever asked for it, so the CLI's rules for agents
    /// hold here and in a replay too. Its changes are left for [`Self::commit`].
    fn run_inner(&self, operation: &Operation) -> RunOutput {
        let args = leaving_the_commit(&operation.args);
        let stdin = operation.stdin.as_deref();
        match &operation.agent {
            Some(agent) => self.inner.run_as(&args, stdin, agent, None),
            None => self.inner.run(&args, stdin),
        }
    }

    /// Run a write and answer with what stands once it met the remote.
    fn write(&self, operation: &Operation) -> (RunOutput, SyncReport) {
        let _tree = self.tree.write().unwrap_or_else(|err| err.into_inner());
        let mut pass = Pass::default();
        let mut hold = match self.state.hold(&self.git) {
            Ok(hold) => hold,
            Err(err) => return (refused(operation, &err), pass.report),
        };
        let journal = &mut hold.journal;
        // Write on the freshest tree, so a later replay is rare.
        self.integrate_or_log(journal, &mut pass);
        let written = self
            .settle(journal, &mut pass)
            .and_then(|()| self.record(operation, journal));
        let (output, changed) = match written {
            Ok(written) => written,
            Err(err) => (refused(operation, &err), false),
        };
        if changed {
            self.integrate_or_log(journal, &mut pass);
        }
        self.finish(&mut pass, changed);
        let output = pass.answers.remove(&operation.id).unwrap_or(output);
        (output, pass.report)
    }

    fn integrate_or_log(&self, journal: &mut Journal, pass: &mut Pass) {
        // A pause or an unreachable remote is about this attempt, not the last.
        pass.report.offline = None;
        pass.report.paused = None;
        if let Err(err) = self.integrate(journal, pass, false) {
            if self.log {
                eprintln!("kore sync: {err}");
            }
        }
    }

    /// Run `operation` on a clean tree, journal it and commit what it
    /// changed. Answers with its output and whether it changed anything.
    fn record(
        &self,
        operation: &Operation,
        journal: &mut Journal,
    ) -> Result<(RunOutput, bool), CliError> {
        self.state.begin_write(&operation.summary())?;
        let recorded = self.run_and_commit(operation, journal)?;
        self.state.end_write()?;
        Ok(recorded)
    }

    fn run_and_commit(
        &self,
        operation: &Operation,
        journal: &mut Journal,
    ) -> Result<(RunOutput, bool), CliError> {
        let new_before = self.git.new_files()?;
        let output = self.run_inner(operation);
        if !self.git.dirty()? {
            return Ok((output, false));
        }
        if !output.success {
            // What it wrote before failing is real (the source that worked, of
            // two), but running it again would not be the same write.
            let subject = format!("kore: left by a failed {}", operation.summary());
            self.commit(&subject, operation.agent.as_ref(), None)?;
            return Ok((output, true));
        }
        journal.operations.push(operation.clone());
        if let Err(err) = journal.save() {
            journal.operations.pop();
            self.git.restore(&new_before)?;
            return Err(err);
        }
        if let Err(err) = self.commit_operation(journal, journal.operations.len() - 1) {
            // Journaled, so the next pass commits it.
            eprintln!(
                "kore sync: could not commit {} yet: {err}",
                operation.summary()
            );
        }
        Ok((output, true))
    }
}

impl<R: Runner> Runner for VaultSync<R> {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        self.run_operation(args, stdin, None)
    }

    /// The synced host's callers name themselves by key, and no app tails
    /// its activity log, so the client name goes no further.
    fn run_as(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: &AgentIdentity,
        _client: Option<&str>,
    ) -> RunOutput {
        self.run_operation(args, stdin, Some(agent.clone()))
    }
}

impl<R: Runner> VaultSync<R> {
    /// Run a write as the vault's owner, with what the sync around it did.
    pub fn run_reporting(&self, args: &[String]) -> (RunOutput, SyncReport) {
        self.write(&Operation {
            id: new_id(),
            args: args.to_vec(),
            stdin: None,
            agent: None,
        })
    }

    fn run_operation(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: Option<AgentIdentity>,
    ) -> RunOutput {
        let operation = Operation {
            id: new_id(),
            args: args.to_vec(),
            stdin: stdin.map(str::to_string),
            agent,
        };
        if is_read(args) {
            let _tree = self.tree.read().unwrap_or_else(|err| err.into_inner());
            return self.run_inner(&operation);
        }
        self.write(&operation).0
    }
}

/// A runner chosen at startup (`kore mcp` with or without `--sync`).
pub type AnyRunner = Box<dyn Runner + Send + Sync>;

impl Runner for AnyRunner {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        self.as_ref().run(args, stdin)
    }

    fn run_as(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: &AgentIdentity,
        client: Option<&str>,
    ) -> RunOutput {
        self.as_ref().run_as(args, stdin, agent, client)
    }
}

impl<R: Runner> Runner for std::sync::Arc<VaultSync<R>> {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        self.as_ref().run(args, stdin)
    }

    fn run_as(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: &AgentIdentity,
        client: Option<&str>,
    ) -> RunOutput {
        self.as_ref().run_as(args, stdin, agent, client)
    }
}

/// The journaled operations whose commit is not in `HEAD`'s history, in order.
fn missing(git: &Git, remote: &str, journal: &Journal) -> Result<Vec<usize>, CliError> {
    let not_in = |commits: &[git::Commit]| -> Vec<usize> {
        let landed = |operation: &Operation| commits.iter().any(|commit| operation.is_in(commit));
        (0..journal.operations.len())
            .filter(|&index| !landed(&journal.operations[index]))
            .collect()
    };
    if journal.operations.is_empty() {
        return Ok(Vec::new());
    }
    let waiting = git.commits(&["HEAD", "--not", &format!("--remotes={remote}")])?;
    let missing = not_in(&waiting);
    if missing.is_empty() {
        return Ok(missing);
    }
    // Pushed already, with the process gone before it cleared the journal. Only
    // an id is looked up that far back: a subject repeats.
    let grep = format!("--grep=^{OPERATION_TRAILER}: ");
    let mut commits = git.commits(&["HEAD", &grep])?;
    commits.retain(|commit| !commit.operations.is_empty());
    commits.extend(waiting);
    Ok(not_in(&commits))
}

/// Take the operations a replay refused out of the journal.
fn forget(journal: &mut Journal, refused: &[usize]) -> Result<(), CliError> {
    if refused.is_empty() {
        return Ok(());
    }
    for index in refused.iter().rev() {
        journal.operations.remove(*index);
    }
    journal.save()
}

/// The answer to a write the host could not keep.
fn refused(operation: &Operation, err: &CliError) -> RunOutput {
    RunOutput {
        success: false,
        text: format!(
            "nothing was written: the host could not record {}: {err}",
            operation.summary()
        ),
    }
}

/// A push the remote refused because it moved (not a network failure).
fn rejected(push: &GitOutput) -> bool {
    let text = format!("{}\n{}", push.stdout, push.stderr);
    text.contains("[rejected]")
        || text.contains("non-fast-forward")
        || text.contains("fetch first")
        || text.contains("[remote rejected]")
}

/// Keep `.kore/` out of the vault's history without touching its files,
/// except `proposals/`, which syncs (Plan 33, A2).
fn exclude_index(git: &Git) -> Result<(), CliError> {
    let ignored = git.run(&["check-ignore", "-q", ".kore/index.sqlite"])?;
    if ignored.success {
        return Ok(());
    }
    let exclude = git.dir.join("info").join("exclude");
    fs::create_dir_all(exclude.parent().expect("info dir"))?;
    let mut file = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&exclude)?;
    writeln!(
        file,
        "\n# kore: the search index is rebuilt on each machine\n{}",
        kore_index_schema::IGNORE_RULES.join("\n")
    )?;
    Ok(())
}

fn log_report(report: &SyncReport) {
    if let Some(paused) = &report.paused {
        eprintln!("kore sync: {}", paused.message());
    }
    if let Some(offline) = &report.offline {
        eprintln!("kore sync: remote unreachable, writes stay journaled ({offline})");
    }
    if report.pulled + report.pushed + report.replayed > 0 || !report.dropped.is_empty() {
        eprintln!(
            "kore sync: pulled {}, pushed {}, replayed {}{}",
            report.pulled,
            report.pushed,
            report.replayed,
            if report.reindexed {
                ", index refreshed"
            } else {
                ""
            }
        );
        if let Some(line) = report.unpublished_line() {
            eprintln!("kore sync: {line}");
        }
    }
    for dropped in &report.dropped {
        eprintln!("kore sync: not on the remote: {dropped}");
    }
}

#[cfg(test)]
mod tests;
