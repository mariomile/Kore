//! How a tool's arguments reach the CLI.

use super::*;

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
