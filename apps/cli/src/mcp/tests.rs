//! The MCP server's messages, driven by a recording runner.

use std::cell::RefCell;

use super::prompts::WEEKLY_CHANGED_CAP;
use super::*;

#[derive(Default)]
struct Recorder {
    calls: RefCell<Vec<(Vec<String>, Option<String>)>>,
}

impl Runner for &Recorder {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        self.calls
            .borrow_mut()
            .push((args.to_vec(), stdin.map(str::to_string)));
        RunOutput {
            success: args[0] != "today",
            text: if args[0] == "today" {
                "no daily note for 2026-10-17 yet".to_string()
            } else {
                "{}".to_string()
            },
        }
    }
}

fn call<R: Runner>(server: &Server<R>, name: &str, arguments: Value) -> Value {
    server
        .handle(&json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": { "name": name, "arguments": arguments } }))
        .unwrap()
}

/// The least a tool can be called with, from its own schema.
fn sample_arguments(tool: &Tool) -> Map<String, Value> {
    let sample = |key: &str| match tool.properties[key]["type"].as_str() {
        Some("array") => json!(["one"]),
        Some("object") => json!({ "one": "two" }),
        _ => json!("one"),
    };
    let mut keys = tool.required.clone();
    if tool.name == "set_properties" {
        keys.push("set");
    }
    keys.into_iter()
        .map(|key| (key.to_string(), sample(key)))
        .collect()
}

#[test]
fn the_synced_host_treats_exactly_the_reading_tools_as_reads() {
    for tool in tools().into_iter().chain(kit_tools()) {
        let arguments = sample_arguments(&tool);
        let built = invocation_for(&tool, &arguments, None);
        let args = built
            .unwrap_or_else(|err| panic!("{}: {err}", tool.name))
            .args;
        let reads = tool.effect == Effect::Read;
        assert_eq!(crate::vault_sync::is_read(&args), reads, "{}", tool.name);
    }
}

#[test]
fn maps_tool_arguments_to_argv_with_positionals_after_the_separator() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    call(
        &server,
        "search",
        json!({ "query": "-draft plans", "limit": 5 }),
    );
    call(
        &server,
        "create_note",
        json!({ "title": "Acme", "body": "line 1\nline 2", "tags": ["company"],
                "properties": { "stage": "lead", "topics": ["a", "b"] } }),
    );
    let calls = recorder.calls.borrow();
    assert_eq!(calls[0].0, ["search", "--limit=5", "--", "-draft plans"]);
    assert_eq!(
        calls[1].0,
        [
            "new",
            "--tag=company",
            "--set=stage=lead",
            "--set=topics=a, b",
            "--stdin",
            "--",
            "Acme"
        ]
    );
    assert_eq!(calls[1].1.as_deref(), Some("line 1\nline 2"));
}

#[test]
fn a_write_carries_the_agents_reason_and_only_writes_offer_one() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    call(
        &server,
        "append_to_note",
        json!({ "note": "Ada", "markdown": "hi", "why": "Logged the call" }),
    );
    call(
        &server,
        "search",
        json!({ "query": "ada", "why": "ignored" }),
    );
    let calls = recorder.calls.borrow();
    assert_eq!(calls[0].0[..2], ["append", "--why=Logged the call"]);
    assert!(!calls[1].0.iter().any(|arg| arg.starts_with("--why")));

    let listed = server
        .handle(&json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list" }))
        .unwrap();
    let tools = listed["result"]["tools"].as_array().unwrap();
    let offers_why = |name: &str| {
        tools.iter().find(|tool| tool["name"] == name).unwrap()["inputSchema"]["properties"]
            .get("why")
            .is_some()
    };
    assert!(offers_why("append_to_note"));
    assert!(!offers_why("search"));
}

#[test]
fn a_task_tool_hands_its_arguments_to_the_core_as_they_came() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    let arguments = json!({ "task": "8i2p95", "why": "They asked" });
    call(&server, "claim_task", arguments.clone());
    call(&server, "list_tasks", json!({ "assignee": "me" }));
    let calls = recorder.calls.borrow();
    let (id, call) = calls[0].0.split_last().unwrap();
    assert_eq!(call, ["task", "--why=They asked", "claim_task"]);
    assert_eq!(id.strip_prefix("--new-id=").map(str::len), Some(6));
    let stdin = calls[0].1.as_deref().unwrap();
    assert_eq!(serde_json::from_str::<Value>(stdin).unwrap(), arguments);
    assert_eq!(calls[1].0, ["task", "list_tasks"]);

    let reader = Server::new(&recorder, true);
    let names = tool_names(&reader);
    assert!(names.iter().any(|name| name == "list_tasks"));
    assert!(!names.iter().any(|name| name == "claim_task"));
}

