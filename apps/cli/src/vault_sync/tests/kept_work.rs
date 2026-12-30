//! What cannot go on top of the remote is kept on a branch and reported.

use super::*;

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
