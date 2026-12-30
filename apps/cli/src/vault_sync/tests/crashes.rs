//! A host that died in the middle, or left its journal to the next one.

use super::*;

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
