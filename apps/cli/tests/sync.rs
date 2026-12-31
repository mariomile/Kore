//! `kore sync` through the real binary, on a clone of a local remote.

mod common;

use std::fs;
use std::path::Path;
use std::process::{Command, Output};

use common::*;

fn git(dir: &Path, args: &[&str]) {
    let output = Command::new("git")
        .arg("-C")
        .arg(dir)
        .args(["-c", "user.name=Mac", "-c", "user.email=mac@example.com"])
        .args(["-c", "commit.gpgsign=false"])
        .args(args)
        .output()
        .unwrap();
    assert!(output.status.success(), "git {args:?}: {}", stderr(&output));
}

fn commit(dir: &Path, note: &str, text: &str) {
    fs::write(dir.join(note), text).unwrap();
    git(dir, &["add", "--all"]);
    git(dir, &["commit", "--quiet", "-m", &format!("write {text}")]);
}

/// A remote, the Mac's clone and the host's, with one note.
fn clones() -> tempfile::TempDir {
    let dir = tempfile::tempdir().unwrap();
    let init = ["init", "--quiet", "--bare", "-b", "main", "remote.git"];
    git(dir.path(), &init);
    git(dir.path(), &["clone", "--quiet", "remote.git", "mac"]);
    let (mac, host) = (dir.path().join("mac"), dir.path().join("host"));
    git(&mac, &["checkout", "--quiet", "-B", "main"]);
    commit(&mac, "a.md", "start");
    git(&mac, &["push", "--quiet", "origin", "main"]);
    git(dir.path(), &["clone", "--quiet", "remote.git", "host"]);
    fs::create_dir(host.join(".kore")).unwrap();
    dir
}

/// A host's clone with a commit made by hand that conflicts with the remote.
fn host_in_conflict() -> tempfile::TempDir {
    let dir = clones();
    let mac = dir.path().join("mac");
    commit(&dir.path().join("host"), "a.md", "by hand");
    commit(&mac, "a.md", "from the mac");
    git(&mac, &["push", "--quiet", "origin", "main"]);
    dir
}

/// The connectors' answer when one of them ran and had nothing new.
const NOTHING_NEW: &str = r#"echo '{"id":1,"command":"sources_report","args":{"reports":[{"id":"readwise","created":0,"updated":0,"syncedAt":null}]}}'"#;

/// `kore sync --sources` with a shell script in the connectors' place.
fn sync_sources(dir: &Path, script: &str, args: &[&str]) -> Output {
    let stand_in = dir.join("sources.sh");
    fs::write(&stand_in, script).unwrap();
    Command::new(env!("CARGO_BIN_EXE_kore"))
        .arg("--graph")
        .arg(dir.join("host"))
        .args(["sync", "--sources"])
        .args(args)
        .env("KORE_NODE", "sh")
        .env("KORE_SOURCES", stand_in)
        .env_remove("KORE_GRAPH")
        .output()
        .unwrap()
}

#[test]
fn what_the_first_pass_set_aside_is_named_whatever_the_sources_do() {
    for (script, is_fine) in [(NOTHING_NEW, true), ("exit 1", false)] {
        let dir = host_in_conflict();
        let output = sync_sources(dir.path(), script, &[]);
        assert_eq!(output.status.success(), is_fine, "{}", stderr(&output));
        assert!(stderr(&output).contains("kore-kept/"), "{script}");

        let dir = host_in_conflict();
        let output = sync_sources(dir.path(), script, &["--json"]);
        assert_eq!(output.status.success(), is_fine);
        let report = json(&output);
        let dropped = report["dropped"][0].as_str().unwrap();
        assert!(dropped.contains("kore-kept/"), "{script}: {report}");
        assert_eq!(report["pulled"], 1);
    }
}

#[test]
fn imports_a_replay_could_not_repeat_are_kept_and_named() {
    let dir = clones();
    // The Mac pushes the same note while the import runs, and the second run,
    // on top of the Mac's, fails.
    let script = format!(
        r#"cd "$(dirname "$0")"
[ -e ran ] && exit 1
touch ran
echo pulled > host/highlights.md
echo mine > mac/highlights.md
git -C mac add highlights.md
git -C mac -c user.name=Mac -c user.email=mac@example.com commit --quiet -m mac
git -C mac push --quiet origin main
{NOTHING_NEW}
"#
    );
    let output = sync_sources(dir.path(), &script, &[]);
    assert!(!output.status.success());
    let said = stderr(&output);
    assert!(said.contains("kore-kept/"), "{said}");
    assert!(!said.contains("is committed"), "{said}");
    let host = dir.path().join("host");
    let kept = Command::new("git")
        .arg("-C")
        .arg(&host)
        .args(["log", "--branches=kore-kept/*", "-1", "--format=", "-p"])
        .output()
        .unwrap();
    assert!(stdout(&kept).contains("+pulled"), "{}", stdout(&kept));
}