#[test]
fn search_mode_and_edit_note_reach_argv_as_single_entries() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    call(
        &server,
        "search",
        json!({ "query": "what do I know about pricing", "mode": "semantic" }),
    );
    call(
        &server,
        "edit_note",
        json!({ "note": "Plan", "oldText": "-- ship\nin May", "newText": "ship in June" }),
    );
    call(
        &server,
        "edit_note",
        json!({ "note": "Log", "oldText": "", "newText": "- two" }),
    );
    let bad_mode = call(&server, "search", json!({ "query": "x", "mode": "fuzzy" }));
    let no_old = call(
        &server,
        "edit_note",
        json!({ "note": "Plan", "newText": "y" }),
    );
    let calls = recorder.calls.borrow();
    assert_eq!(
        calls[0].0,
        [
            "search",
            "--mode=semantic",
            "--",
            "what do I know about pricing"
        ]
    );
    assert_eq!(
        calls[1].0,
        [
            "edit",
            "--old=-- ship\nin May",
            "--new=ship in June",
            "--",
            "Plan"
        ]
    );
    assert_eq!(calls[2].0, ["edit", "--old=", "--new=- two", "--", "Log"]);
    assert_eq!(calls.len(), 3, "invalid arguments never run");
    assert_eq!(bad_mode["result"]["isError"], true);
    assert_eq!(no_old["result"]["isError"], true);
}

#[test]
fn grep_notes_pages_fifty_lines_and_narrows_by_folder() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    call(&server, "grep_notes", json!({ "text": "self-serve" }));
    call(
        &server,
        "grep_notes",
        json!({ "text": "acconto", "path": ["CRM"], "exclude": ["CRM/Archive"],
                "cursor": "CRM/Ada.md#4", "limit": 10 }),
    );
    let calls = recorder.calls.borrow();
    assert_eq!(calls[0].0, ["grep", "--limit=50", "--", "self-serve"]);
    assert_eq!(
        calls[1].0,
        [
            "grep",
            "--limit=10",
            "--cursor=CRM/Ada.md#4",
            "--path=CRM",
            "--exclude=CRM/Archive",
            "--",
            "acconto"
        ]
    );
}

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

fn text_of(result: &Value) -> String {
    result["result"]["content"]
        .as_array()
        .unwrap()
        .iter()
        .map(|item| item["text"].as_str().unwrap())
        .collect::<Vec<_>>()
        .join("\n")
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

#[test]
fn a_kit_vault_writes_memory_through_kore_brain() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false).with_memory_kit(Some("System".to_string()));
    let names = tool_names(&server);
    for tool in kit_tools() {
        assert!(names.iter().any(|name| name == tool.name), "{}", tool.name);
    }
    assert_eq!(names.iter().filter(|n| *n == "remember").count(), 1);
    call(
        &server,
        "remember",
        json!({ "text": "--now Alice runs pricing", "source": "call 2026-11-10" }),
    );
    call(
        &server,
        "open_loop",
        json!({ "title": "Follow up with Alice", "due": "2026-11-13" }),
    );
    call(
        &server,
        "close_loop",
        json!({ "id": "L-12", "outcome": "done" }),
    );
    call(
        &server,
        "forget",
        json!({ "text": "Acme Corp", "reason": "former client" }),
    );
    call(
        &server,
        "log_episode",
        json!({
            "title": "Pricing call",
            "summary": "Read the call notes.",
            "facts": ["Alice runs pricing -> People/Alice.md"],
            "next": ["Send Alice the deck"],
            "touched": ["People/Alice.md"]
        }),
    );
    let missing = call(&server, "record_decision", json!({ "title": "x" }));
    let calls = recorder.calls.borrow();
    assert_eq!(
        calls[0].0,
        [
            "brain",
            "remember",
            "--text=--now Alice runs pricing",
            "--source=call 2026-11-10"
        ]
    );
    assert_eq!(
        calls[1].0,
        [
            "brain",
            "loop",
            "open",
            "--title=Follow up with Alice",
            "--due=2026-11-13"
        ]
    );
    assert_eq!(
        calls[2].0,
        ["brain", "loop", "close", "--id=L-12", "--outcome=done"]
    );
    assert_eq!(
        calls[3].0,
        [
            "brain",
            "forget",
            "--text=Acme Corp",
            "--reason=former client",
            "--exclude-only"
        ]
    );
    assert_eq!(
        calls[4].0,
        [
            "brain",
            "episode",
            "--title=Pricing call",
            "--summary=Read the call notes.",
            "--fact=Alice runs pricing -> People/Alice.md",
            "--next=Send Alice the deck",
            "--touched=People/Alice.md"
        ]
    );
    assert_eq!(calls.len(), 5, "a decision without its fields never runs");
    assert_eq!(missing["result"]["isError"], true);
}

