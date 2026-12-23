//! One git commit per batch of tool calls, for the stdio server on a vault
//! that is a git repository.
//!
//! Before, every kit write (`remember`, `open_loop`…) committed on its own
//! (eleven commits for one dream) while the CLI's own writes
//! (`set_properties`, `create_note`…) committed nothing, leaving them to the
//! Mac's sync. Now every write tool call adds the files it changed to one
//! pending batch, and the batch becomes one commit, signed by the agent,
//! when the agent calls `commit`, when it ends the session with
//! `log_episode`, after [`IDLE`] without a write, or when the session ends.
//! No write is left without a commit.
//!
//! Which files a call changed is read from git itself: the dirty files
//! before and after the call, compared by size and modification time. That
//! covers the CLI's writes and the kit script's alike, without either having
//! to report its paths. Kore's own runtime directory is never committed.

use std::collections::{BTreeMap, BTreeSet};
use std::io::{self, BufRead, Write};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime};

use serde_json::{json, Map, Value};

use super::tools::{string_arg, Effect, Invocation, Tool};
use super::{serve, text_content, tool_text, Runner, Server};
use crate::agent_identity::AgentIdentity;

/// The tool that closes a batch, answered by the server itself.
pub(super) const COMMIT_TOOL: &str = "commit";

/// Listed only by a server with a [`Batch`].
pub(super) fn commit_tool() -> Tool {
    Tool {
        name: COMMIT_TOOL,
        description: "Commit this session's writes as one git commit, signed with your name, when a batch of writes is done. Writes wait for it: log_episode commits them too, and anything left is committed after five quiet minutes or when the session ends, so no write is lost; call commit to close a batch sooner, with a message saying what the batch was.",
        effect: Effect::Add,
        properties: json!({
            "message": { "type": "string", "description": "What the batch did, one line (e.g. \"dream of 2026-12-06\")" }
        }),
        required: vec![],
        build: |_, _| Err("commit is answered by the server".to_string()),
    }
}

/// A batch nobody committed is committed after this long without a write:
/// longer than an agent thinks between two writes, short enough that a
/// client killed mid-session loses nothing for long.
pub(super) const IDLE: Duration = Duration::from_secs(5 * 60);

/// A dirty file's size and modification time: a change to either between
/// two snapshots means the call in between wrote it.
type Stamp = Option<(u64, SystemTime)>;

/// Dirty files by graph-relative path.
pub(super) type Snapshot = BTreeMap<String, Stamp>;

#[derive(Default)]
struct Pending {
    files: BTreeSet<String>,
    /// Write calls by tool, for the commit message.
    calls: BTreeMap<String, usize>,
    agent: Option<AgentIdentity>,
    last_write: Option<Instant>,
}

/// What a commit recorded, for the tool's answer.
#[derive(Debug, PartialEq, Eq)]
pub(super) struct Committed {
    pub(super) sha: String,
    pub(super) files: usize,
    pub(super) message: String,
}

pub(super) struct Batch {
    root: PathBuf,
    pending: Mutex<Pending>,
}

impl Batch {
    /// A batch for `root`, or `None` when it is not the top of a git
    /// repository (the kit commits only there too).
    pub(super) fn for_repository(root: &Path) -> Option<Self> {
        root.join(".git").exists().then(|| Self {
            root: root.to_path_buf(),
            pending: Mutex::new(Pending::default()),
        })
    }

    /// The dirty files now. `None` when git cannot say, and then the call
    /// is not batched (the Mac's sync still sees its files).
    pub(super) fn snapshot(&self) -> Option<Snapshot> {
        let output = self.git(&["status", "--porcelain=v1", "-z", "--untracked-files=all"])?;
        let mut snapshot = Snapshot::new();
        let mut entries = output.split('\0');
        while let Some(entry) = entries.next() {
            if entry.len() < 4 {
                continue;
            }
            let (status, path) = entry.split_at(3);
            // A rename or copy is followed by its old path.
            if status.starts_with(['R', 'C']) {
                entries.next();
            }
            if committable(path) {
                snapshot.insert(path.to_string(), self.stamp(path));
            }
        }
        Some(snapshot)
    }

