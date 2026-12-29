use super::*;
use std::path::PathBuf;
use std::process::Command;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

/// Plays the CLI: `capture <text> --to <file>` appends a bullet,
/// `new <file>` claims a file, `claim <who>` takes the one task in
/// `tasks.md`, `half <file>` fails after writing it, `brain remember <text>`
/// adds a memory and, like the kit's script, commits it unless told not to,
/// and `index` counts refreshes.
struct FakeCli {
    root: PathBuf,
    indexed: AtomicUsize,
}

impl Runner for FakeCli {
    fn run(&self, args: &[String], _stdin: Option<&str>) -> RunOutput {
        let fail = |text: &str| RunOutput {
            success: false,
            text: text.into(),
        };
        match args[0].as_str() {
            "index" => {
                self.indexed.fetch_add(1, Ordering::SeqCst);
            }
            "capture" => {
                let path = self.root.join(&args[3]);
                let Ok(mut body) = fs::read_to_string(&path) else {
                    return fail("note not found");
                };
                body.push_str(&format!("- {}\n", args[1]));
                fs::write(path, body).unwrap();
            }
            "new" => {
                let path = self.root.join(&args[1]);
                if path.exists() {
                    return fail("already exists");
                }
                fs::write(path, "# New\n").unwrap();
            }
            "claim" => {
                let path = self.root.join("tasks.md");
                let body = fs::read_to_string(&path).unwrap();
                if !body.contains("[ ]") {
                    return fail("already claimed");
                }
                fs::write(path, body.replace("[ ]", &format!("[/] @{}", args[1]))).unwrap();
            }
            "half" => {
                fs::write(self.root.join(&args[1]), "one source\n").unwrap();
                return fail("the other source failed");
            }
            "brain" => {
                let path = self.root.join("memory.md");
                let body = fs::read_to_string(&path).unwrap_or_default();
                fs::write(path, format!("{body}- {}\n", args[2])).unwrap();
                if !args.iter().any(|arg| arg == "--no-commit") {
                    git(&self.root, &["add", "memory.md"]);
                    git(&self.root, &["commit", "--quiet", "-m", "agent: remember"]);
                }
            }
            "show" => {
                return RunOutput {
                    success: true,
                    text: fs::read_to_string(self.root.join(&args[1])).unwrap_or_default(),
                }
            }
            _ => return fail("unknown"),
        }
        RunOutput {
            success: true,
            text: "{}".into(),
        }
    }
}

fn git(dir: &Path, args: &[&str]) -> String {
    let output = Command::new("git")
        .arg("-C")
        .arg(dir)
        .args(["-c", "user.name=Mac", "-c", "user.email=mac@example.com"])
        .args([
            "-c",
            "commit.gpgsign=false",
            "-c",
            "init.defaultBranch=main",
        ])
        .args(args)
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "git {args:?}: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8_lossy(&output.stdout).trim().to_string()
}

/// A bare remote, the Mac's clone with one daily note, and the host's clone.
struct Fixture {
    _dir: tempfile::TempDir,
    remote: PathBuf,
    mac: PathBuf,
    host: PathBuf,
}

fn fixture() -> Fixture {
    let dir = tempfile::tempdir().unwrap();
    let remote = dir.path().join("remote.git");
    let mac = dir.path().join("mac");
    let host = dir.path().join("host");
    git(dir.path(), &["init", "--quiet", "--bare", "remote.git"]);
    git(
        dir.path(),
        &["clone", "--quiet", remote.to_str().unwrap(), "mac"],
    );
    git(&mac, &["checkout", "--quiet", "-B", "main"]);
    fs::create_dir_all(mac.join("daily")).unwrap();
    fs::write(mac.join("daily/2026-11-04.md"), "# 4 Nov\n- from the mac\n").unwrap();
    git(&mac, &["add", "--all"]);
    git(&mac, &["commit", "--quiet", "-m", "vault sync: start"]);
    git(&mac, &["push", "--quiet", "origin", "main"]);
    git(
        dir.path(),
        &["clone", "--quiet", remote.to_str().unwrap(), "host"],
    );
    Fixture {
        _dir: dir,
        remote,
        mac,
        host,
    }
}

fn open(host: &Path) -> VaultSync<FakeCli> {
    let cli = FakeCli {
        root: host.to_path_buf(),
        indexed: AtomicUsize::new(0),
    };
    VaultSync::open(host, cli, SyncOptions::default()).unwrap()
}

fn args(words: &[&str]) -> Vec<String> {
    words.iter().map(|word| word.to_string()).collect()
}

fn capture(sync: &VaultSync<FakeCli>, text: &str) -> RunOutput {
    sync.run(
        &args(&["capture", text, "--to", "daily/2026-11-04.md"]),
        None,
    )
}

fn mac_pull(fixture: &Fixture) -> String {
    git(&fixture.mac, &["pull", "--quiet", "--ff-only"]);
    fs::read_to_string(fixture.mac.join("daily/2026-11-04.md")).unwrap()
}

fn mac_capture(fixture: &Fixture, line: &str) {
    let path = fixture.mac.join("daily/2026-11-04.md");
    let body = fs::read_to_string(&path).unwrap() + line + "\n";
    fs::write(path, body).unwrap();
    git(
        &fixture.mac,
        &["commit", "--quiet", "-am", "vault sync: mac"],
    );
    git(&fixture.mac, &["push", "--quiet", "origin", "main"]);
}

#[test]
fn an_agent_write_is_committed_pushed_and_indexed() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    assert!(capture(&sync, "from an agent").success);
    assert_eq!(
        mac_pull(&fixture),
        "# 4 Nov\n- from the mac\n- from an agent\n"
    );
    let subject = git(&fixture.host, &["log", "-1", "--format=%an: %s"]);
    assert_eq!(
        subject,
        "Kore host: kore: capture from an agent --to daily/2026-11-04.md (via MCP)"
    );
    assert_eq!(sync.inner.indexed.load(Ordering::SeqCst), 1);
    assert!(journaled(&fixture).is_empty());
}