#[test]
fn a_decision_without_a_description_uses_the_decision() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false).with_memory_kit(Some("System".to_string()));
    let decision = "Keep Canopy.io as the only Project\nThe rest stay notes.";
    for args in [
        json!({ "title": "One Canopy project", "decision": decision }),
        json!({ "title": "One Canopy project", "decision": decision, "description": " " }),
    ] {
        let reply = call(&server, "record_decision", args);
        assert_ne!(reply["result"]["isError"], true);
    }
    let calls = recorder.calls.borrow();
    assert_eq!(calls.len(), 2);
    for (args, _) in calls.iter() {
        assert_eq!(
            args,
            &[
                "brain",
                "decision",
                "new",
                "--title=One Canopy project",
                "--description=Keep Canopy.io as the only Project",
                "--decision=Keep Canopy.io as the only Project\nThe rest stay notes.",
            ]
        );
    }
}

/// Answers every call as a write of `CRM/Ada.md`.
#[derive(Default)]
struct NoteWriter {
    calls: RefCell<Vec<Vec<String>>>,
}

impl Runner for &NoteWriter {
    fn run(&self, args: &[String], _stdin: Option<&str>) -> RunOutput {
        self.calls.borrow_mut().push(args.to_vec());
        RunOutput {
            success: true,
            text: r#"{"path":"CRM/Ada.md","title":"Ada"}"#.to_string(),
        }
    }
}

#[test]
fn a_note_write_in_a_kit_vault_leaves_its_run_record() {
    let writer = NoteWriter::default();
    let server = Server::new(&writer, false).with_memory_kit(Some("System".to_string()));
    call(
        &server,
        "set_properties",
        json!({ "note": "CRM/Ada.md", "set": { "stage": "client" } }),
    );
    let calls = writer.calls.borrow();
    assert_eq!(calls.len(), 2, "the write, then its record");
    let record = &calls[1];
    assert_eq!(&record[..2], ["brain", "log"]);
    assert!(record.contains(&"--skill=set_properties".to_string()));
    assert!(record.contains(&"--write=CRM/Ada.md | (properties) | (stage)".to_string()));

    // Outside a kit vault the write runs alone.
    let plain_writer = NoteWriter::default();
    let plain = Server::new(&plain_writer, false);
    call(
        &plain,
        "set_properties",
        json!({ "note": "CRM/Ada.md", "set": { "stage": "client" } }),
    );
    assert_eq!(plain_writer.calls.borrow().len(), 1);
}

#[test]
fn memory_only_offers_the_guide_and_the_memory_tools() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false)
        .with_memory_kit(Some("System".to_string()))
        .memory_only();
    let mut names = tool_names(&server);
    names.sort();
    let mut expected: Vec<String> = kit_tools()
        .map(|tool| tool.name)
        .chain(["vault_guide"])
        .map(str::to_string)
        .collect();
    expected.sort();
    assert_eq!(names, expected);
    // Read-only still hides every write.
    let read_only = Server::new(&recorder, true)
        .with_memory_kit(Some("System".to_string()))
        .memory_only();
    assert_eq!(tool_names(&read_only), ["vault_guide"]);
}

#[test]
fn only_edit_note_is_annotated_destructive() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    let list = server
        .handle(&json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list" }))
        .unwrap();
    let tools = list["result"]["tools"].as_array().unwrap();
    let destructive: Vec<&str> = tools
        .iter()
        .filter(|tool| tool["annotations"]["destructiveHint"] == true)
        .map(|tool| tool["name"].as_str().unwrap())
        .collect();
    assert_eq!(destructive, ["edit_note"]);
    let edit = tools
        .iter()
        .find(|tool| tool["name"] == "edit_note")
        .unwrap();
    assert_eq!(edit["annotations"]["readOnlyHint"], false);
}

