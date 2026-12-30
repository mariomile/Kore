//! A vault with a cyber-brain kit: its memory tools, and the run records of notes.

use super::*;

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
