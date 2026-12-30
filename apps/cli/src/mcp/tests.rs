//! The MCP server's messages, driven by a recording runner.

use super::prompts::WEEKLY_CHANGED_CAP;
use super::*;
use std::cell::RefCell;

mod arguments;
mod clients;
mod memory;
mod permissions;
mod resources;
mod sessions;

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

fn text_of(result: &Value) -> String {
    result["result"]["content"]
        .as_array()
        .unwrap()
        .iter()
        .map(|item| item["text"].as_str().unwrap())
        .collect::<Vec<_>>()
        .join("\n")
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
