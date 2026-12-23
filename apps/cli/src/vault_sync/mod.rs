//! `kore mcp --sync` and `kore sync` — keep a git clone of the vault in step
//! with its remote, so `kore mcp --http` can run on an always-on host while
//! the Mac keeps editing the same vault (Plan 32, slice 2).
//!
//! Two writers share one git remote: the Mac (the app's git sync, or any job
//! that commits and pushes) and the host, whose only writer is this module.
//! The host never merges text. Every write an agent makes is a *structural*
//! CLI operation (append a bullet, claim a new file, splice one frontmatter
//! key, one tag line, one task marker), so the host records the operation
//! itself in a journal next to its commit. When the remote has moved:
//!
//! 1. no unpushed host commits: fast-forward;
//! 2. unpushed commits that rebase cleanly: rebase;
//! 3. a rebase that conflicts: abort, reset to the remote, and **replay** the
//!    journal's operations through the CLI on top of the Mac's version.
//!
//! Replay re-runs the same subcommand with the same arguments, so privacy,
//! path and write rules stay the CLI's, and the result is what the agent
//! would have got had it written a moment later. The host therefore never
//! commits conflict markers and never wedges; an operation that no longer
//! applies (its note was deleted on the Mac) is dropped and logged. Conflicts
//! can still happen on the *Mac*, where the app's git sync already commits
//! them as markers (Plan 12).
//!
//! After every pull that changed files, and after every write, the index is
//! refreshed with `kore index` so search sees the new state.
//!
//! The clone must be dedicated to the host: a dirty working tree at start is
//! refused, and `.kore/` (bar `proposals/`) is added to `.git/info/exclude` (never to the
//! vault's own `.gitignore`) so the index is never committed.

use crate::agent_identity::AgentIdentity;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Mutex, RwLock};

use serde::{Deserialize, Serialize};

use crate::error::CliError;
use crate::mcp::task_tools::only_reads;
use crate::mcp::{RunOutput, Runner};

mod deletions;
use deletions::Direction;
pub use deletions::Paused;

/// Subcommands that only read. Anything else (including subcommands added
/// later) is treated as a write: serialized, committed when it changed the
/// tree, and journaled.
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
];

/// Who signs the host's commits.
const AUTHOR_NAME: &str = "Kore host";
const AUTHOR_EMAIL: &str = "kore-host@localhost";

/// Attempts at fetch → integrate → push before giving up until the next sync.
const PUSH_ATTEMPTS: usize = 3;

/// One agent write, as the CLI ran it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Operation {
    pub args: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub stdin: Option<String>,
    /// The agent that asked for the write; `None` is the owner.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub agent: Option<AgentIdentity>,
}

impl Operation {
    fn is_read(&self) -> bool {
        is_read(&self.args)
    }
}

fn is_read(args: &[String]) -> bool {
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
    /// Operations that no longer applied and were dropped, with the reason.
    pub dropped: Vec<String>,
    /// Whether the index was refreshed.
    pub reindexed: bool,
    /// Set when the remote could not be reached; writes stay journaled.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub offline: Option<String>,
    /// Set when the pass stopped before a mass deletion; nothing was deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub paused: Option<Paused>,
}

/// Thin wrapper over the `git` binary, rooted at the clone.
struct Git {
    root: PathBuf,
}

struct GitOutput {
    success: bool,
    stdout: String,
    stderr: String,
}

impl Git {
    fn run(&self, args: &[&str]) -> Result<GitOutput, CliError> {
        let output = Command::new("git")
            .arg("-C")
            .arg(&self.root)
            .args(["-c", &format!("user.name={AUTHOR_NAME}")])
            .args(["-c", &format!("user.email={AUTHOR_EMAIL}")])
            .args(["-c", "commit.gpgsign=false"])
            .args(args)
            .env("GIT_TERMINAL_PROMPT", "0")
            .output()
            .map_err(|err| CliError::runtime(format!("could not run git: {err}")))?;
        Ok(GitOutput {
            success: output.status.success(),
            stdout: String::from_utf8_lossy(&output.stdout).trim().to_string(),
            stderr: String::from_utf8_lossy(&output.stderr).trim().to_string(),
        })
    }

    /// Run and require success.
    fn ok(&self, args: &[&str]) -> Result<String, CliError> {
        let output = self.run(args)?;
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

    fn count(&self, range: &str) -> Result<usize, CliError> {
        let count = self.ok(&["rev-list", "--count", range])?;
        count
            .parse()
            .map_err(|_| CliError::runtime(format!("git rev-list gave {count:?}")))
    }

    fn dirty(&self) -> Result<bool, CliError> {
        Ok(!self.ok(&["status", "--porcelain"])?.is_empty())
    }
}

/// The host's sync state: the journal of unpushed operations.
struct Journal {
    path: PathBuf,
    operations: Vec<Operation>,
}

impl Journal {
    fn load(path: PathBuf) -> Result<Self, CliError> {
        let operations = match fs::read_to_string(&path) {
            Ok(text) => text
                .lines()
                .filter(|line| !line.trim().is_empty())
                .map(serde_json::from_str)
                .collect::<Result<_, _>>()
                .map_err(|err| {
                    CliError::runtime(format!("unreadable sync journal {}: {err}", path.display()))
                })?,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Vec::new(),
            Err(err) => return Err(err.into()),
        };
        Ok(Self { path, operations })
    }