#[test]
fn a_mac_edit_to_the_same_note_is_replayed_under_not_merged() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    // The host is offline for a moment: its write stays journaled.
    git(&fixture.host, &["remote", "set-url", "origin", "/nowhere"]);
    assert!(capture(&sync, "from an agent").success);
    assert_eq!(journal_lines(&fixture), 1);
    // Meanwhile the Mac appends to the same daily note: a textual conflict.
    mac_capture(&fixture, "- later on the mac");
    git(
        &fixture.host,
        &[
            "remote",
            "set-url",
            "origin",
            fixture.remote.to_str().unwrap(),
        ],
    );

    let report = sync.sync().unwrap();
    assert_eq!(report.pulled, 1);
    assert_eq!(report.replayed, 1);
    assert_eq!(report.pushed, 1);
    assert!(report.reindexed);
    let body = mac_pull(&fixture);
    assert_eq!(
        body,
        "# 4 Nov\n- from the mac\n- later on the mac\n- from an agent\n"
    );
    assert!(!body.contains("<<<<<<<"));
    assert!(journaled(&fixture).is_empty());
}

#[test]
fn a_named_agents_write_is_signed_with_its_name_even_after_a_replay() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    git(&fixture.host, &["remote", "set-url", "origin", "/nowhere"]);
    let write = args(&["capture", "from grok", "--to", "daily/2026-11-04.md"]);
    assert!(
        sync.run_as(
            &write,
            None,
            &AgentIdentity::for_caller(Some("Grok <bot>")),
            None
        )
        .success
    );
    let id = journaled(&fixture)[0].id.clone();
    mac_capture(&fixture, "- later on the mac");
    git(
        &fixture.host,
        &[
            "remote",
            "set-url",
            "origin",
            fixture.remote.to_str().unwrap(),
        ],
    );

    let report = sync.sync().unwrap();
    assert_eq!(report.replayed, 1);
    mac_pull(&fixture);
    let signed = git(&fixture.mac, &["log", "-1", "--format=%an <%ae>|%B"]);
    assert_eq!(
        signed,
        format!("Grok bot <grok-bot@agents.kore>|kore: capture from grok --to daily/2026-11-04.md (via MCP)\n\nKore-Agent: Grok bot\nKore-Operation: {id}")
    );
}

#[test]
fn an_unrelated_mac_change_rebases_without_replay() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    git(&fixture.host, &["remote", "set-url", "origin", "/nowhere"]);
    assert!(sync.run(&args(&["new", "idea.md"]), None).success);
    fs::write(fixture.mac.join("other.md"), "# Other\n").unwrap();
    git(&fixture.mac, &["add", "--all"]);
    git(
        &fixture.mac,
        &["commit", "--quiet", "-m", "vault sync: other"],
    );
    git(&fixture.mac, &["push", "--quiet", "origin", "main"]);
    git(
        &fixture.host,
        &[
            "remote",
            "set-url",
            "origin",
            fixture.remote.to_str().unwrap(),
        ],
    );

    let report = sync.sync().unwrap();
    assert_eq!((report.pulled, report.replayed, report.pushed), (1, 0, 1));
    mac_pull(&fixture);
    assert!(fixture.mac.join("idea.md").exists());
    assert!(fixture.host.join("other.md").exists());
}

#[test]
fn a_write_that_no_longer_applies_is_dropped_not_forced() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    git(&fixture.host, &["remote", "set-url", "origin", "/nowhere"]);
    assert!(capture(&sync, "from an agent").success);
    // The Mac deletes the note the agent wrote to.
    git(&fixture.mac, &["rm", "--quiet", "daily/2026-11-04.md"]);
    git(
        &fixture.mac,
        &["commit", "--quiet", "-m", "vault sync: delete"],
    );
    git(&fixture.mac, &["push", "--quiet", "origin", "main"]);
    git(
        &fixture.host,
        &[
            "remote",
            "set-url",
            "origin",
            fixture.remote.to_str().unwrap(),
        ],
    );

    let report = sync.sync().unwrap();
    assert_eq!(report.replayed, 0);
    assert_eq!(report.dropped.len(), 1, "{report:?}");
    assert!(report.dropped[0].contains("note not found"));
    assert!(!fixture.host.join("daily/2026-11-04.md").exists());
    assert!(!git(&fixture.host, &["status", "--porcelain"]).contains("2026"));
}

#[test]
fn the_journal_survives_a_restart_while_offline() {
    let fixture = fixture();
    {
        let sync = open(&fixture.host);
        git(&fixture.host, &["remote", "set-url", "origin", "/nowhere"]);
        assert!(capture(&sync, "before the restart").success);
    }
    git(
        &fixture.host,
        &[
            "remote",
            "set-url",
            "origin",
            fixture.remote.to_str().unwrap(),
        ],
    );
    mac_capture(&fixture, "- mac meanwhile");
    let sync = open(&fixture.host);
    assert_eq!(journal_lines(&fixture), 1);
    let report = sync.sync().unwrap();
    assert_eq!(report.replayed, 1);
    assert!(mac_pull(&fixture).ends_with("- mac meanwhile\n- before the restart\n"));
}

#[test]
fn reads_do_not_commit_and_the_index_stays_out_of_history() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    fs::create_dir_all(fixture.host.join(".kore")).unwrap();
    fs::write(fixture.host.join(".kore/index.sqlite"), "db").unwrap();
    let shown = sync.run(&args(&["show", "daily/2026-11-04.md"]), None);
    assert!(shown.text.contains("from the mac"));
    assert!(capture(&sync, "x").success);
    let files = git(&fixture.host, &["ls-files"]);
    assert!(!files.contains(".kore"), "{files}");
    assert_eq!(git(&fixture.host, &["rev-list", "--count", "HEAD"]), "2");
}

