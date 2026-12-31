//! The writes of a session become one commit.

use super::*;

/// Writes one line per call into the note its last argument names, as a
/// real write subcommand would, and remembers the argv.
struct Writer {
    root: std::path::PathBuf,
    calls: std::sync::Mutex<Vec<Vec<String>>>,
}

impl Runner for &Writer {
    fn run(&self, args: &[String], _stdin: Option<&str>) -> RunOutput {
        self.calls.lock().unwrap().push(args.to_vec());
        if args[0] != "guide" {
            let note = self.root.join(format!("{}.md", args[0]));
            let before = std::fs::read_to_string(&note).unwrap_or_default();
            std::fs::write(&note, format!("{before}- {}\n", args.join(" "))).unwrap();
        }
        RunOutput {
            success: args[0] != "guide",
            text: "{}".to_string(),
        }
    }
}

fn git(dir: &std::path::Path, args: &[&str]) -> String {
    let output = Command::new("git")
        .arg("-C")
        .arg(dir)
        .args([
            "-c",
            "user.name=Marta",
            "-c",
            "user.email=m@example.com",
            "-c",
            "commit.gpgsign=false",
        ])
        .args(args)
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8_lossy(&output.stdout).into_owned()
}

#[test]
fn a_session_of_writes_is_one_commit_and_the_kit_never_commits_alone() {
    let dir = tempfile::tempdir().unwrap();
    git(dir.path(), &["init", "--quiet"]);
    std::fs::write(dir.path().join("README.md"), "# Vault\n").unwrap();
    git(dir.path(), &["add", "-A"]);
    git(dir.path(), &["commit", "--quiet", "-m", "start"]);
    let writer = Writer {
        root: dir.path().to_path_buf(),
        calls: Default::default(),
    };
    let server = Server::new(&writer, false)
        .with_memory_kit(Some("System".to_string()))
        .owner_named(Some("Dream".to_string()))
        .commit_in_batches(dir.path());
    assert!(tool_names(&server).iter().any(|name| name == "commit"));

    let remembered = call(
        &server,
        "remember",
        json!({ "text": "Ada runs sales", "target": "People/Ada.md" }),
    );
    assert!(
        text_of(&remembered).contains("1 file(s) wait for one commit"),
        "{remembered}"
    );
    call(
        &server,
        "set_properties",
        json!({ "note": "Ada", "set": { "role": "cto" } }),
    );
    call(&server, "read_note", json!({ "note": "Ada" }));
    assert!(writer.calls.lock().unwrap()[0].ends_with(&["--no-commit".to_string()]));
    assert_eq!(
        git(dir.path(), &["rev-list", "--count", "HEAD"]).trim(),
        "1"
    );

    let committed = call(
        &server,
        "commit",
        json!({ "message": "dream of 2026-12-06" }),
    );
    assert!(
        text_of(&committed).contains("Dream: dream of 2026-12-06 (remember ×1, set_properties ×1)"),
        "{committed}"
    );
    assert_eq!(
        git(dir.path(), &["rev-list", "--count", "HEAD"]).trim(),
        "2"
    );
    let files = git(dir.path(), &["show", "--name-only", "--format=%an", "HEAD"]);
    assert!(
        files.starts_with("Dream\n") && files.contains("brain.md") && files.contains("set.md"),
        "{files}"
    );
    assert!(!files.contains("show.md"), "a read is not a write: {files}");

    // The episode closes the session: its own write lands in one commit.
    let episode = call(
        &server,
        "log_episode",
        json!({ "title": "Dream", "summary": "Sorted the transit." }),
    );
    assert!(
        text_of(&episode).contains("Committed 1 file(s)"),
        "{episode}"
    );
    assert_eq!(
        git(dir.path(), &["rev-list", "--count", "HEAD"]).trim(),
        "3"
    );
    let nothing = call(&server, "commit", json!({}));
    assert!(text_of(&nothing).contains("Nothing to commit"), "{nothing}");
}

#[test]
fn writes_left_pending_are_committed_when_the_session_ends() {
    let dir = tempfile::tempdir().unwrap();
    git(dir.path(), &["init", "--quiet"]);
    let writer = Writer {
        root: dir.path().to_path_buf(),
        calls: Default::default(),
    };
    let server = Server::new(&writer, false).commit_in_batches(dir.path());
    let session = concat!(
        r#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"append_to_note","arguments":{"note":"Ada","markdown":"hi"}}}"#,
        "\n"
    );
    let mut out = Vec::new();
    serve_session(&server, session.as_bytes(), &mut out).unwrap();
    assert_eq!(
        git(dir.path(), &["rev-list", "--count", "HEAD"]).trim(),
        "1"
    );
}

#[test]
fn a_vault_outside_git_offers_no_commit() {
    let dir = tempfile::tempdir().unwrap();
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false).commit_in_batches(dir.path());
    assert!(!tool_names(&server).iter().any(|name| name == "commit"));
}
