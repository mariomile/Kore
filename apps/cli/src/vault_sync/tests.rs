//! The synced host against a real git remote: a Mac's clone on one side, the
//! host's on the other, and a runner that plays the CLI.

use super::*;
use std::path::PathBuf;
use std::process::Command;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

mod crashes;
mod deletions;
mod kept_work;
mod shared_clone;
mod writes;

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