    /// Add what changed since `before` to the batch, for `tool` run by
    /// `agent`. Returns how many files are pending.
    pub(super) fn record(&self, before: &Snapshot, tool: &str, agent: &AgentIdentity) -> usize {
        let Some(after) = self.snapshot() else {
            return self.pending_files();
        };
        let changed: Vec<String> = after
            .into_iter()
            .filter(|(path, stamp)| before.get(path) != Some(stamp))
            .map(|(path, _)| path)
            .collect();
        let mut pending = self.lock();
        if changed.is_empty() {
            return pending.files.len();
        }
        pending.files.extend(changed);
        *pending.calls.entry(tool.to_string()).or_default() += 1;
        pending.agent = Some(agent.clone());
        pending.last_write = Some(Instant::now());
        pending.files.len()
    }

    /// Run one write tool call inside the batch: the kit is told not to
    /// commit on its own, the files the call changed join the batch, and
    /// the answer says what waits (or, for `log_episode`, what it committed).
    pub(super) fn run_write(
        &self,
        tool: &str,
        agent: &AgentIdentity,
        mut invocation: Invocation,
        run: impl FnOnce(&Invocation) -> Value,
    ) -> Value {
        let Some(before) = self.snapshot() else {
            return run(&invocation);
        };
        if invocation.args.first().map(String::as_str) == Some("brain") {
            invocation.args.push("--no-commit".to_string());
        }
        let mut result = run(&invocation);
        let pending = self.record(&before, tool, agent);
        let succeeded = result["isError"] == false;
        let note = if tool == "log_episode" && succeeded {
            Some(commit_note(self.commit(None)))
        } else {
            (pending > 0).then(|| {
                format!("{pending} file(s) wait for one commit: call commit when this batch of writes is done (log_episode commits too).")
            })
        };
        if let (Some(note), Some(content)) = (note, result["content"].as_array_mut()) {
            content.push(text_content(note));
        }
        result
    }

    /// The `commit` tool's answer.
    pub(super) fn commit_tool_call(&self, args: &Map<String, Value>) -> Value {
        let message = string_arg(args, "message").ok().flatten();
        let committed = self.commit(message.as_deref());
        let failed = committed.is_err();
        tool_text(commit_note(committed), failed)
    }

    pub(super) fn pending_files(&self) -> usize {
        self.lock().files.len()
    }

    /// Commit the batch as one commit. `Ok(None)` when there was nothing to
    /// commit (no writes, or someone else already committed them).
    pub(super) fn commit(&self, message: Option<&str>) -> Result<Option<Committed>, String> {
        let mut pending = self.lock();
        if pending.files.is_empty() {
            return Ok(None);
        }
        let taken = std::mem::take(&mut *pending);
        let result = self.commit_files(&taken, message);
        if result.is_err() {
            // Keep them for the next try; nothing was lost on disk anyway.
            *pending = taken;
        }
        result
    }

    /// Commit when the last write is older than `idle`.
    pub(super) fn commit_if_idle(&self, idle: Duration) -> Result<Option<Committed>, String> {
        let due = self
            .lock()
            .last_write
            .is_some_and(|last| last.elapsed() >= idle);
        if due {
            self.commit(None)
        } else {
            Ok(None)
        }
    }

    fn commit_files(
        &self,
        pending: &Pending,
        message: Option<&str>,
    ) -> Result<Option<Committed>, String> {
        let agent = pending
            .agent
            .clone()
            .unwrap_or_else(|| AgentIdentity::for_caller(None));
        // A file created then removed again in the batch is gone from disk
        // and unknown to git: `git add` would refuse the whole list for it.
        let tracked = self
            .git(&["ls-files", "-z"])
            .unwrap_or_default()
            .split('\0')
            .map(str::to_string)
            .collect::<BTreeSet<_>>();
        let files: Vec<&String> = pending
            .files
            .iter()
            .filter(|path| self.root.join(path).exists() || tracked.contains(*path))
            .collect();
        if files.is_empty() {
            return Ok(None);
        }
        let mut add = vec!["add", "-A", "--"];
        add.extend(files.iter().map(|path| path.as_str()));
        self.git(&add).ok_or("git could not stage the batch")?;
        let mut staged = vec!["diff", "--cached", "--name-only", "-z", "--"];
        staged.extend(files.iter().map(|path| path.as_str()));
        let staged = self.git(&staged).ok_or("git could not read the batch")?;
        if staged.trim_matches('\0').is_empty() {
            return Ok(None);
        }
        let message = commit_message(&agent.name, message, &pending.calls);
        let name = format!("user.name={}", agent.name);
        let email = format!("user.email={}", agent.email);
        let trailer = agent.trailer();
        let mut commit = vec![
            "-c", &name, "-c", &email, "commit", "-q", "-m", &message, "-m", &trailer, "--",
        ];
        commit.extend(files.iter().map(|path| path.as_str()));
        self.git(&commit).ok_or("git could not commit the batch")?;
        let sha = self
            .git(&["rev-parse", "--short", "HEAD"])
            .unwrap_or_default()
            .trim()
            .to_string();
        Ok(Some(Committed {
            sha,
            files: files.len(),
            message,
        }))
    }