    fn save(&self) -> Result<(), CliError> {
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent)?;
        }
        let temporary = self.path.with_extension("jsonl.tmp");
        let mut file = fs::File::create(&temporary)?;
        for operation in &self.operations {
            let line = serde_json::to_string(operation)
                .map_err(|err| CliError::runtime(err.to_string()))?;
            writeln!(file, "{line}")?;
        }
        file.sync_all()?;
        fs::rename(&temporary, &self.path)?;
        Ok(())
    }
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
    journal: Mutex<Journal>,
    /// Print what each sync did on stderr (the long-running server does).
    pub log: bool,
}

impl<R: Runner> VaultSync<R> {
    /// Prepare `root` (a git clone) for syncing through `inner`, which runs
    /// `kore` subcommands against the same folder.
    pub fn open(root: &Path, inner: R, options: SyncOptions) -> Result<Self, CliError> {
        let git = Git {
            root: root.to_path_buf(),
        };
        let inside = git.run(&["rev-parse", "--is-inside-work-tree"])?;
        if !inside.success || inside.stdout != "true" {
            return Err(CliError::Usage(format!(
                "--sync needs the graph to be a git clone; {} is not one",
                root.display()
            )));
        }
        let branch = match options.branch {
            Some(branch) => branch,
            None => git.ok(&["symbolic-ref", "--short", "HEAD"]).map_err(|_| {
                CliError::Usage("--sync needs a checked-out branch (HEAD is detached)".into())
            })?,
        };
        if !git.run(&["remote", "get-url", &options.remote])?.success {
            return Err(CliError::Usage(format!(
                "the clone has no git remote named {}",
                options.remote
            )));
        }
        let git_dir = PathBuf::from(git.ok(&["rev-parse", "--absolute-git-dir"])?);
        exclude_index(&git, &git_dir)?;
        if git.dirty()? {
            return Err(CliError::Usage(format!(
                "{} has uncommitted changes; the synced clone must only be written by kore \
                 (commit or discard them first)",
                root.display()
            )));
        }
        let journal = Journal::load(git_dir.join("kore-sync").join("journal.jsonl"))?;
        Ok(Self {
            inner,
            git,
            remote: options.remote,
            branch,
            tree: RwLock::new(()),
            journal: Mutex::new(journal),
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
        let mut journal = self.journal.lock().unwrap_or_else(|err| err.into_inner());
        let mut report = SyncReport::default();
        self.sync_locked(&mut journal, &mut report, confirm_deletions)?;
        if report.pulled > 0 || report.replayed > 0 {
            report.reindexed = self.reindex();
        }
        if self.log {
            log_report(&report);
        }
        Ok(report)
    }

    fn sync_locked(
        &self,
        journal: &mut Journal,
        report: &mut SyncReport,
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
        for _ in 0..PUSH_ATTEMPTS {
            let fetch = self
                .git
                .run(&["fetch", "--quiet", &self.remote, &self.branch])?;
            if !fetch.success {
                report.offline = Some(fetch.stderr);
                return Ok(());
            }
            let behind = self.git.count(&format!("HEAD..{upstream}"))?;
            let ahead = self.git.count(&format!("{upstream}..HEAD"))?;
            if behind > 0 {
                if let Some(paused) = guard(&upstream, Direction::Incoming)? {
                    report.paused = Some(paused);
                    return Ok(());
                }
                report.pulled += behind;
                if ahead == 0 {
                    self.git.ok(&["merge", "--ff-only", "--quiet", &upstream])?;
                } else if !self.git.run(&["rebase", "--quiet", &upstream])?.success {
                    let _ = self.git.run(&["rebase", "--abort"]);
                    self.git.ok(&["reset", "--hard", "--quiet", &upstream])?;
                    self.replay(journal, report)?;
                }
            }
            if self.git.count(&format!("{upstream}..HEAD"))? == 0 {
                journal.operations.clear();
                journal.save()?;
                return Ok(());
            }
            if let Some(paused) = guard("HEAD", Direction::Outgoing)? {
                report.paused = Some(paused);
                return Ok(());
            }
            let pushed = self.git.count(&format!("{upstream}..HEAD"))?;
            let refspec = format!("HEAD:refs/heads/{}", self.branch);
            let push = self
                .git
                .run(&["push", "--quiet", "--porcelain", &self.remote, &refspec])?;
            if push.success {
                // Update the remote-tracking ref the push moved.
                let _ = self
                    .git
                    .run(&["fetch", "--quiet", &self.remote, &self.branch]);
                report.pushed += pushed;
                journal.operations.clear();
                journal.save()?;
                return Ok(());
            }
            if !rejected(&push) {
                report.offline = Some(push.stderr);
                return Ok(());
            }
            // Someone pushed in between: fetch and integrate again.
        }
        Err(CliError::runtime(format!(
            "the remote kept moving; {} write(s) stay journaled for the next sync",
            journal.operations.len()
        )))
    }

    /// Re-run every journaled operation on top of the freshly reset tree,
    /// one commit each; drop the ones that no longer apply.
    fn replay(&self, journal: &mut Journal, report: &mut SyncReport) -> Result<(), CliError> {
        let mut kept = Vec::with_capacity(journal.operations.len());
        for operation in journal.operations.drain(..) {
            let output = self.run_inner(&operation);
            if output.success && self.commit(&operation)? {
                report.replayed += 1;
                kept.push(operation);
            } else {
                // A failed write leaves the tree as it was; make sure of it.
                self.git.ok(&["reset", "--hard", "--quiet"])?;
                self.git.ok(&["clean", "-fdq"])?;
                let reason = if output.success {
                    "no change".to_string()
                } else {
                    output.text.trim().to_string()
                };
                report
                    .dropped
                    .push(format!("kore {}: {reason}", operation.args.join(" ")));
            }
        }
        journal.operations = kept;
        journal.save()
    }

    /// Commit whatever the last write changed. `false` when it changed nothing.
    fn commit(&self, operation: &Operation) -> Result<bool, CliError> {
        if !self.git.dirty()? {
            return Ok(false);
        }
        self.git.ok(&["add", "--all"])?;
        let message = format!("kore: {} (via MCP)", summary(operation));
        match &operation.agent {
            Some(agent) => {
                let message = format!("{message}\n\n{}", agent.trailer());
                let user = format!("user.name={}", agent.name);
                let email = format!("user.email={}", agent.email);
                self.git.ok(&[
                    "-c",
                    &user,
                    "-c",
                    &email,
                    "commit",
                    "--quiet",
                    "--no-verify",
                    "-m",
                    &message,
                ])?;
            }
            None => {
                self.git
                    .ok(&["commit", "--quiet", "--no-verify", "-m", &message])?;
            }
        }
        Ok(true)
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
    /// hold here and in a replay too.
    fn run_inner(&self, operation: &Operation) -> RunOutput {
        let stdin = operation.stdin.as_deref();
        match &operation.agent {
            Some(agent) => self.inner.run_as(&operation.args, stdin, agent, None),
            None => self.inner.run(&operation.args, stdin),
        }
    }

    fn write(&self, operation: Operation) -> RunOutput {
        let _tree = self.tree.write().unwrap_or_else(|err| err.into_inner());
        let mut journal = self.journal.lock().unwrap_or_else(|err| err.into_inner());
        // Write on the freshest tree, so a later replay is rare.
        let mut before = SyncReport::default();
        if let Err(err) = self.sync_locked(&mut journal, &mut before, false) {
            if self.log {
                eprintln!("kore sync: {err}");
            }
        }
        let output = self.run_inner(&operation);
        if !output.success {
            return output;
        }
        let recorded = (|| -> Result<bool, CliError> {
            let changed = self.commit(&operation)?;
            if changed {
                journal.operations.push(operation.clone());
                journal.save()?;
            }
            Ok(changed)
        })();
        match recorded {
            Ok(true) => {
                let mut after = SyncReport::default();
                if let Err(err) = self.sync_locked(&mut journal, &mut after, false) {
                    if self.log {
                        eprintln!("kore sync: {err}");
                    }
                }
                after.pulled += before.pulled;
                after.reindexed = self.reindex();
                if self.log {
                    log_report(&after);
                }
            }
            Ok(false) => {}
            Err(err) => {
                // The note is written; only its sync bookkeeping failed.
                eprintln!("kore sync: could not record {}: {err}", summary(&operation));
            }
        }
        output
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
    fn run_operation(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: Option<AgentIdentity>,
    ) -> RunOutput {
        let operation = Operation {
            args: args.to_vec(),
            stdin: stdin.map(str::to_string),
            agent,
        };
        if operation.is_read() {
            let _tree = self.tree.read().unwrap_or_else(|err| err.into_inner());
            return self.run_inner(&operation);
        }
        self.write(operation)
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
fn exclude_index(git: &Git, git_dir: &Path) -> Result<(), CliError> {
    let ignored = git.run(&["check-ignore", "-q", ".kore/index.sqlite"])?;
    if ignored.success {
        return Ok(());
    }
    let exclude = git_dir.join("info").join("exclude");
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

/// The commit subject for one operation: the subcommand and its first
/// argument, never the stdin body.
fn summary(operation: &Operation) -> String {
    let mut words: Vec<&str> = operation.args.iter().map(String::as_str).collect();
    words.retain(|word| *word != "--");
    let mut text = words.join(" ");
    if text.chars().count() > 72 {
        text = text.chars().take(71).collect::<String>() + "…";
    }
    text.replace('\n', " ")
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
    }
    for dropped in &report.dropped {
        eprintln!("kore sync: dropped a write that no longer applies: {dropped}");
    }
}

#[cfg(test)]
mod tests;