#[test]
fn a_dirty_clone_or_a_folder_without_git_is_refused() {
    let fixture = fixture();
    fs::write(fixture.host.join("stray.md"), "edited by hand").unwrap();
    let cli = || FakeCli {
        root: fixture.host.clone(),
        indexed: AtomicUsize::new(0),
    };
    let dirty = VaultSync::open(&fixture.host, cli(), SyncOptions::default());
    assert!(matches!(dirty, Err(CliError::Usage(message)) if message.contains("uncommitted")));
    let plain = tempfile::tempdir().unwrap();
    let none = VaultSync::open(plain.path(), cli(), SyncOptions::default());
    assert!(matches!(none, Err(CliError::Usage(message)) if message.contains("git clone")));
}

#[test]
fn subcommands_are_reads_only_when_listed() {
    assert!(is_read(&args(&["search", "x"])));
    assert!(is_read(&args(&["grep", "x"])));
    assert!(is_read(&args(&["explain", "x"])));
    assert!(!is_read(&args(&["guide", "--init"])));
    assert!(!is_read(&args(&["capture", "x"])));
    assert!(!is_read(&args(&["edit", "x"])));
    assert!(is_read(&args(&["task", "--", "list_tasks"])));
    assert!(!is_read(&args(&["task", "--", "claim_task"])));
}

/// The Mac's clone gains `count` more notes, pushed, and the host takes them in.
fn grow_vault(fixture: &Fixture, sync: &VaultSync<FakeCli>, count: usize) {
    for index in 0..count {
        fs::write(fixture.mac.join(format!("note-{index}.md")), "# Note\n").unwrap();
    }
    git(&fixture.mac, &["add", "--all"]);
    git(
        &fixture.mac,
        &["commit", "--quiet", "-m", "vault sync: notes"],
    );
    git(&fixture.mac, &["push", "--quiet", "origin", "main"]);
    assert_eq!(sync.sync().unwrap().paused, None);
}

#[test]
fn a_remote_wipe_pauses_until_the_owner_confirms() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    grow_vault(&fixture, &sync, 40);
    // A bad push upstream keeps two files of 41.
    git(&fixture.mac, &["rm", "--quiet", "note-*.md"]);
    git(
        &fixture.mac,
        &["commit", "--quiet", "-m", "agent: two files"],
    );
    git(&fixture.mac, &["push", "--quiet", "origin", "main"]);

    let report = sync.sync().unwrap();
    assert_eq!(
        report.paused,
        Some(Paused {
            direction: Direction::Incoming,
            deleted: 40,
            tracked: 41,
        })
    );
    assert_eq!(report.pulled, 0);
    assert!(fixture.host.join("note-0.md").exists());

    let report = sync.sync_confirming_deletions().unwrap();
    assert_eq!(report.paused, None);
    assert_eq!(report.pulled, 1);
    assert!(!fixture.host.join("note-0.md").exists());
}

#[test]
fn a_wipe_from_the_host_is_never_pushed_unconfirmed() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    grow_vault(&fixture, &sync, 120);
    git(&fixture.host, &["rm", "--quiet", "note-*.md"]);
    git(&fixture.host, &["commit", "--quiet", "-m", "kore: wipe"]);

    let report = sync.sync().unwrap();
    assert_eq!(
        report.paused,
        Some(Paused {
            direction: Direction::Outgoing,
            deleted: 120,
            tracked: 121,
        })
    );
    assert_eq!(report.pushed, 0);
    assert!(mac_pull_has(&fixture, "note-0.md"));

    assert_eq!(sync.sync_confirming_deletions().unwrap().pushed, 1);
    assert!(!mac_pull_has(&fixture, "note-0.md"));
}

#[test]
fn moving_a_folder_is_not_a_wipe() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    grow_vault(&fixture, &sync, 30);
    fs::create_dir_all(fixture.mac.join("archive")).unwrap();
    for index in 0..30 {
        let name = format!("note-{index}.md");
        git(&fixture.mac, &["mv", &name, &format!("archive/{name}")]);
    }
    git(
        &fixture.mac,
        &["commit", "--quiet", "-m", "vault sync: move"],
    );
    git(&fixture.mac, &["push", "--quiet", "origin", "main"]);
    let report = sync.sync().unwrap();
    assert_eq!(report.paused, None);
    assert!(fixture.host.join("archive/note-0.md").exists());
}

fn mac_pull_has(fixture: &Fixture, path: &str) -> bool {
    git(&fixture.mac, &["pull", "--quiet", "--ff-only"]);
    fixture.mac.join(path).exists()
}

/// Plays `kore task`: ticks a task as the agent that asked, and remembers who.
struct FakeTasks {
    root: PathBuf,
    callers: Mutex<Vec<Option<String>>>,
}

impl FakeTasks {
    fn write(&self, args: &[String], agent: Option<&str>) -> RunOutput {
        if args[0] == "task" {
            self.callers.lock().unwrap().push(agent.map(str::to_string));
            let path = self.root.join("daily/2026-11-04.md");
            let body = fs::read_to_string(&path).unwrap() + &args[2] + "\n";
            fs::write(path, body).unwrap();
        }
        RunOutput {
            success: true,
            text: "{}".into(),
        }
    }
}

impl Runner for FakeTasks {
    fn run(&self, args: &[String], _stdin: Option<&str>) -> RunOutput {
        self.write(args, None)
    }

    fn run_as(
        &self,
        args: &[String],
        _stdin: Option<&str>,
        agent: &AgentIdentity,
        _client: Option<&str>,
    ) -> RunOutput {
        self.write(args, Some(&agent.name))
    }
}

