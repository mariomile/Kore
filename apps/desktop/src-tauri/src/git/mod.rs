//! Git backup/sync primitives (Plan 12).
//!
//! Rust owns the *capabilities* — init/adopt, commit, fetch, merge, push —
//! while the sync **policy** (debounce cadence, retry loop, product states,
//! GitHub specifics) lives in `@kore/core` `sync/`. Nothing here is
//! GitHub-specific: remotes are URLs, credentials arrive per call through a
//! callback (never embedded in the URL, so never on disk).
//!
//! All operations run on blocking threads (network fetches/pushes take
//! seconds) and are **generation-gated** like file writes: every command takes
//! the `generation` the frontend received when its graph was opened and
//! resolves the root through `crate::fs::root_for_generation`, which fails
//! when the active graph's generation has since moved (the user switched
//! graphs after the command was issued). A stale command errors loudly instead
//! of acting on the new graph, so commands never interleave across graphs.
//! The one exception is `git_clone`, which runs before any graph is open.

mod activity;
mod agent_writes;
mod blame;
mod commit;
mod commit_message;
mod deletions;
mod edit_times;
mod history;
mod locks;
mod merge;
mod remote;
mod repo;
#[cfg(test)]
mod tests;
mod undo;

use std::path::Path;

use serde::Serialize;
use tauri::State;

use crate::blocking::run_blocking;

use crate::error::AppResult;
use crate::fs::GraphState;

pub(crate) use self::locks::mark_process_start;

pub(crate) use self::commit::CommitOutcome;
use self::merge::MergeOutcome;
use self::remote::{PushOutcome, RemoteDelta};

/// GitHub rejects files over 100 MB, failing the whole push; stop just under.
const MAX_FILE_BYTES: u64 = 95 * 1024 * 1024;

/// How long a sync may wait to open a connection to the remote.
const CONNECT_TIMEOUT_MS: i32 = 30_000;
/// How long a sync may wait on a silent connection before giving up. GitHub
/// streams progress the whole time it packs, so two quiet minutes means the
/// socket is dead, not slow.
const IO_TIMEOUT_MS: i32 = 120_000;

/// Give every fetch, push, and clone a network timeout. libgit2 ships with
/// none, so a socket that dies mid-transfer (the phone locking or switching
/// networks during a fetch) blocks the git call forever: the sync engine's one
/// in-flight cycle never ends and the vault shows `Syncing` until the app is
/// killed. With a timeout the call fails with a network error, the cycle
/// reports `Offline`, and the next resume retries.
///
/// Must run once at startup, before any thread can call into libgit2.
pub(crate) fn configure_network_timeouts() {
    // SAFETY: this runs at the top of `run()`, before Tauri starts its
    // runtime or any git command.
    unsafe { set_network_timeouts(CONNECT_TIMEOUT_MS, IO_TIMEOUT_MS) }
}

/// # Safety
/// libgit2's options are unsynchronized process globals: call this only while
/// no other thread can be inside libgit2.
unsafe fn set_network_timeouts(connect_ms: i32, io_ms: i32) {
    // Neither setter can fail (git2 documents the Result as always Ok).
    unsafe {
        let _ = git2::opts::set_server_connect_timeout_in_milliseconds(connect_ms);
        let _ = git2::opts::set_server_timeout_in_milliseconds(io_ms);
    }
}

/// Commit every change in a folder that isn't the open graph: a vault copy
/// that carried its source's repository (Plan 31). The caller decides which
/// folder may be committed; this only stages and commits, like
/// [`git_commit_all`], with the same large-file guardrail.
pub(crate) fn commit_folder(root: &Path, message: &str) -> AppResult<CommitOutcome> {
    commit::commit_all(root, message, MAX_FILE_BYTES)
}

/// Snapshot of the graph's backup repository for the UI and the sync engine.
/// Deliberately cheap — refs and config only, no working-tree scan.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GitStatus {
    /// Whether the graph has a repository at all (backup set up).
    pub initialized: bool,
    pub branch: Option<String>,
    pub remote_url: Option<String>,
    /// Commits ahead/behind the last-fetched remote branch (no network).
    pub ahead: usize,
    pub behind: usize,
    /// The repository state is not `Clean` — a merge/rebase the user started
    /// outside Kore (e.g. via the git CLI) is in progress. Sync refuses to
    /// run until it is finished or aborted.
    pub in_progress: bool,
}

