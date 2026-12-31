//! Two processes, or a person, at work on the same clone.

use super::*;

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