#[test]
fn an_agents_call_runs_as_that_agent_with_the_same_id_in_a_replay_too() {
    let fixture = fixture();
    let cli = FakeTasks {
        root: fixture.host.clone(),
        callers: Mutex::new(Vec::new()),
    };
    let sync = VaultSync::open(&fixture.host, cli, SyncOptions::default()).unwrap();
    git(&fixture.host, &["remote", "set-url", "origin", "/nowhere"]);
    let ada = AgentIdentity::for_caller(Some("Ada"));
    let call = args(&["task", "claim_task", "--new-id=abc123"]);
    assert!(sync.run_as(&call, None, &ada, None).success);
    mac_capture(&fixture, "- later on the mac");
    let remote = fixture.remote.to_str().unwrap();
    git(&fixture.host, &["remote", "set-url", "origin", remote]);
    assert_eq!(sync.sync().unwrap().replayed, 1);
    let ada = Some("Ada".to_string());
    assert_eq!(*sync.inner.callers.lock().unwrap(), [ada.clone(), ada]);
    assert!(mac_pull(&fixture).ends_with("- later on the mac\n--new-id=abc123\n"));
}

fn go_offline(fixture: &Fixture) {
    git(&fixture.host, &["remote", "set-url", "origin", "/nowhere"]);
}

fn go_online(fixture: &Fixture) {
    let remote = fixture.remote.to_str().unwrap();
    git(&fixture.host, &["remote", "set-url", "origin", remote]);
}

/// The Mac writes `file` and pushes it.
fn mac_writes(fixture: &Fixture, file: &str, body: &str) {
    git(&fixture.mac, &["pull", "--quiet", "--ff-only"]);
    fs::write(fixture.mac.join(file), body).unwrap();
    git(&fixture.mac, &["add", "--all"]);
    git(
        &fixture.mac,
        &["commit", "--quiet", "-m", "vault sync: mac"],
    );
    git(&fixture.mac, &["push", "--quiet", "origin", "main"]);
}

fn mac_reads(fixture: &Fixture, file: &str) -> String {
    git(&fixture.mac, &["pull", "--quiet", "--ff-only"]);
    fs::read_to_string(fixture.mac.join(file)).unwrap_or_default()
}

fn journaled(fixture: &Fixture) -> Vec<Operation> {
    let path = fixture.host.join(".git/kore-sync/journal.jsonl");
    Journal::load(path).unwrap().operations
}

fn journal_lines(fixture: &Fixture) -> usize {
    journaled(fixture).len()
}

fn remember(sync: &VaultSync<FakeCli>, text: &str) -> RunOutput {
    sync.run(&args(&["brain", "remember", text]), None)
}

#[test]
fn a_memory_write_is_journaled_pushed_and_replayed_like_any_other() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    assert!(remember(&sync, "Ada likes tea").success);
    assert_eq!(mac_reads(&fixture, "memory.md"), "- Ada likes tea\n");

    go_offline(&fixture);
    assert!(remember(&sync, "Ada moved to Oslo").success);
    assert_eq!(journal_lines(&fixture), 1);
    mac_writes(&fixture, "memory.md", "- Ada likes tea\n- from the mac\n");
    go_online(&fixture);
    assert_eq!(sync.sync().unwrap().replayed, 1);
    assert_eq!(
        mac_reads(&fixture, "memory.md"),
        "- Ada likes tea\n- from the mac\n- Ada moved to Oslo\n"
    );
    assert_eq!(journal_lines(&fixture), 0);
}

#[test]
fn a_commit_the_journal_does_not_know_survives_a_conflict() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    go_offline(&fixture);
    // Left by an older host, whose memory writes were never journaled.
    fs::write(fixture.host.join("idea.md"), "# Idea\n").unwrap();
    git(&fixture.host, &["add", "--all"]);
    git(&fixture.host, &["commit", "--quiet", "-m", "agent: idea"]);
    fs::write(fixture.host.join("daily/2026-11-04.md"), "# mine\n").unwrap();
    git(&fixture.host, &["commit", "--quiet", "-am", "by hand"]);
    mac_capture(&fixture, "- later on the mac");
    go_online(&fixture);

    let report = sync.sync().unwrap();
    assert_eq!(mac_reads(&fixture, "idea.md"), "# Idea\n");
    assert!(mac_pull(&fixture).ends_with("- later on the mac\n"));
    // The one that cannot go on top is named, with where it is kept.
    assert_eq!(report.dropped.len(), 1, "{report:?}");
    assert!(report.dropped[0].contains("by hand"), "{report:?}");
    let kept = git(&fixture.host, &["branch", "--list", "kore-kept/*"]);
    assert!(report.dropped[0].contains(kept.trim()), "{report:?}");
    let note = format!("{}:daily/2026-11-04.md", kept.trim());
    assert_eq!(git(&fixture.host, &["show", &note]), "# mine");
}

#[test]
fn commits_that_all_go_on_top_leave_no_branch_behind() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    go_offline(&fixture);
    fs::write(fixture.host.join("idea.md"), "# Idea\n").unwrap();
    git(&fixture.host, &["add", "--all"]);
    git(&fixture.host, &["commit", "--quiet", "-m", "agent: idea"]);
    assert!(capture(&sync, "from an agent").success);
    mac_capture(&fixture, "- later on the mac");
    go_online(&fixture);

    let report = sync.sync().unwrap();
    assert_eq!((report.replayed, report.dropped.len()), (1, 0));
    assert_eq!(mac_reads(&fixture, "idea.md"), "# Idea\n");
    assert!(mac_pull(&fixture).ends_with("- later on the mac\n- from an agent\n"));
    assert_eq!(git(&fixture.host, &["branch", "--list", "kore-kept/*"]), "");
}

#[test]
fn a_journaled_write_whose_commit_is_gone_is_replayed_not_forgotten() {
    let fixture = fixture();
    {
        let sync = open(&fixture.host);
        go_offline(&fixture);
        assert!(capture(&sync, "one").success);
        assert!(capture(&sync, "two").success);
    }
    // Killed between the reset onto the remote and the end of the replay.
    git(&fixture.host, &["reset", "--quiet", "--hard", "HEAD~1"]);
    go_online(&fixture);
    let report = open(&fixture.host).sync().unwrap();
    assert_eq!((report.replayed, report.pushed), (1, 2));
    assert!(mac_pull(&fixture).ends_with("- from the mac\n- one\n- two\n"));
    assert_eq!(journal_lines(&fixture), 0);
}

