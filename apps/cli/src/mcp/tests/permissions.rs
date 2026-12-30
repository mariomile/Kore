//! Which tools a key sees, and what it may do with them.

use super::*;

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
