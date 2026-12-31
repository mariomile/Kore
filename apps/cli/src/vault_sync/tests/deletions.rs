//! A pass that would delete much of the vault stops for the owner.

use super::*;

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