#[test]
fn a_write_pushed_just_before_a_crash_is_not_written_twice() {
    let fixture = fixture();
    {
        let sync = open(&fixture.host);
        go_offline(&fixture);
        assert!(capture(&sync, "from an agent").success);
    }
    go_online(&fixture);
    // Killed after the push, before the journal was cleared.
    git(&fixture.host, &["push", "--quiet", "origin", "HEAD:main"]);
    mac_writes(&fixture, "other.md", "# Other\n");
    let report = open(&fixture.host).sync().unwrap();
    assert_eq!((report.replayed, report.pushed), (0, 0));
    assert_eq!(
        mac_pull(&fixture),
        "# 4 Nov\n- from the mac\n- from an agent\n"
    );
    assert_eq!(journal_lines(&fixture), 0);
}

#[test]
fn a_write_journaled_just_before_a_crash_is_committed_at_the_next_start() {
    let fixture = fixture();
    {
        let sync = open(&fixture.host);
        go_offline(&fixture);
        assert!(capture(&sync, "from an agent").success);
    }
    // Killed after the journal was saved, before the commit.
    git(&fixture.host, &["reset", "--quiet", "--soft", "HEAD~1"]);
    go_online(&fixture);
    let report = open(&fixture.host).sync().unwrap();
    assert_eq!((report.replayed, report.pushed), (0, 1));
    assert_eq!(
        mac_pull(&fixture),
        "# 4 Nov\n- from the mac\n- from an agent\n"
    );
}

#[test]
fn an_operation_journaled_by_an_older_host_is_replayed_once() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    go_offline(&fixture);
    assert!(capture(&sync, "from an agent").success);
    drop(sync);
    // As the older host left it: no id in the journal nor in the commit.
    let line = r#"{"args":["capture","from an agent","--to","daily/2026-11-04.md"]}"#;
    let journal = fixture.host.join(".git/kore-sync/journal.jsonl");
    fs::write(journal, format!("{line}\n")).unwrap();
    let subject = "kore: capture from an agent --to daily/2026-11-04.md (via MCP)";
    git(
        &fixture.host,
        &["commit", "--quiet", "--amend", "-m", subject],
    );
    mac_capture(&fixture, "- later on the mac");
    go_online(&fixture);

    let report = open(&fixture.host).sync().unwrap();
    assert_eq!((report.replayed, report.dropped.len()), (1, 0));
    assert!(mac_pull(&fixture).ends_with("- later on the mac\n- from an agent\n"));
}

/// Another agent claims the task and pushes while this host writes.
struct Rival {
    cli: FakeCli,
    mac: PathBuf,
}

impl Runner for Rival {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        let output = self.cli.run(args, stdin);
        let task = self.mac.join("tasks.md");
        let open = fs::read_to_string(&task).unwrap();
        if args[0] == "claim" && open.contains("[ ]") {
            fs::write(task, open.replace("[ ]", "[/] @rival")).unwrap();
            git(&self.mac, &["commit", "--quiet", "-am", "rival claims"]);
            git(&self.mac, &["push", "--quiet", "origin", "main"]);
        }
        output
    }
}

#[test]
fn a_claim_that_lost_the_race_answers_as_refused() {
    let fixture = fixture();
    mac_writes(&fixture, "tasks.md", "- [ ] Send the offer\n");
    let cli = Rival {
        cli: FakeCli {
            root: fixture.host.clone(),
            indexed: AtomicUsize::new(0),
        },
        mac: fixture.mac.clone(),
    };
    let sync = VaultSync::open(&fixture.host, cli, SyncOptions::default()).unwrap();
    let answer = sync.run(&args(&["claim", "ada"]), None);
    assert_eq!(
        (answer.success, answer.text.as_str()),
        (false, "already claimed")
    );
    let tasks = fs::read_to_string(fixture.host.join("tasks.md")).unwrap();
    assert_eq!(tasks, "- [/] @rival Send the offer\n");
    assert_eq!(journal_lines(&fixture), 0);
}

#[test]
fn what_a_failed_command_left_behind_is_kept_apart_from_the_next_write() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    assert!(!sync.run(&args(&["half", "import.md"]), None).success);
    assert_eq!(mac_reads(&fixture, "import.md"), "one source\n");
    assert!(capture(&sync, "from an agent").success);
    let files = git(&fixture.host, &["show", "--format=", "--name-only", "HEAD"]);
    assert_eq!(files, "daily/2026-11-04.md");
}

#[test]
fn a_write_the_remote_already_has_is_not_run_again() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    go_offline(&fixture);
    assert!(sync.run(&args(&["new", "idea.md"]), None).success);
    mac_writes(&fixture, "idea.md", "# New\n");
    go_online(&fixture);
    let report = sync.sync().unwrap();
    assert_eq!((report.replayed, report.dropped.len()), (0, 0));
    assert_eq!(journal_lines(&fixture), 0);
}

/// A command that is not done until it is told so.
struct Held {
    cli: FakeCli,
    started: std::sync::mpsc::SyncSender<()>,
    finish: Mutex<std::sync::mpsc::Receiver<()>>,
}

impl Runner for Held {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        let output = self.cli.run(args, stdin);
        if args[0] == "capture" {
            self.started.send(()).unwrap();
            self.finish.lock().unwrap().recv().unwrap();
        }
        output
    }
}