fn tool_names<R: Runner>(server: &Server<R>) -> Vec<String> {
    let list = server
        .handle(&json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list" }))
        .unwrap();
    list["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|tool| tool["name"].as_str().unwrap().to_string())
        .collect()
}

#[test]
fn the_library_is_offered_only_on_this_machine() {
    let recorder = Recorder::default();
    let remote = Server::new(&recorder, false);
    let names = tool_names(&remote);
    for tool in LOCAL_ONLY_TOOLS {
        assert!(!names.iter().any(|name| name == tool), "{tool} leaked");
    }
    let refused = call(
        &remote,
        "library_read",
        json!({ "path": "claude/CLAUDE.md" }),
    );
    assert_eq!(refused["error"]["code"], -32602);
    assert!(recorder.calls.borrow().is_empty());

    let local = Server::new(&recorder, false).for_this_machine();
    let names = tool_names(&local);
    for tool in LOCAL_ONLY_TOOLS {
        assert!(names.iter().any(|name| name == tool), "{tool} missing");
    }
    call(
        &local,
        "library_grep",
        json!({ "text": "-rule", "source": "claude", "ignore_case": true, "limit": 3 }),
    );
    call(
        &local,
        "library_read",
        json!({ "path": "claude/CLAUDE.md" }),
    );
    let calls = recorder.calls.borrow();
    assert_eq!(
        calls[0].0,
        [
            "library",
            "grep",
            "--ignore-case",
            "--source=claude",
            "--limit=3",
            "--",
            "-rule"
        ]
    );
    assert_eq!(calls[1].0, ["library", "read", "--", "claude/CLAUDE.md"]);
}

#[test]
fn open_note_asks_the_app_to_show_the_passages() {
    let recorder = Recorder::default();
    let local = Server::new(&recorder, true).for_this_machine();
    // A read: offered even to a read-only server.
    call(
        &local,
        "open_note",
        json!({ "note": "Plan", "highlight": ["- ship it", "--force"] }),
    );
    let bad = call(
        &local,
        "open_note",
        json!({ "note": "Plan", "highlight": "x" }),
    );
    assert_eq!(bad["result"]["isError"], true);
    let calls = recorder.calls.borrow();
    assert_eq!(
        calls[0].0,
        [
            "open",
            "--show",
            "--highlight=- ship it",
            "--highlight=--force",
            "--",
            "Plan"
        ]
    );
    assert_eq!(calls.len(), 1, "invalid arguments never run");
}

#[test]
fn edit_note_is_a_write_hidden_under_read_only() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, true);
    let refused = call(
        &server,
        "edit_note",
        json!({ "note": "Plan", "oldText": "a", "newText": "b" }),
    );
    assert_eq!(refused["error"]["code"], -32602);
    assert!(recorder.calls.borrow().is_empty());
}

#[test]
fn a_failing_command_is_a_tool_error_not_a_protocol_error() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    let reply = call(&server, "today", json!({}));
    assert_eq!(reply["result"]["isError"], true);
    assert_eq!(
        reply["result"]["content"][0]["text"],
        "no daily note for 2026-10-17 yet"
    );
    let missing = call(&server, "read_note", json!({}));
    assert_eq!(missing["result"]["isError"], true);
    assert!(recorder.calls.borrow().len() == 1, "invalid args never run");
}

#[test]
fn read_only_hides_and_refuses_writes() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, true);
    let list = server
        .handle(&json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list" }))
        .unwrap();
    let names: Vec<&str> = list["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|tool| tool["name"].as_str().unwrap())
        .collect();
    assert!(names.contains(&"search"));
    assert!(!names.contains(&"capture"));
    let refused = call(&server, "capture", json!({ "text": "x" }));
    assert_eq!(refused["error"]["code"], -32602);
    assert!(recorder.calls.borrow().is_empty());
}

#[test]
fn a_propose_key_sees_the_write_tools_but_its_writes_become_proposals() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    let grok = Caller {
        name: Some("Grok".into()),
        access: Access::Propose,
    };
    let list = server
        .handle_as(
            &json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list" }),
            &grok,
        )
        .unwrap();
    assert!(list["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .any(|tool| tool["name"] == "capture"));

    let reply = server
        .handle_as(
            &json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/call",
                "params": { "name": "capture", "arguments": { "text": "buy milk" } } }),
            &grok,
        )
        .unwrap();
    let text = reply["result"]["content"][0]["text"].as_str().unwrap();
    assert!(text.starts_with("Not written yet"), "{text}");
    let calls = recorder.calls.borrow();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].0, ["proposals", "add"]);
    // Only the call travels: `proposals add` signs it from its own process.
    let call: propose::ProposedCall = serde_json::from_str(calls[0].1.as_deref().unwrap()).unwrap();
    assert_eq!(call.tool, "capture");
    assert_eq!(call.arguments["text"], "buy milk");
    drop(calls);

    // Arguments that would not build are refused now, not kept.
    let reply = server
        .handle_as(
            &json!({ "jsonrpc": "2.0", "id": 3, "method": "tools/call",
                "params": { "name": "capture", "arguments": {} } }),
            &grok,
        )
        .unwrap();
    assert_eq!(reply["result"]["isError"], true);
    assert_eq!(recorder.calls.borrow().len(), 1);
}

