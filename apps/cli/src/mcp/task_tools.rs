//! The shared task tools (`packages/core/src/tasks/task-tools.ts`), the same
//! ones Kore Cloud serves: one list for the user and all their agents. The
//! core owns their definitions and what they do; `kore task` runs them.

use std::sync::LazyLock;

use serde::Deserialize;
use serde_json::{Map, Value};

use super::tools::{Effect, Invocation, Tool};

/// Written by the core's `task-command.test.ts`, which fails when it is stale.
const CATALOG: &str = include_str!("task-tools.json");

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Definition {
    name: String,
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

pub(super) fn task_tools() -> impl Iterator<Item = Tool> {
    DEFINITIONS.iter().map(|definition| Tool {
        name: &definition.name,
        description: &definition.description,
        effect: if definition.writes {
            Effect::Add
        } else {
            Effect::Read
        },
        properties: definition.input_schema.properties.clone(),
        required: definition
            .input_schema
            .required
            .iter()
            .map(String::as_str)
            .collect(),
        build: invocation,
    })
}

/// Whether `name` is a task tool that only reads.
pub(crate) fn only_reads(name: &str) -> bool {
    DEFINITIONS
        .iter()
        .any(|definition| definition.name == name && !definition.writes)
}

/// `kore task <tool>` with the arguments as they came, on stdin: the core
/// checks them.
fn invocation(tool: &Tool, args: &Map<String, Value>) -> Result<Invocation, String> {
    let mut invocation = Invocation::new("task").positionals(&[tool.name.to_string()]);
    invocation.stdin = Some(Value::Object(args.clone()).to_string());
    Ok(invocation)
}