#[test]
fn a_second_process_waits_for_the_write_under_way() {
    use std::sync::mpsc::sync_channel;
    let fixture = fixture();
    let (started, has_started) = sync_channel(1);
    let (finish, may_finish) = sync_channel(1);
    let cli = Held {
        cli: FakeCli {
            root: fixture.host.clone(),
            indexed: AtomicUsize::new(0),
        },
        started,
        finish: Mutex::new(may_finish),
    };
    let server = VaultSync::open(&fixture.host, cli, SyncOptions::default()).unwrap();
    std::thread::scope(|scope| {
        scope.spawn(|| {
            let line = args(&["capture", "one line", "--to", "daily/2026-11-04.md"]);
            assert!(server.run(&line, None).success);
        });
        has_started.recv().unwrap();
        // The note is changed and not committed yet: cron's `kore sync` comes in.
        let cron = scope.spawn(|| {
            let cli = FakeCli {
                root: fixture.host.clone(),
                indexed: AtomicUsize::new(0),
            };
            VaultSync::open(&fixture.host, cli, SyncOptions::default())?.sync()
        });
        std::thread::sleep(std::time::Duration::from_millis(200));
        let has_waited = !cron.is_finished();
        finish.send(()).unwrap();
        let report = cron.join().unwrap().unwrap();
        assert!(has_waited);
        assert_eq!((report.replayed, report.pushed), (0, 0));
    });
    assert_eq!(mac_pull(&fixture), "# 4 Nov\n- from the mac\n- one line\n");
}

#[test]
fn two_processes_on_one_clone_keep_each_others_journal() {
    let fixture = fixture();
    let (server, cron) = (open(&fixture.host), open(&fixture.host));
    go_offline(&fixture);
    assert!(capture(&cron, "one").success);
    assert!(capture(&server, "two").success);
    assert_eq!(journal_lines(&fixture), 2);
    mac_capture(&fixture, "- later on the mac");
    go_online(&fixture);
    assert_eq!(cron.sync().unwrap().replayed, 2);
    // What the other process pushed is not replayed from memory.
    assert_eq!(server.sync().unwrap().replayed, 0);
    assert!(mac_pull(&fixture).ends_with("- later on the mac\n- one\n- two\n"));
}

/// Run git where it is expected to stop on a conflict.
fn git_conflicts(dir: &Path, args: &[&str]) {
    let identity = ["-c", "user.name=Mac", "-c", "user.email=mac@example.com"];
    let mut command = Command::new("git");
    command.arg("-C").arg(dir).args(identity).args(args);
    assert!(!command.output().unwrap().status.success(), "{args:?}");
}

/// The host wrote `from an agent` offline, and the Mac pushed to the same place.
fn conflicting_write(fixture: &Fixture) {
    let sync = open(&fixture.host);
    go_offline(fixture);
    assert!(capture(&sync, "from an agent").success);
    mac_capture(fixture, "- later on the mac");
    go_online(fixture);
    git(&fixture.host, &["fetch", "--quiet", "origin"]);
}

fn assert_replayed_after_a_kill(fixture: &Fixture) {
    let report = open(&fixture.host).sync().unwrap();
    assert_eq!((report.replayed, report.dropped.len()), (1, 0));
    assert_eq!(
        mac_pull(fixture),
        "# 4 Nov\n- from the mac\n- later on the mac\n- from an agent\n"
    );
    assert_eq!(journal_lines(fixture), 0);
    let marker = fixture.host.join(".git/kore-sync/integrating");
    assert!(!marker.exists());
}

#[test]
fn a_host_killed_in_its_own_rebase_conflict_starts_over() {
    let fixture = fixture();
    conflicting_write(&fixture);
    fs::write(fixture.host.join(".git/kore-sync/integrating"), "main\n").unwrap();
    git_conflicts(&fixture.host, &["rebase", "origin/main"]);
    assert_replayed_after_a_kill(&fixture);
}

#[test]
fn a_host_killed_while_it_put_its_commits_back_starts_over() {
    let fixture = fixture();
    conflicting_write(&fixture);
    fs::write(fixture.host.join(".git/kore-sync/integrating"), "main\n").unwrap();
    git(
        &fixture.host,
        &["checkout", "--quiet", "--detach", "origin/main"],
    );
    git_conflicts(&fixture.host, &["cherry-pick", "main"]);
    assert_replayed_after_a_kill(&fixture);
}

#[test]
fn a_rebase_or_cherry_pick_kore_did_not_start_is_left_to_its_owner() {
    for by_hand in [["rebase", "origin/main"], ["cherry-pick", "origin/main"]] {
        let fixture = fixture();
        let server = open(&fixture.host);
        conflicting_write(&fixture);
        git_conflicts(&fixture.host, &by_hand);
        let note = fixture.host.join("daily/2026-11-04.md");
        let conflict = fs::read_to_string(&note).unwrap();
        assert!(conflict.contains("<<<<<<<"));

        let cli = FakeCli {
            root: fixture.host.clone(),
            indexed: AtomicUsize::new(0),
        };
        let refused = VaultSync::open(&fixture.host, cli, SyncOptions::default());
        let named = |err: CliError| assert!(err.to_string().contains(by_hand[0]), "{err}");
        named(refused.err().unwrap());
        named(server.sync().unwrap_err());
        assert!(!capture(&server, "another").success);
        assert_eq!(fs::read_to_string(&note).unwrap(), conflict);
        assert!(!mac_pull(&fixture).contains("<<<<<<<"));
        git(&fixture.host, &[by_hand[0], "--abort"]);
    }
}