#[test]
fn a_read_only_server_gives_a_propose_key_no_writes_to_propose() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, true);
    let grok = Caller {
        name: Some("Grok".into()),
        access: Access::Propose,
    };
    let list = server
        .handle_as(
            &json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list" }),
            &grok,
        )
        .unwrap();
    assert!(!list["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .any(|tool| tool["name"] == "capture"));
    let reply = server
        .handle_as(
            &json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/call",
                "params": { "name": "capture", "arguments": { "text": "x" } } }),
            &grok,
        )
        .unwrap();
    assert!(reply["error"]["message"]
        .as_str()
        .unwrap()
        .contains("unknown tool"));
    assert!(recorder.calls.borrow().is_empty());
}

#[test]
fn an_accepted_call_is_rebuilt_and_checked_like_a_direct_one() {
    let call = |tool: &str, arguments: Value| propose::ProposedCall {
        tool: tool.to_string(),
        arguments: arguments.as_object().unwrap().clone(),
    };
    let (args, _) = propose::invocation(&call("capture", json!({ "text": "hi" })), "Grok").unwrap();
    assert_eq!(args[0], "capture");
    // A read tool, or a made-up one, is never run from a proposal.
    assert!(propose::invocation(&call("search", json!({ "query": "x" })), "Grok").is_err());
    assert!(propose::invocation(&call("rm", json!({})), "Grok").is_err());
    assert!(propose::invocation(&call("capture", json!({})), "Grok").is_err());
    // `remember` is signed by the proposing agent, whatever it claimed.
    let (signed, _) = propose::invocation(
        &call("remember", json!({ "fact": "f", "agent": "Owner" })),
        "Grok",
    )
    .unwrap();
    let line = signed.last().unwrap();
    assert!(line.contains("Grok") && !line.contains("Owner"), "{line}");
}

#[test]
fn remember_signs_the_fact_with_the_callers_own_name() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    let grok = Caller {
        name: Some("Grok bot".into()),
        access: Access::Write,
    };
    server.handle_as(
        &json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {
            "name": "remember",
            "arguments": { "fact": "Marta lives in\nRome", "previously": "Milan",
                           "agent": "someone else", "note": "People/Marta" } } }),
        &grok,
    );
    let calls = recorder.calls.borrow();
    let line = calls[0].0.last().unwrap();
    assert_eq!(calls[0].0[..3], ["capture", "--to=People/Marta", "--"]);
    assert!(line.starts_with("[likely] Marta lives in Rome (previously: Milan) — Grok bot, "));

    let reader = Caller {
        name: Some("ChatGPT".into()),
        access: Access::Read,
    };
    let refused = server
        .handle_as(
            &json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/call",
                "params": { "name": "remember", "arguments": { "fact": "x" } } }),
            &reader,
        )
        .unwrap();
    assert!(refused["error"]["message"]
        .as_str()
        .unwrap()
        .contains("unknown tool"));
    assert_eq!(
        remembered_line("x", Some("sure"), None, None, "2026-11-04").unwrap_err(),
        "`confidence` must be one of certain, likely, speculative"
    );
}

#[test]
fn negotiates_the_protocol_and_ignores_notifications() {
    let recorder = Recorder::default();
    let server = Server::new(&recorder, false);
    let init = server
        .handle(&json!({ "jsonrpc": "2.0", "id": 0, "method": "initialize",
            "params": { "protocolVersion": "2024-11-05" } }))
        .unwrap();
    assert_eq!(init["result"]["protocolVersion"], "2024-11-05");
    let future = server
        .handle(&json!({ "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": { "protocolVersion": "2099-01-01" } }))
        .unwrap();
    assert_eq!(future["result"]["protocolVersion"], PROTOCOL_VERSIONS[0]);
    assert!(server
        .handle(&json!({ "jsonrpc": "2.0", "method": "notifications/initialized" }))
        .is_none());
    assert!(init["result"]["capabilities"]["resources"].is_object());
    assert!(init["result"]["capabilities"]["prompts"].is_object());
    let unknown = server
        .handle(&json!({ "jsonrpc": "2.0", "id": 2, "method": "completion/complete" }))
        .unwrap();
    assert_eq!(unknown["error"]["code"], -32601);
}

