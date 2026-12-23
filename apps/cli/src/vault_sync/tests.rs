use super::*;
use std::sync::atomic::{AtomicUsize, Ordering};

/// Plays the CLI: `capture <text> --to <file>` appends a bullet,
/// `new <file>` claims a file, `index` counts refreshes.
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
    assert!(sync.journal.lock().unwrap().operations.is_empty());
}

#[test]
fn a_mac_edit_to_the_same_note_is_replayed_under_not_merged() {
    let fixture = fixture();
    let sync = open(&fixture.host);
    // The host is offline for a moment: its write stays journaled.
    git(&fixture.host, &["remote", "set-url", "origin", "/nowhere"]);
    assert!(capture(&sync, "from an agent").success);
    assert_eq!(sync.journal.lock().unwrap().operations.len(), 1);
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
    assert!(sync.journal.lock().unwrap().operations.is_empty());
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
        "Grok bot <grok-bot@agents.kore>|kore: capture from grok --to daily/2026-11-04.md (via MCP)\n\nKore-Agent: Grok bot"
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
    assert_eq!(sync.journal.lock().unwrap().operations.len(), 1);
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