#[test]
fn a_file_kore_does_not_sync_stays_in_the_clone() {
    let fixture = fixture();
    let server = open(&fixture.host);
    let kept = [
        ".env",
        "run.sh",
        ".obsidian/app.json",
        "node_modules/x/README.md",
    ];
    for file in kept {
        let path = fixture.host.join(file);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, "TOKEN=1\n").unwrap();
    }
    fs::write(fixture.host.join("by hand.md"), "# By hand\n").unwrap();
    fs::create_dir_all(fixture.host.join("assets")).unwrap();
    for file in ["assets/a.png", "assets/a.png.kore.md"] {
        fs::write(fixture.host.join(file), "x").unwrap();
    }
    // With the pass that finds them, one that pulls, and an agent's write.
    let report = server.sync().unwrap();
    assert_eq!(report.unpublished, kept.len());
    assert!(report
        .unpublished_line()
        .unwrap()
        .starts_with("4 new files"));
    mac_writes(&fixture, "other.md", "# Other\n");
    assert_eq!(server.sync().unwrap().pulled, 1);
    assert!(capture(&server, "from an agent").success);
    // And one that conflicts, whose replay is refused and cleaned up.
    go_offline(&fixture);
    assert!(server.run(&args(&["new", "same.md"]), None).success);
    mac_writes(&fixture, "same.md", "# Another\n");
    go_online(&fixture);
    assert_eq!(server.sync().unwrap().dropped.len(), 1);

    let files = git(
        &fixture.host,
        &["ls-tree", "-r", "--name-only", "origin/main"],
    );
    let files: Vec<&str> = files.lines().collect();
    let synced = [
        "assets/a.png",
        "assets/a.png.kore.md",
        "by hand.md",
        "daily/2026-11-04.md",
        "other.md",
        "same.md",
    ];
    assert_eq!(files, synced);
    for file in kept {
        assert!(fixture.host.join(file).exists(), "{file}");
    }
    // Nor do they keep the host from starting.
    open(&fixture.host).sync().unwrap();
}

/// The host commits `file` by hand, merges what the Mac pushed meanwhile with
/// `resolve`, and the Mac then changes the daily note an agent wrote to.
fn merge_by_hand(fixture: &Fixture, sync: &VaultSync<FakeCli>, resolve: &dyn Fn(&Path)) {
    go_offline(fixture);
    assert!(capture(sync, "from an agent").success);
    fs::write(fixture.host.join("idea.md"), "# Mine\n").unwrap();
    git(&fixture.host, &["add", "idea.md"]);
    git(&fixture.host, &["commit", "--quiet", "-m", "my idea"]);
    go_online(fixture);
    git(&fixture.host, &["fetch", "--quiet", "origin"]);
    let mut merge = Command::new("git");
    let identity = ["-c", "user.name=Me", "-c", "user.email=me@example.com"];
    merge.arg("-C").arg(&fixture.host).args(identity);
    merge.args(["merge", "--quiet", "--no-commit", "origin/main"]);
    merge.output().unwrap();
    resolve(&fixture.host);
    git(&fixture.host, &["add", "--all"]);
    git(&fixture.host, &["commit", "--quiet", "-m", "my merge"]);
    mac_capture(fixture, "- later on the mac");
}

#[test]
fn a_merge_whose_changes_all_landed_is_not_reported() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    mac_writes(&fixture, "other.md", "# Other\n");
    merge_by_hand(&fixture, &sync, &|_| ());
    let report = sync.sync().unwrap();
    assert_eq!((report.replayed, report.dropped), (1, Vec::new()));
    assert_eq!(mac_reads(&fixture, "idea.md"), "# Mine\n");
    assert_eq!(git(&fixture.host, &["branch", "--list", "kore-kept/*"]), "");
}

#[test]
fn what_a_merge_settled_by_hand_is_kept_and_reported() {
    for (theirs, settled) in [
        // A conflict, and a change slipped into a merge that had none.
        ("idea.md", "# Mine and theirs\n"),
        ("other.md", "# Mine, better\n"),
    ] {
        let fixture = fixture();
        let sync = open(&fixture.host);
        mac_writes(&fixture, theirs, "# Theirs\n");
        merge_by_hand(&fixture, &sync, &|host| {
            fs::write(host.join("idea.md"), settled).unwrap();
        });
        let report = sync.sync().unwrap();
        let reported = report.dropped.join("\n");
        assert!(reported.contains("my merge"), "{reported}");
        let kept = git(&fixture.host, &["branch", "--list", "kore-kept/*"]);
        assert!(reported.contains(kept.trim()), "{reported}");
        let note = format!("{}:idea.md", kept.trim());
        assert_eq!(git(&fixture.host, &["show", &note]), settled.trim());
        assert!(mac_pull(&fixture).ends_with("- later on the mac\n- from an agent\n"));
    }
}

#[test]
fn what_a_merge_settled_by_hand_outlives_a_rebase_that_would_apply() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    mac_writes(&fixture, "other.md", "# Other\n");
    merge_by_hand(&fixture, &sync, &|host| {
        fs::write(host.join("idea.md"), "# Mine, better\n").unwrap();
    });
    // The Mac takes its line back: nothing conflicts any more.
    let note = "# 4 Nov\n- from the mac\n";
    mac_writes(&fixture, "daily/2026-11-04.md", note);
    let report = sync.sync().unwrap();
    assert_eq!(report.dropped.len(), 1, "{report:?}");
    assert!(report.dropped[0].contains("my merge"));
}

/// The one branch that keeps what is not on the remote, named in the report.
fn kept_branch(fixture: &Fixture, report: &SyncReport) -> String {
    let kept = git(&fixture.host, &["branch", "--list", "kore-kept/*"]);
    let kept = kept.trim().to_string();
    assert!(!kept.is_empty() && !kept.contains('\n'), "{kept:?}");
    assert_eq!(report.dropped.len(), 1, "{report:?}");
    assert!(report.dropped[0].contains(&kept), "{report:?}");
    kept
}

#[test]
fn a_write_refused_in_a_replay_is_kept_on_a_branch() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    go_offline(&fixture);
    assert!(sync.run(&args(&["new", "idea.md"]), None).success);
    mac_writes(&fixture, "idea.md", "# Another idea\n");
    go_online(&fixture);
    let report = sync.sync().unwrap();
    assert!(report.dropped[0].contains("already exists"), "{report:?}");
    let note = format!("{}:idea.md", kept_branch(&fixture, &report));
    assert_eq!(git(&fixture.host, &["show", &note]), "# New");
    assert_eq!(mac_reads(&fixture, "idea.md"), "# Another idea\n");
}

