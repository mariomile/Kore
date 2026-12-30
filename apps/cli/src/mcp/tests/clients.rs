//! The protocol, and who the caller is.

use super::*;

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