fn status(root: &Path) -> AppResult<GitStatus> {
    if !root.join(".git").exists() {
        return Ok(GitStatus {
            initialized: false,
            branch: None,
            remote_url: None,
            ahead: 0,
            behind: 0,
            in_progress: false,
        });
    }
    let repo = repo::open_existing(root)?;
    let branch = repo::current_branch(&repo).ok();
    let remote_url = repo
        .find_remote("origin")
        .ok()
        .and_then(|remote| remote.url().ok().map(str::to_string));
    let delta = remote::local_delta(&repo).unwrap_or(RemoteDelta {
        ahead: 0,
        behind: 0,
    });
    Ok(GitStatus {
        initialized: true,
        branch,
        remote_url,
        ahead: delta.ahead,
        behind: delta.behind,
        in_progress: repo.state() != git2::RepositoryState::Clean,
    })
}

/// Stop backing this graph up: drop the `origin` remote. The repository and
/// its history stay intact (reconnecting re-adds a remote); the machine-level
/// GitHub credential is untouched — other graphs keep syncing.
fn disconnect(root: &Path) -> AppResult<GitStatus> {
    let repo = repo::open_existing(root)?;
    if repo.find_remote("origin").is_ok() {
        repo.remote_delete("origin")?;
    }
    drop(repo);
    status(root)
}

fn setup(root: &Path, remote_url: Option<String>, branch: Option<String>) -> AppResult<GitStatus> {
    let repo = repo::open_or_init(root)?;
    repo::ensure_gitignore_defaults(root)?;
    if let Some(url) = remote_url {
        if repo.find_remote("origin").is_ok() {
            repo.remote_set_url("origin", &url)?;
        } else {
            repo.remote("origin", &url)?;
        }
    }
    if let Some(branch) = branch {
        repo::align_branch(&repo, &branch)?;
    }
    drop(repo);
    status(root)
}

/// Snapshot the backup repository (cheap, no network).
#[tauri::command]
pub async fn git_status(generation: u64, state: State<'_, GraphState>) -> AppResult<GitStatus> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || status(&root)).await
}

/// Initialize (or adopt) the graph's repository, optionally point `origin` at
/// `remote_url`, and align the local branch with `branch` (the remote's
/// default — fetch/merge/push must target the branch the backup repo actually
/// uses, e.g. an existing repo on `master` while fresh graphs init `main`).
/// Idempotent.
#[tauri::command]
pub async fn git_setup(
    remote_url: Option<String>,
    branch: Option<String>,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<GitStatus> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || setup(&root, remote_url, branch)).await
}

/// Stop backing this graph up (drop `origin`; repo, history, and the
/// machine-level credential all stay).
#[tauri::command]
pub async fn git_disconnect(generation: u64, state: State<'_, GraphState>) -> AppResult<GitStatus> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || disconnect(&root)).await
}

/// Clone a backup repository into `path` (restore on a fresh machine). Runs
/// before any graph is open, so it takes an absolute destination rather than
/// a graph-relative path; the caller opens the result as a graph afterwards.
/// `depth` asks for a shallow clone of only the newest commits.
#[tauri::command]
pub async fn git_clone(
    url: String,
    path: String,
    token: Option<String>,
    depth: Option<u32>,
) -> AppResult<()> {
    run_blocking(move || remote::clone(&url, Path::new(&path), token, depth)).await
}

/// Commit every pending change (no-op when clean). See [`commit::commit_all`].
#[tauri::command]
pub async fn git_commit_all(
    message: String,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<CommitOutcome> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    let started = std::time::Instant::now();
    let outcome = run_blocking(move || commit::commit_all(&root, &message, MAX_FILE_BYTES)).await;
    if let Ok(outcome) = &outcome {
        tracing::info!(
            committed = outcome.committed,
            ahead = outcome.ahead,
            elapsed_ms = started.elapsed().as_millis() as u64,
            "git_commit_all"
        );
    }
    outcome
}

/// Commit only `paths`, authored by someone other than the repository's own
/// identity (an agent), with `trailer` appended to the message. See
/// [`commit::commit_paths`].
#[tauri::command]
#[allow(clippy::too_many_arguments)]
pub async fn git_commit_paths(
    paths: Vec<String>,
    author_name: String,
    author_email: String,
    trailer: String,
    message: String,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<CommitOutcome> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    let author = commit::CommitAuthor {
        name: author_name,
        email: author_email,
        trailer,
    };
    run_blocking(move || commit::commit_paths(&root, &paths, &author, &message, MAX_FILE_BYTES))
        .await
}

/// One page of the graph's commit log, newest first: author, time, message
/// trailers and changed files per commit. `after` is a previous page's
/// `next`. See [`activity::activity`].
#[tauri::command]
pub async fn git_activity(
    after: Option<String>,
    limit: Option<usize>,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<activity::ActivityPage> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || activity::activity(&root, after.as_deref(), limit.unwrap_or(50))).await
}