#[test]
fn a_write_refused_after_its_commit_was_undone_is_kept_too() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    go_offline(&fixture);
    assert!(sync.run(&args(&["new", "idea.md"]), None).success);
    git(&fixture.host, &["reset", "--quiet", "--hard", "HEAD~1"]);
    mac_writes(&fixture, "idea.md", "# Another idea\n");
    git(
        &fixture.host,
        &["pull", "--quiet", fixture.remote.to_str().unwrap(), "main"],
    );
    go_online(&fixture);
    let report = sync.sync().unwrap();
    let note = format!("{}:idea.md", kept_branch(&fixture, &report));
    assert_eq!(git(&fixture.host, &["show", &note]), "# New");
}

/// Someone edits a note in the clone while the first command runs.
struct EditedMeanwhile {
    cli: FakeCli,
    edited: AtomicUsize,
}

impl Runner for EditedMeanwhile {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        let output = self.cli.run(args, stdin);
        if args[0] == "capture" && self.edited.fetch_add(1, Ordering::SeqCst) == 0 {
            fs::write(self.cli.root.join("plan.md"), "# Plan, by hand\n").unwrap();
        }
        output
    }
}

#[test]
fn an_edit_by_hand_during_a_write_is_kept_when_the_write_is_replayed() {
    let fixture = fixture();
    mac_writes(&fixture, "plan.md", "# Plan\n");
    let cli = EditedMeanwhile {
        cli: FakeCli {
            root: fixture.host.clone(),
            indexed: AtomicUsize::new(0),
        },
        edited: AtomicUsize::new(0),
    };
    let sync = VaultSync::open(&fixture.host, cli, SyncOptions::default()).unwrap();
    sync.sync().unwrap();
    go_offline(&fixture);
    let line = args(&["capture", "from an agent", "--to", "daily/2026-11-04.md"]);
    assert!(sync.run(&line, None).success);
    mac_capture(&fixture, "- later on the mac");
    go_online(&fixture);

    let report = sync.sync().unwrap();
    assert_eq!(report.replayed, 1);
    assert!(mac_pull(&fixture).ends_with("- later on the mac\n- from an agent\n"));
    let kept = kept_branch(&fixture, &report);
    assert!(report.dropped[0].contains("plan.md"), "{report:?}");
    let note = format!("{kept}:plan.md");
    assert_eq!(git(&fixture.host, &["show", &note]), "# Plan, by hand");
}

#[test]
fn a_file_the_remote_stops_ignoring_outlives_a_refused_write() {
    let fixture = fixture();
    mac_writes(&fixture, ".gitignore", "draft.md\n");
    let sync = open(&fixture.host);
    sync.sync().unwrap();
    fs::write(fixture.host.join("draft.md"), "# Only here\n").unwrap();
    go_offline(&fixture);
    assert!(sync.run(&args(&["new", "idea.md"]), None).success);
    mac_writes(&fixture, "idea.md", "# Another idea\n");
    mac_writes(&fixture, ".gitignore", "\n");
    go_online(&fixture);
    assert_eq!(sync.sync().unwrap().dropped.len(), 1);
    let draft = fs::read_to_string(fixture.host.join("draft.md"));
    assert_eq!(draft.unwrap(), "# Only here\n");
}

#[test]
fn an_unrelated_history_that_drops_the_vault_pauses_too() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    grow_vault(&fixture, &sync, 40);
    git(&fixture.mac, &["checkout", "--quiet", "--orphan", "new"]);
    git(&fixture.mac, &["rm", "-r", "--quiet", "--cached", "."]);
    fs::write(fixture.mac.join("note-0.md"), "# Rewritten\n").unwrap();
    git(&fixture.mac, &["add", "note-0.md"]);
    git(&fixture.mac, &["commit", "--quiet", "-m", "start over"]);
    let push = ["push", "--quiet", "--force", "origin", "new:main"];
    git(&fixture.mac, &push);

    let report = sync.sync().unwrap();
    let paused = Paused {
        direction: Direction::Incoming,
        deleted: 40,
        tracked: 41,
    };
    assert_eq!(report.paused, Some(paused));
    assert!(fixture.host.join("note-1.md").exists());
}

/// Dies once the command has written, as a killed host does.
struct Killed(FakeCli);

impl Runner for Killed {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        self.0.run(args, stdin);
        panic!("killed");
    }
}

#[test]
fn a_host_killed_before_it_journaled_a_write_starts_again() {
    let fixture = fixture();
    let cli = Killed(FakeCli {
        root: fixture.host.clone(),
        indexed: AtomicUsize::new(0),
    });
    let sync = VaultSync::open(&fixture.host, cli, SyncOptions::default()).unwrap();
    let line = args(&["capture", "from an agent", "--to", "daily/2026-11-04.md"]);
    let killed = std::thread::spawn(move || sync.run(&line, None).success).join();
    assert!(killed.is_err());

    let report = open(&fixture.host).sync().unwrap();
    assert_eq!((report.replayed, report.pushed), (0, 1));
    assert!(mac_pull(&fixture).ends_with("- from an agent\n"));
    // Only once: from here on a dirty clone is somebody else's work again.
    fs::write(fixture.host.join("stray.md"), "edited by hand").unwrap();
    let cli = FakeCli {
        root: fixture.host.clone(),
        indexed: AtomicUsize::new(0),
    };
    assert!(VaultSync::open(&fixture.host, cli, SyncOptions::default()).is_err());
}

#[test]
fn a_note_left_by_a_killed_replay_does_not_keep_the_host_from_starting() {
    let fixture = fixture();
    conflicting_write(&fixture);
    fs::write(fixture.host.join(".git/kore-sync/integrating"), "main\n").unwrap();
    let onto_remote = ["checkout", "--quiet", "--detach", "origin/main"];
    git(&fixture.host, &onto_remote);
    fs::write(fixture.host.join("idea 2.md"), "# Half way\n").unwrap();
    assert_replayed_after_a_kill(&fixture);
    assert_eq!(mac_reads(&fixture, "idea 2.md"), "# Half way\n");
}