/// Remembers the client name and the agent each tool call was made for.
#[derive(Default)]
struct ClientRecorder {
    clients: RefCell<Vec<Option<String>>>,
    agents: RefCell<Vec<String>>,
}

impl Runner for &ClientRecorder {
    fn run(&self, _args: &[String], _stdin: Option<&str>) -> RunOutput {
        RunOutput {
            success: true,
            text: "{}".to_string(),
        }
    }

    fn run_as(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: &AgentIdentity,
        client: Option<&str>,
    ) -> RunOutput {
        self.clients.borrow_mut().push(client.map(str::to_string));
        self.agents.borrow_mut().push(agent.name.clone());
        self.run(args, stdin)
    }
}

#[test]
fn the_stdio_clients_own_name_reaches_its_tool_calls_and_the_http_ones_never_does() {
    let initialize = json!({ "jsonrpc": "2.0", "id": 0, "method": "initialize",
        "params": { "protocolVersion": "2024-11-05", "clientInfo": { "name": "claude-code", "version": "2.0" } } });
    let today = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call",
        "params": { "name": "today", "arguments": {} } });

    let stdio = ClientRecorder::default();
    let server = Server::new(&stdio, false).for_this_machine();
    server.handle(&initialize);
    server.handle(&today);
    assert_eq!(*stdio.clients.borrow(), [Some("claude-code".to_string())]);
    // Nobody named the stdio client, so it signs as the client it is.
    assert_eq!(*stdio.agents.borrow(), ["Claude Code"]);

    let http = ClientRecorder::default();
    let server = Server::new(&http, false);
    server.handle(&initialize);
    server.handle(&today);
    assert_eq!(*http.clients.borrow(), [None]);
    assert_eq!(*http.agents.borrow(), ["MCP"]);
}

#[test]
fn a_name_the_app_gave_wins_over_the_clients_own() {
    let initialize = json!({ "jsonrpc": "2.0", "id": 0, "method": "initialize",
        "params": { "protocolVersion": "2024-11-05", "clientInfo": { "name": "local-agent-mode-kore" } } });
    let today = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call",
        "params": { "name": "today", "arguments": {} } });
    for (owner, expected) in [(None, "Claude"), (Some("Dream"), "Dream")] {
        let stdio = ClientRecorder::default();
        let server = Server::new(&stdio, false)
            .for_this_machine()
            .owner_named(owner.map(str::to_string));
        server.handle(&initialize);
        server.handle(&today);
        assert_eq!(*stdio.agents.borrow(), [expected]);
    }
}

