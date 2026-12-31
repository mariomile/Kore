//! Agents write on the host while the Mac pushes.

use super::*;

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
