//! The shared task tools (`packages/core/src/tasks/task-tools.ts`), the same
//! ones Kore Cloud serves: one list for the user and all their agents. The
//! core owns their definitions and what they do; `kore task` runs them.

use std::sync::LazyLock;

use serde::Deserialize;
use serde_json::{Map, Value};

use super::tools::{BuildInvocation, Effect, Invocation, Tool};

/// Written by the core's `task-command.test.ts`, which fails when it is stale.
const CATALOG: &str = include_str!("task-tools.gen.json");

/// A tool as the core defines it, in a catalog one of its tests writes.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Definition {
    pub(super) name: String,
    description: String,
    input_schema: InputSchema,
    writes: bool,
}

#[derive(Deserialize)]
struct InputSchema {
    properties: Value,
    #[serde(default)]
    required: Vec<String>,
}

static DEFINITIONS: LazyLock<Vec<Definition>> =
    LazyLock::new(|| serde_json::from_str(CATALOG).expect("the task tool catalog is valid"));

impl Definition {
    /// The tool to serve, which runs what `build` makes of a call.
    pub(super) fn tool(&'static self, build: BuildInvocation) -> Tool {
        let required = self.input_schema.required.iter();
        Tool {
            name: &self.name,
            description: &self.description,
            effect: if self.writes {
                Effect::Add
            } else {
                Effect::Read
            },
            properties: self.input_schema.properties.clone(),
            required: required.map(String::as_str).collect(),
            build,
        }
    }
}

pub(super) fn task_tools() -> impl Iterator<Item = Tool> {
    DEFINITIONS
        .iter()
        .map(|definition| definition.tool(invocation))
}

/// Whether `name` is a task tool that only reads.
pub(crate) fn only_reads(name: &str) -> bool {
    DEFINITIONS
        .iter()
        .any(|definition| definition.name == name && !definition.writes)
}

/// `kore task <tool>` with the arguments as they came, on stdin: the core
/// checks them. The id of a task it names is chosen here, so that the synced
/// host can run the call again and later calls still find the task.
fn invocation(tool: &Tool, args: &Map<String, Value>) -> Result<Invocation, String> {
    let mut invocation = Invocation::new("task").subcommand(tool.name);
    if tool.effect != Effect::Read {
        invocation = invocation.option("new-id", Some(new_block_id()));
    }
    invocation.stdin = Some(Value::Object(args.clone()).to_string());
    Ok(invocation)
}

/// A block id as the core's `newBlockId` makes them.
fn new_block_id() -> String {
    const ALPHABET: &[u8] = b"abcdefghijklmnopqrstuvwxyz0123456789";
    let mut random = [0u8; 6];
    getrandom::fill(&mut random).expect("the OS random number generator is unavailable");
    random
        .iter()
        .map(|byte| char::from(ALPHABET[usize::from(*byte) % ALPHABET.len()]))
        .collect()
}