/// Who last changed each line of `content` (the note as the caller shows
/// it), blamed against the note's committed history. Lines no commit holds
/// come back without one. See [`blame::blame`].
#[tauri::command]
pub async fn git_blame(
    path: String,
    content: String,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<blame::Blame> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || blame::blame(&root, &path, &content)).await
}

/// What undoing the commits `oldest..=newest` would leave in each file they
/// changed, three-way merged with what is on disk now. Writes nothing. See
/// [`undo::undo_preview`].
#[tauri::command]
pub async fn git_undo_preview(
    newest: String,
    oldest: String,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<undo::UndoPreview> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || undo::undo_preview(&root, &newest, &oldest)).await
}

/// The notes agents wrote through `kore mcp` since the journal was last
/// cleared.
#[tauri::command]
pub async fn git_agent_writes(
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<agent_writes::AgentWrites> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || agent_writes::read(&root)).await
}

/// Journal the writes agents made through Kore Cloud that the sync engine
/// just pulled, so the next backup commits them under each agent.
#[tauri::command]
pub async fn git_agent_writes_record(
    writes: Vec<agent_writes::CloudAgentWrite>,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<()> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    let at = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|elapsed| u64::try_from(elapsed.as_millis()).unwrap_or(u64::MAX))
        .unwrap_or_default();
    run_blocking(move || agent_writes::record(&root, &writes, at)).await
}

/// Drop the first `lines` journal lines (the ones a `git_agent_writes` read
/// returned), keeping anything appended since.
#[tauri::command]
pub async fn git_agent_writes_clear(
    lines: usize,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<()> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || agent_writes::clear(&root, lines)).await
}

/// Fetch `origin` and report ahead/behind for the current branch.
#[tauri::command]
pub async fn git_fetch(
    token: Option<String>,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<RemoteDelta> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    let started = std::time::Instant::now();
    let outcome = run_blocking(move || remote::fetch(&root, token)).await;
    log_step("fetch", started, outcome.is_ok());
    outcome
}

/// Merge the fetched remote branch; conflicts are committed into the notes as
/// labeled markers (see [`merge`]). The repo is never left mid-merge.
#[tauri::command]
pub async fn git_merge_remote(
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<MergeOutcome> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    let started = std::time::Instant::now();
    let outcome = run_blocking(move || merge::merge_remote(&root)).await;
    log_step("merge", started, outcome.is_ok());
    // Invalidate on both arms: a failed merge can still have moved the tree
    // partway through checkout, and a stale catalog would pin the old view.
    let root = crate::fs::root_for_generation(&state, generation)?;
    crate::fs::invalidate_file_catalog(&state, &root);
    outcome
}

/// How many files merging the fetched remote branch, or pushing the local
/// one, would delete. Writes nothing; see [`deletions`].
#[tauri::command]
pub async fn git_sync_deletions(
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<deletions::SyncDeletions> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || deletions::sync_deletions(&root)).await
}

/// A note's version timeline: the commits (newest first) where its content
/// changed. Cheap tree walks over the local repository — no network.
#[tauri::command]
pub async fn git_note_history(
    path: String,
    limit: Option<usize>,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<Vec<history::NoteVersion>> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || history::note_history(&root, &path, limit.unwrap_or(200))).await
}

/// The note's content at one commit of its timeline.
#[tauri::command]
pub async fn git_note_version(
    commit: String,
    path: String,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<String> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || history::note_version_content(&root, &commit, &path)).await
}

/// Snapshot before an agent run: commit pending changes, return `HEAD`'s id
/// (`null` on an unborn repository). The baseline `git_changed_since` takes.
#[tauri::command]
pub async fn git_agent_snapshot(
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<Option<String>> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || history::agent_snapshot(&root, MAX_FILE_BYTES)).await
}

/// Graph-relative paths that differ from a snapshot commit's tree — what an
/// agent run touched.
#[tauri::command]
pub async fn git_changed_since(
    commit: String,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<Vec<String>> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    run_blocking(move || history::changed_since(&root, &commit)).await
}

/// Push the current branch to `origin`; rejections come back as data so the
/// sync engine can branch on them.
#[tauri::command]
pub async fn git_push(
    token: Option<String>,
    generation: u64,
    state: State<'_, GraphState>,
) -> AppResult<PushOutcome> {
    let root = crate::fs::root_for_generation(&state, generation)?;
    let started = std::time::Instant::now();
    let outcome = run_blocking(move || remote::push(&root, token)).await;
    log_step("push", started, outcome.is_ok());
    outcome
}

/// One line per sync step in the diagnostic log, so a phone stuck on
/// `Syncing` shows which step took the time.
fn log_step(step: &'static str, started: std::time::Instant, ok: bool) {
    tracing::info!(
        step,
        ok,
        elapsed_ms = started.elapsed().as_millis() as u64,
        "git sync step"
    );
}