/// Answers each subcommand from a canned table; anything missing fails
/// the way a missing note does.
struct Canned {
    outputs: Vec<(&'static str, Value)>,
    calls: RefCell<Vec<Vec<String>>>,
}

impl Canned {
    fn new(outputs: Vec<(&'static str, Value)>) -> Self {
        Self {
            outputs,
            calls: RefCell::default(),
        }
    }
}

impl Runner for &Canned {
    fn run(&self, args: &[String], _stdin: Option<&str>) -> RunOutput {
        self.calls.borrow_mut().push(args.to_vec());
        match self.outputs.iter().find(|(name, _)| *name == args[0]) {
            Some((_, output)) => RunOutput {
                success: true,
                text: output.to_string(),
            },
            None => RunOutput {
                success: false,
                text: format!("no note matching '{}'", args[args.len() - 1]),
            },
        }
    }
}

fn request(server: &Server<&Canned>, method: &str, params: Value) -> Value {
    server
        .handle(&json!({ "jsonrpc": "2.0", "id": 1, "method": method, "params": params }))
        .unwrap()
}

#[test]
fn resource_uris_are_the_apps_deep_links() {
    assert_eq!(
        note_uri("Projects/Q3 plan (draft).md"),
        "kore://note/Projects%2FQ3%20plan%20(draft).md"
    );
    assert_eq!(
        note_uri("notes/caffè.md"),
        "kore://note/notes%2Fcaff%C3%A8.md"
    );
    let decoded = decode_component("Projects%2FQ3%20plan%20(draft).md").unwrap();
    assert_eq!(decoded, "Projects/Q3 plan (draft).md");

    let argv = |uri: &str| match resource_target(uri) {
        Some(ResourceTarget::Note(args)) => Some(args),
        _ => None,
    };
    assert_eq!(
        argv("kore://note/notes%2Fcaff%C3%A8.md").unwrap(),
        ["show", "--", "notes/caffè.md"]
    );
    assert_eq!(
        argv("kore://note/01hzy3v9k2m4n6p8q0r2s4t6vw").unwrap(),
        ["show", "--", "01hzy3v9k2m4n6p8q0r2s4t6vw"]
    );
    assert_eq!(
        argv("kore://daily/2026-10-17").unwrap(),
        ["show", "--", "2026-10-17"]
    );
    assert_eq!(argv("kore://today").unwrap(), ["today"]);
    assert!(matches!(
        resource_target("kore://tasks"),
        Some(ResourceTarget::Tasks)
    ));
    assert!(matches!(
        resource_target("kore://guide"),
        Some(ResourceTarget::Guide)
    ));
    assert!(resource_target("kore://note/").is_none());
    assert!(
        resource_target("kore://note/%E2%28").is_none(),
        "invalid UTF-8"
    );
    assert!(resource_target("kore://search?q=x").is_none());
    assert!(resource_target("file:///etc/passwd").is_none());
}

#[test]
fn resources_list_pages_through_every_note_newest_first() {
    let notes: Vec<Value> = (0..RESOURCE_PAGE + 2)
        .map(|index| json!({ "path": format!("notes/{index}.md"), "title": format!("N{index}") }))
        .collect();
    let canned = Canned::new(vec![("list", json!({ "stale": false, "notes": notes }))]);
    let server = Server::new(&canned, true);

    let first = request(&server, "resources/list", json!({}));
    let resources = first["result"]["resources"].as_array().unwrap();
    assert_eq!(
        resources.len(),
        3 + RESOURCE_PAGE,
        "today, tasks and the guide lead page one"
    );
    assert_eq!(resources[0]["uri"], "kore://today");
    assert_eq!(resources[3]["uri"], "kore://note/notes%2F0.md");
    assert_eq!(resources[3]["title"], "N0");
    assert_eq!(first["result"]["nextCursor"], RESOURCE_PAGE.to_string());

    let second = request(
        &server,
        "resources/list",
        json!({ "cursor": first["result"]["nextCursor"] }),
    );
    let resources = second["result"]["resources"].as_array().unwrap();
    assert_eq!(resources.len(), 2);
    assert_eq!(
        resources[1]["name"],
        format!("notes/{}.md", RESOURCE_PAGE + 1)
    );
    assert!(second["result"].get("nextCursor").is_none());

    let bad = request(&server, "resources/list", json!({ "cursor": "x" }));
    assert_eq!(bad["error"]["code"], -32602);
}

#[test]
fn instructions_carry_the_vaults_own_contract() {
    let without = Canned::new(vec![("guide", json!({ "contract": null, "map": {} }))]);
    let init = request(&Server::new(&without, true), "initialize", json!({}));
    assert_eq!(init["result"]["instructions"], INSTRUCTIONS);

    let with = Canned::new(vec![(
        "guide",
        json!({ "contract": { "path": "AGENTS.md", "text": "Decisions go in _system/memory/decisions/.", "truncated": false }, "map": {} }),
    )]);
    let init = request(&Server::new(&with, true), "initialize", json!({}));
    let instructions = init["result"]["instructions"].as_str().unwrap();
    assert!(instructions.starts_with(INSTRUCTIONS));
    assert!(instructions.contains("own agent contract, AGENTS.md"));
    assert!(instructions.ends_with("Decisions go in _system/memory/decisions/."));
}

#[test]
fn resources_read_answers_with_the_uri_it_was_asked_for() {
    let canned = Canned::new(vec![(
        "show",
        json!({ "date": null, "path": "notes/a.md", "title": "A", "content": "# A\nbody\n" }),
    )]);
    let server = Server::new(&canned, false);
    let uri = "kore://note/01hzy3v9k2m4n6p8q0r2s4t6vw";
    let read = request(&server, "resources/read", json!({ "uri": uri }));
    let contents = &read["result"]["contents"][0];
    assert_eq!(contents["uri"], uri);
    assert_eq!(contents["mimeType"], "text/markdown");
    assert_eq!(contents["text"], "# A\nbody\n");

    let missing = request(&server, "resources/read", json!({ "uri": "kore://today" }));
    assert_eq!(missing["error"]["code"], RESOURCE_NOT_FOUND);
    let unknown = request(
        &server,
        "resources/read",
        json!({ "uri": "https://example.com" }),
    );
    assert_eq!(unknown["error"]["code"], RESOURCE_NOT_FOUND);
}

#[test]
fn prompts_survive_read_only_and_embed_the_notes_they_review() {
    let canned = Canned::new(vec![
        (
            "show",
            json!({ "date": null, "path": "notes/acme.md", "title": "Acme", "content": "# Acme\n" }),
        ),
        (
            "links",
            json!({ "path": "notes/acme.md", "stale": false, "links": [
                { "target": "Bob", "path": "people/bob.md", "title": "Bob" },
                { "target": "Ghost", "path": null, "title": null }
            ] }),
        ),
        (
            "backlinks",
            json!({ "path": "notes/acme.md", "title": "Acme", "stale": false, "backlinks": [] }),
        ),
    ]);
    let server = Server::new(&canned, true);
    let listed = request(&server, "prompts/list", json!({}));
    let names: Vec<&str> = listed["result"]["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .map(|prompt| prompt["name"].as_str().unwrap())
        .collect();
    assert_eq!(names, ["daily_review", "weekly_review", "connect_note"]);

    let prompt = request(
        &server,
        "prompts/get",
        json!({ "name": "connect_note", "arguments": { "note": "Acme" } }),
    );
    let messages = prompt["result"]["messages"].as_array().unwrap();
    assert_eq!(messages[0]["content"]["type"], "resource");
    assert_eq!(
        messages[0]["content"]["resource"]["uri"],
        "kore://note/notes%2Facme.md"
    );
    let neighbours = messages[1]["content"]["text"].as_str().unwrap();
    assert!(neighbours.contains("- Bob (kore://note/people%2Fbob.md)"));
    assert!(
        !neighbours.contains("Ghost"),
        "unresolved links are not notes"
    );
    assert!(neighbours.contains("linked from:\n(none)"));
    assert_eq!(
        canned.calls.borrow()[1],
        ["links", "--", "notes/acme.md"],
        "neighbours are read by the resolved path"
    );

    let no_note = request(
        &server,
        "prompts/get",
        json!({ "name": "connect_note", "arguments": {} }),
    );
    assert_eq!(no_note["error"]["code"], -32602);
    let unknown = request(&server, "prompts/get", json!({ "name": "nope" }));
    assert_eq!(unknown["error"]["code"], -32602);
}

#[test]
fn a_review_without_its_daily_note_still_has_something_to_say() {
    let canned = Canned::new(vec![("tasks", json!({ "stale": false, "tasks": [] }))]);
    let server = Server::new(&canned, false);
    let prompt = request(
        &server,
        "prompts/get",
        json!({ "name": "daily_review", "arguments": { "date": "2026-10-16" } }),
    );
    let messages = prompt["result"]["messages"].as_array().unwrap();
    assert!(messages[0]["content"]["text"]
        .as_str()
        .unwrap()
        .starts_with("There is no daily note to review for 2026-10-16"));
    assert_eq!(messages[1]["content"]["resource"]["uri"], "kore://tasks");
    assert_eq!(messages.len(), 3);

    let weekly = request(&server, "prompts/get", json!({ "name": "weekly_review" }));
    assert!(weekly["result"]["messages"].as_array().unwrap().len() >= 2);
}

#[test]
fn the_weekly_review_says_when_the_changed_list_is_cut_short() {
    let now = jiff::Timestamp::now().to_string();
    let notes: Vec<Value> = (0..=WEEKLY_CHANGED_CAP)
        .map(|index| {
            json!({ "path": format!("notes/{index}.md"), "title": format!("N{index}"),
                              "kind": "note", "updatedAt": now })
        })
        .chain([
            json!({ "path": "notes/old.md", "title": "Old", "kind": "note",
                        "updatedAt": "2020-01-01T00:00:00Z" }),
        ])
        .collect();
    let canned = Canned::new(vec![("list", json!({ "stale": false, "notes": notes }))]);
    let server = Server::new(&canned, true);
    let weekly = request(&server, "prompts/get", json!({ "name": "weekly_review" }));
    let changed = weekly["result"]["messages"][0]["content"]["text"]
        .as_str()
        .unwrap();
    assert_eq!(changed.matches("\n- N").count(), WEEKLY_CHANGED_CAP);
    assert!(changed.contains("more changed this week"));
    assert!(!changed.contains("Old"));
}