    fn stamp(&self, path: &str) -> Stamp {
        let metadata = std::fs::metadata(self.root.join(path)).ok()?;
        Some((metadata.len(), metadata.modified().ok()?))
    }

    /// stdout of one git command in the vault, `None` when it failed. Paths
    /// are literal (a note may be named `*.md`) and status takes no lock, so
    /// the app's own git work never trips on this one.
    fn git(&self, args: &[&str]) -> Option<String> {
        let output = Command::new("git")
            .arg("--no-optional-locks")
            .arg("--literal-pathspecs")
            .arg("-C")
            .arg(&self.root)
            .args(args)
            .env_remove("GIT_DIR")
            .env_remove("GIT_WORK_TREE")
            .output()
            .ok()?;
        output
            .status
            .success()
            .then(|| String::from_utf8_lossy(&output.stdout).into_owned())
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, Pending> {
        self.pending
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

/// [`serve`] for the stdio client, plus the batch's two safety nets: a
/// quiet batch is committed after [`IDLE`], and whatever is left is
/// committed when the client hangs up.
pub fn serve_session<R: Runner + Sync>(
    server: &Server<R>,
    input: impl BufRead,
    output: impl Write,
) -> io::Result<()> {
    let Some(batch) = &server.batch else {
        return serve(server, input, output);
    };
    let (hang_up, quiet) = std::sync::mpsc::channel::<()>();
    let served = std::thread::scope(|scope| {
        scope.spawn(move || {
            while let Err(std::sync::mpsc::RecvTimeoutError::Timeout) =
                quiet.recv_timeout(Duration::from_secs(15))
            {
                report(batch.commit_if_idle(IDLE));
            }
        });
        let served = serve(server, input, output);
        drop(hang_up);
        served
    });
    report(batch.commit(None));
    served
}

/// A commit the session made on its own has no tool call to answer, so a
/// failure goes to stderr; the writes stay on disk for the next try.
fn report(committed: Result<Option<Committed>, String>) {
    if let Err(err) = committed {
        eprintln!("kore: {err}; the writes stay on disk for the next commit");
    }
}

/// What a batch commit did, in words for the agent.
fn commit_note(committed: Result<Option<Committed>, String>) -> String {
    match committed {
        Ok(Some(commit)) => format!(
            "Committed {} file(s) as {}: {}",
            commit.files, commit.sha, commit.message
        ),
        Ok(None) => "Nothing to commit: no writes are pending.".to_string(),
        Err(err) => format!("{err}; the writes stay on disk and wait for the next commit"),
    }
}

/// Kore's runtime directory stays local, except its synced part.
fn committable(path: &str) -> bool {
    let runtime = format!("{}/", kore_index_schema::KORE_DIR);
    let synced = format!("{runtime}{}/", kore_index_schema::SYNCED_SUBDIR);
    !path.starts_with(&runtime) || path.starts_with(&synced)
}

/// `grok: dream of 2026-12-06 (remember ×15, set_properties ×9)`: the
/// agent's own words when it gave some, else what the batch did.
fn commit_message(agent: &str, message: Option<&str>, calls: &BTreeMap<String, usize>) -> String {
    let counts = calls
        .iter()
        .map(|(tool, count)| format!("{tool} ×{count}"))
        .collect::<Vec<_>>()
        .join(", ");
    let message = message
        .map(|text| text.split_whitespace().collect::<Vec<_>>().join(" "))
        .filter(|text| !text.is_empty());
    match message {
        Some(text) => format!("{agent}: {text} ({counts})"),
        None => format!("{agent}: {counts}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    fn git(dir: &Path, args: &[&str]) -> String {
        let output = Command::new("git")
            .arg("-C")
            .arg(dir)
            .args([
                "-c",
                "user.name=Mario",
                "-c",
                "user.email=mario@example.com",
                "-c",
                "commit.gpgsign=false",
            ])
            .args(args)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "git {args:?}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        String::from_utf8_lossy(&output.stdout).into_owned()
    }

    fn vault() -> tempfile::TempDir {
        let dir = tempfile::tempdir().unwrap();
        git(dir.path(), &["init", "--quiet"]);
        fs::write(dir.path().join("Ada.md"), "# Ada\n").unwrap();
        fs::write(dir.path().join("Mine.md"), "# Mine\n").unwrap();
        git(dir.path(), &["add", "-A"]);
        git(dir.path(), &["commit", "--quiet", "-m", "start"]);
        dir
    }

    #[test]
    fn three_writes_become_one_commit_signed_by_the_agent() {
        let dir = vault();
        // The user's own unsaved edit is dirty before the agent starts.
        fs::write(dir.path().join("Mine.md"), "# Mine\n\nmy draft\n").unwrap();
        let batch = Batch::for_repository(dir.path()).unwrap();
        let grok = AgentIdentity::for_caller(Some("Grok"));

        let before = batch.snapshot().unwrap();
        fs::write(dir.path().join("Ada.md"), "# Ada\n\n- fact one\n").unwrap();
        assert_eq!(batch.record(&before, "remember", &grok), 1);
        let before = batch.snapshot().unwrap();
        fs::create_dir_all(dir.path().join("System/runs")).unwrap();
        fs::write(dir.path().join("System/runs/2026-12.md"), "- run\n").unwrap();
        fs::create_dir_all(dir.path().join(".kore")).unwrap();
        fs::write(dir.path().join(".kore/agent-writes.jsonl"), "{}\n").unwrap();
        assert_eq!(batch.record(&before, "remember", &grok), 2);
        let before = batch.snapshot().unwrap();
        fs::write(
            dir.path().join("Ada.md"),
            "---\nrole: cto\n---\n# Ada\n\n- fact one\n",
        )
        .unwrap();
        assert_eq!(batch.record(&before, "set_properties", &grok), 2);

        let committed = batch.commit(Some("dream of\n2026-12-06")).unwrap().unwrap();
        assert_eq!(committed.files, 2);
        assert_eq!(
            committed.message,
            "Grok: dream of 2026-12-06 (remember ×2, set_properties ×1)"
        );
        let log = git(dir.path(), &["log", "--format=%an|%s", "--name-only", "-1"]);
        assert!(log.starts_with("Grok|Grok: dream of"), "{log}");
        assert!(
            log.contains("Ada.md") && log.contains("System/runs/2026-12.md"),
            "{log}"
        );
        assert!(!log.contains("Mine.md") && !log.contains(".kore"), "{log}");
        assert_eq!(
            git(dir.path(), &["rev-list", "--count", "HEAD"]).trim(),
            "2"
        );
        // Nothing left: a second commit is a no-op.
        assert_eq!(batch.commit(None).unwrap(), None);
    }

    #[test]
    fn a_batch_someone_else_committed_is_not_committed_twice() {
        let dir = vault();
        let batch = Batch::for_repository(dir.path()).unwrap();
        let before = batch.snapshot().unwrap();
        fs::write(dir.path().join("Ada.md"), "# Ada\n\nnew\n").unwrap();
        batch.record(
            &before,
            "edit_note",
            &AgentIdentity::for_caller(Some("Claude")),
        );
        git(dir.path(), &["commit", "--quiet", "-am", "vault sync"]);
        assert_eq!(batch.commit(None).unwrap(), None);
    }

    #[test]
    fn the_idle_commit_waits_for_a_quiet_spell() {
        let dir = vault();
        let batch = Batch::for_repository(dir.path()).unwrap();
        let before = batch.snapshot().unwrap();
        fs::write(dir.path().join("Ada.md"), "# Ada\n\nnew\n").unwrap();
        batch.record(&before, "append_to_note", &AgentIdentity::for_caller(None));
        assert_eq!(
            batch.commit_if_idle(Duration::from_secs(3600)).unwrap(),
            None
        );
        assert!(batch.commit_if_idle(Duration::ZERO).unwrap().is_some());
    }

    #[test]
    fn a_folder_that_is_not_a_repository_has_no_batch() {
        let dir = tempfile::tempdir().unwrap();
        assert!(Batch::for_repository(dir.path()).is_none());
    }
}
