//! `kore mcp` — the CLI as a Model Context Protocol server over stdio, so
//! any MCP client (Claude Desktop, Claude Code, Cursor, Codex…) can search,
//! read, and write a Kore graph as tools.
//!
//! Each tool is one existing subcommand run as a child process of this same
//! binary with `--graph <root> --json`, so the server inherits the CLI's
//! contracts unchanged: the `--json` shapes in `docs/cli.md`, the structural
//! writes, and the privacy rule (a `private: true` note is invisible here
//! exactly as it is to `kore show`). The server adds no reading or writing
//! logic of its own; it only maps tool arguments to argv. Values travel as
//! separate argv entries after `--`, never through a shell, so a query that
//! starts with `-` stays a query.
//!
//! Resources and prompts ride the same runner. Every note is a resource
//! addressed by the app's own deep link (`kore://note/<path>`), so a URI an
//! agent reads is one the user can click to open the note in Kore, and a link
//! copied from the app (`kore://note/<id>`, `kore://daily/<date>`) reads back
//! here. Prompts gather notes the same way and only ever ask the model to
//! read, so `--read-only` keeps all of them.
//!
//! Transport: newline-delimited JSON-RPC 2.0 on stdin/stdout (the MCP stdio
//! transport). stdout carries protocol messages only; nothing else is printed.

use crate::agent_identity::AgentIdentity;
use crate::agent_keys::Access;
use std::io::{self, BufRead, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::Mutex;

use serde_json::{json, Map, Value};

mod batch;
pub(crate) mod kit;
mod prompts;
mod receipt;
pub use batch::serve_session;
pub mod propose;
pub(crate) mod task_tools;
mod tools;
use kit::{is_kit_tool, kit_tools, KIT_INSTRUCTIONS};
use prompts::{prompt_definition, PROMPTS};
use tools::*;

/// Protocol revisions this server speaks, newest first. A client asking for
/// one of these gets it back; anything else gets the newest.
const PROTOCOL_VERSIONS: [&str; 3] = ["2025-06-18", "2025-03-26", "2024-11-05"];

const INSTRUCTIONS: &str = "Tools over the user's Kore notes: a local folder of \
Markdown files with [[wiki links]], #tags, frontmatter properties, tasks, and one \
daily note per day. A <note> argument accepts a YYYY-MM-DD date, a graph-relative \
path, a note id, a title, or an alias. Search first (it matches meaning as well as words, so ask in plain \
language), then read_note what you need: each note comes with the linked notes worth \
following next, under `follow`. Notes the user marked private are never \
returned. Writes are structural: they append, create, set one property, or replace one \
passage whose exact current text you pass (edit_note), so nothing overwrites a change \
you have not read. Every note is also a resource \
at kore://note/<path>, a link that opens it in the Kore app. Call vault_guide first: \
it returns the vault's own agent contract (its rules, including where memory and new \
notes go) and a map of its folders. The user and their agents share one task list, \
unless the contract names another place for tasks: look at list_tasks (assignee \"me\") when \
you start, claim_task before you work on one, update_task when you stop halfway or hand it \
over, complete_task with what came out of it, and create_task for anything left to do. \
To keep a durable fact for every agent that \
uses this vault, call remember: it signs the fact with your name and the date, and keeps \
the old value when a fact changes.";

/// Contract text inlined into `instructions` beyond this is left to
/// `vault_guide`: clients paste instructions into every session's context.
const INSTRUCTIONS_CONTRACT_MAX_CHARS: usize = 12_000;

/// `resources/list` page size. Notes come newest first, so the notes a user
/// is most likely to attach are on the first page.
const RESOURCE_PAGE: usize = 1000;

/// JSON-RPC error for a resource that does not resolve (or is private).
const RESOURCE_NOT_FOUND: i64 = -32002;

/// What one subcommand run produced.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RunOutput {
    pub success: bool,
    /// stdout on success, otherwise the error message from stderr.
    pub text: String,
}

/// Runs a `kore` subcommand. The process runner is the real one; tests
/// substitute a recorder.
pub trait Runner {
    /// `args` start at the subcommand name; `--graph` and `--json` are the
    /// runner's business. `stdin` is piped to the child when present.
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput;

    /// Run a tool call on behalf of `agent`, so a runner that records writes
    /// can sign them as that agent ([`Runner::run`] is the vault's owner).
    /// `client` is the MCP client the call came from (its `clientInfo.name`),
    /// for the live activity log. Runners that record nothing just run.
    fn run_as(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: &AgentIdentity,
        client: Option<&str>,
    ) -> RunOutput {
        let _ = (agent, client);
        self.run(args, stdin)
    }
}

/// Spawns this binary against one graph.
pub struct ProcessRunner {
    pub exe: PathBuf,
    pub graph: PathBuf,
    /// Whether a tool call's child records what its agent reads and writes.
    /// Off behind [`crate::vault_sync::VaultSync`], which signs the commit itself.
    pub records: bool,
}

impl Runner for ProcessRunner {
    fn run(&self, args: &[String], stdin: Option<&str>) -> RunOutput {
        self.spawn(args, stdin, None, None)
    }

    /// A tool call: the child records the notes it writes as this agent's,
    /// and what it reads and writes in the live activity log.
    fn run_as(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: &AgentIdentity,
        client: Option<&str>,
    ) -> RunOutput {
        self.spawn(args, stdin, Some(agent), client)
    }
}

impl ProcessRunner {
    fn spawn(
        &self,
        args: &[String],
        stdin: Option<&str>,
        agent: Option<&AgentIdentity>,
        client: Option<&str>,
    ) -> RunOutput {
        let mut command = Command::new(&self.exe);
        match client {
            Some(client) => command.env(crate::agent_activity::AGENT_CLIENT_ENV, client),
            None => command.env_remove(crate::agent_activity::AGENT_CLIENT_ENV),
        };
        match agent {
            Some(agent) => command
                .env(crate::write::AGENT_ENV, &agent.name)
                .env(crate::write::AGENT_EMAIL_ENV, &agent.email),
            None => command
                .env_remove(crate::write::AGENT_ENV)
                .env_remove(crate::write::AGENT_EMAIL_ENV),
        };
        if agent.is_some() && self.records {
            command.env(crate::write::AGENT_GRAPH_ENV, &self.graph);
        } else {
            command.env_remove(crate::write::AGENT_GRAPH_ENV);
        }
        command
            .arg("--graph")
            .arg(&self.graph)
            .arg("--json")
            .args(args)
            .stdin(if stdin.is_some() {
                Stdio::piped()
            } else {
                Stdio::null()
            })
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .env_remove("KORE_GRAPH");
        let mut child = match command.spawn() {
            Ok(child) => child,
            Err(err) => {
                return RunOutput {
                    success: false,
                    text: format!("could not run kore: {err}"),
                }
            }
        };
        if let (Some(input), Some(mut pipe)) = (stdin, child.stdin.take()) {
            // A write error surfaces as the child's own failure below.
            let _ = pipe.write_all(input.as_bytes());
        }
        match child.wait_with_output() {
            Ok(output) if output.status.success() => RunOutput {
                success: true,
                text: String::from_utf8_lossy(&output.stdout).into_owned(),
            },
            Ok(output) => {
                let message = String::from_utf8_lossy(&output.stderr);
                let message = message.trim().trim_start_matches("kore: ");
                RunOutput {
                    success: false,
                    text: if message.is_empty() {
                        format!("kore exited with {}", output.status)
                    } else {
                        message.to_string()
                    },
                }
            }
            Err(err) => RunOutput {
                success: false,
                text: format!("could not run kore: {err}"),
            },
        }
    }
}

pub(super) fn tool_text(text: String, is_error: bool) -> Value {
    json!({ "content": [{ "type": "text", "text": text }], "isError": is_error })
}

/// `encodeURIComponent`, so a URI built here is byte-for-byte the app's
/// `noteDeepLink` for the same path.
pub(crate) fn encode_component(value: &str) -> String {
    let mut encoded = String::with_capacity(value.len());
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || b"-_.!~*'()".contains(&byte) {
            encoded.push(byte as char);
        } else {
            encoded.push_str(&format!("%{byte:02X}"));
        }
    }
    encoded
}

pub(crate) fn decode_component(value: &str) -> Option<String> {
    let bytes = value.as_bytes();
    let mut decoded = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'%' {
            let hex = std::str::from_utf8(bytes.get(index + 1..index + 3)?).ok()?;
            decoded.push(u8::from_str_radix(hex, 16).ok()?);
            index += 3;
        } else {
            decoded.push(bytes[index]);
            index += 1;
        }
    }
    String::from_utf8(decoded).ok()
}

/// The deep link for a graph-relative path.
fn note_uri(path: &str) -> String {
    format!("kore://note/{}", encode_component(path))
}

/// What a `kore://` resource URI reads: argv for a subcommand whose `--json`
/// output is a note (`show`/`today`), or the open-tasks list.
enum ResourceTarget {
    Note(Vec<String>),
    Tasks,
    Guide,
}

fn resource_target(uri: &str) -> Option<ResourceTarget> {
    let rest = uri.strip_prefix("kore://")?;
    let rest = rest.split(['?', '#']).next().unwrap_or(rest);
    let show = |target: String| {
        (!target.trim().is_empty())
            .then(|| ResourceTarget::Note(vec!["show".into(), "--".into(), target]))
    };
    match rest.split_once('/') {
        None if rest == "today" => Some(ResourceTarget::Note(vec!["today".into()])),
        None if rest == "tasks" => Some(ResourceTarget::Tasks),
        None if rest == "guide" => Some(ResourceTarget::Guide),
        Some(("note", target)) => show(decode_component(target)?),
        Some(("daily", date)) => show(decode_component(date)?),
        _ => None,
    }
}

fn resource_templates() -> Value {
    json!([
        {
            "uriTemplate": "kore://note/{note}",
            "name": "note",
            "title": "Note",
            "description": "A note by graph-relative path, frontmatter id, title, or alias (URI-encoded). The same link opens the note in Kore.",
            "mimeType": "text/markdown"
        },
        {
            "uriTemplate": "kore://daily/{date}",
            "name": "daily",
            "title": "Daily note",
            "description": "The daily note for a YYYY-MM-DD date.",
            "mimeType": "text/markdown"
        }
    ])
}

/// Resources that are not a single note, listed ahead of the notes.
fn fixed_resources() -> Vec<Value> {
    vec![
        json!({
            "uri": "kore://today",
            "name": "today",
            "title": "Today",
            "description": "Today's daily note. Missing until something is written to it today.",
            "mimeType": "text/markdown"
        }),
        json!({
            "uri": "kore://tasks",
            "name": "tasks",
            "title": "Open tasks",
            "description": "Every open task with its note and due date.",
            "mimeType": "application/json"
        }),
        json!({
            "uri": "kore://guide",
            "name": "guide",
            "title": "Agent guide",
            "description": "The vault's agent contract (AGENTS.md) and a map of its folders: read before working in the vault.",
            "mimeType": "application/json"
        }),
    ]
}

pub(super) fn text_content(text: impl Into<String>) -> Value {
    json!({ "type": "text", "text": text.into() })
}

/// A `show`/`today` JSON object as resource contents. `uri` overrides the
/// path-derived link so a read answers with the URI it was asked for.
pub(super) fn note_resource(note: &Value, uri: Option<&str>) -> Value {
    let path = note["path"].as_str().unwrap_or_default();
    json!({
        "uri": uri.map(str::to_string).unwrap_or_else(|| note_uri(path)),
        "mimeType": "text/markdown",
        "text": note["content"].as_str().unwrap_or_default()
    })
}

/// Who is calling: a named agent (with its own write permission) or the
/// vault's owner, who is unnamed and may write whenever the server does.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Caller {
    /// The agent's name, signed onto what it remembers.
    pub name: Option<String>,
    /// What this caller may do with the tools that write.
    pub access: Access,
}

impl Caller {
    /// The owner: the stdio client, or the HTTP server's own secret.
    pub fn owner() -> Self {
        Self {
            name: None,
            access: Access::Write,
        }
    }
}

/// Tools that only make sense on this machine: reading folders outside the
/// vault (the Library, which holds the user's other agents' rules and
/// memory) and showing a note in the app. Only a server for this machine
/// offers them; the HTTP server never does, whoever calls.
const LOCAL_ONLY_TOOLS: &[&str] = &[
    // Shows a note in the app on this machine, which a remote caller is not at.
    "open_note",
    "library_sources",
    "library_files",
    "library_grep",
    "library_read",
];

/// The MCP request handler, independent of the transport.
pub struct Server<R: Runner> {
    runner: R,
    read_only: bool,
    local: bool,
    /// The kit's system folder, when the vault keeps memory with its kit.
    memory_kit: Option<String>,
    /// Offer only `vault_guide` and the memory tools (Kore's own chat, which
    /// reads the vault with its own file tools).
    memory_only: bool,
    /// Who the stdio client is, for signing its writes (`kore mcp --agent`).
    owner_name: Option<String>,
    /// The stdio client's own name from `initialize` (`clientInfo.name`),
    /// passed to the live activity log. Never kept for the HTTP server,
    /// whose callers are many and name themselves by key.
    client_name: Mutex<Option<String>>,
    /// Writes waiting for their one commit ([`batch`]), when the vault is a
    /// git repository and this server commits for itself.
    batch: Option<batch::Batch>,
}

impl<R: Runner> Server<R> {
    /// `read_only` hides and refuses every tool that writes. The server
    /// starts remote-safe: see [`Server::for_this_machine`].
    pub fn new(runner: R, read_only: bool) -> Self {
        Self {
            runner,
            read_only,
            local: false,
            memory_kit: None,
            memory_only: false,
            owner_name: None,
            client_name: Mutex::new(None),
            batch: None,
        }
    }

    /// Commit writes in batches, one commit each, when `root` is a git
    /// repository. Only for a server that is the vault's one committer for
    /// its session (stdio); `kore mcp --sync` commits every write itself.
    pub fn commit_in_batches(mut self, root: &std::path::Path) -> Self {
        self.batch = batch::Batch::for_repository(root);
        self
    }

    /// Serve the kit's memory tools in place of the plain `remember`.
    /// `system` is the kit's own folder (`paths.system`).
    pub fn with_memory_kit(mut self, system: Option<String>) -> Self {
        self.memory_kit = system;
        self
    }

    /// Offer only `vault_guide` and the memory tools.
    pub fn memory_only(mut self) -> Self {
        self.memory_only = true;
        self
    }

    /// Sign the unnamed owner's writes as `name` (the app names its chat).
    pub fn owner_named(mut self, name: Option<String>) -> Self {
        self.owner_name = name.filter(|name| !name.trim().is_empty());
        self
    }

    /// Also offer the tools that read outside the vault (`LOCAL_ONLY_TOOLS`).
    /// Only for the stdio transport, whose client runs on this machine.
    pub fn for_this_machine(mut self) -> Self {
        self.local = true;
        self
    }

    fn available(&self, caller: &Caller) -> Vec<Tool> {
        let writes = !self.read_only && caller.access.sees_writes();
        let mut all = tools();
        if self.memory_kit.is_some() {
            all.retain(|tool| tool.name != "remember");
            all.extend(kit_tools());
        }
        if self.batch.is_some() {
            all.push(batch::commit_tool());
        }
        all.into_iter()
            .filter(|tool| tool.effect == Effect::Read || writes)
            .filter(|tool| self.local || !LOCAL_ONLY_TOOLS.contains(&tool.name))
            .filter(|tool| {
                !self.memory_only
                    || tool.name == "vault_guide"
                    || tool.name == batch::COMMIT_TOOL
                    || is_kit_tool(tool.name)
            })
            .collect()
    }

    /// Answer one transport payload as the owner.
    pub fn handle_payload(&self, payload: &[u8]) -> Option<Value> {
        self.handle_payload_as(payload, &Caller::owner())
    }

    /// Answer one transport payload: a JSON-RPC message or a batch. `None`
    /// when nothing needs a reply (only notifications). Both transports
    /// funnel through here.
    pub fn handle_payload_as(&self, payload: &[u8], caller: &Caller) -> Option<Value> {
        match serde_json::from_slice::<Value>(payload) {
            Ok(Value::Array(batch)) => {
                let replies: Vec<Value> = batch
                    .iter()
                    .filter_map(|message| self.handle_as(message, caller))
                    .collect();
                (!replies.is_empty()).then_some(Value::Array(replies))
            }
            Ok(message) => self.handle_as(&message, caller),
            Err(_) => Some(error_response(Value::Null, -32700, "parse error")),
        }
    }

    /// Answer one JSON-RPC message as the owner.
    pub fn handle(&self, message: &Value) -> Option<Value> {
        self.handle_as(message, &Caller::owner())
    }

    /// Answer one JSON-RPC message. Notifications (no `id`) get `None`.
    pub fn handle_as(&self, message: &Value, caller: &Caller) -> Option<Value> {
        let id = message.get("id").cloned()?;
        let method = message.get("method").and_then(Value::as_str);
        let Some(method) = method else {
            return Some(error_response(id, -32600, "invalid request"));
        };
        let params = message.get("params").cloned().unwrap_or(Value::Null);
        let result = match method {
            "initialize" => Ok(self.initialize(&params)),
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({
                "tools": self.available(caller).iter().map(tool_definition).collect::<Vec<_>>()
            })),
            "tools/call" => self.call(&params, caller),
            "resources/list" => self.list_resources(&params),
            "resources/templates/list" => Ok(json!({ "resourceTemplates": resource_templates() })),
            "resources/read" => self.read_resource(&params),
            "prompts/list" => Ok(json!({
                "prompts": PROMPTS.iter().map(prompt_definition).collect::<Vec<_>>()
            })),
            "prompts/get" => self.get_prompt(&params),
            _ => Err((-32601, format!("method not found: {method}"))),
        };
        Some(match result {
            Ok(result) => json!({ "jsonrpc": "2.0", "id": id, "result": result }),
            Err((code, message)) => error_response(id, code, &message),
        })
    }

    fn initialize(&self, params: &Value) -> Value {
        if self.local {
            let client = params
                .pointer("/clientInfo/name")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|name| !name.is_empty())
                .map(|name| name.chars().take(64).collect::<String>());
            if let Ok(mut slot) = self.client_name.lock() {
                *slot = client;
            }
        }
        let requested = params.get("protocolVersion").and_then(Value::as_str);
        let version = requested
            .filter(|version| PROTOCOL_VERSIONS.contains(version))
            .unwrap_or(PROTOCOL_VERSIONS[0]);
        json!({
            "protocolVersion": version,
            "capabilities": {
                "tools": { "listChanged": false },
                "resources": { "subscribe": false, "listChanged": false },
                "prompts": { "listChanged": false }
            },
            "serverInfo": { "name": "kore", "title": "Kore", "version": env!("CARGO_PKG_VERSION") },
            "instructions": self.instructions()
        })
    }

    /// The fixed instructions plus the vault's own contract, so a client
    /// that injects server instructions starts every session already under
    /// the vault's rules — the same text an agent reading the git repo finds
    /// in AGENTS.md.
    fn instructions(&self) -> String {
        let base = self.base_instructions();
        if self.memory_kit.is_some() {
            format!("{base}\n\n{KIT_INSTRUCTIONS}")
        } else {
            base
        }
    }

    fn base_instructions(&self) -> String {
        let Some(contract) = self
            .run_json(&["guide".to_string()])
            .ok()
            .and_then(|guide| guide.get("contract").cloned())
            .filter(|contract| contract.is_object())
        else {
            return INSTRUCTIONS.to_string();
        };
        let path = contract["path"].as_str().unwrap_or("AGENTS.md");
        let text = contract["text"].as_str().unwrap_or_default();
        let mut instructions = format!(
            "{INSTRUCTIONS}\n\nThis vault has its own agent contract, {path}: the user's standing rules for every agent working in it. Follow it over these defaults wherever they differ.\n\n"
        );
        if text.chars().count() > INSTRUCTIONS_CONTRACT_MAX_CHARS
            || contract["truncated"].as_bool() == Some(true)
        {
            instructions.extend(text.chars().take(INSTRUCTIONS_CONTRACT_MAX_CHARS));
            instructions.push_str(&format!(
                "\n\n[contract cut here: call vault_guide or read {path} for the rest]"
            ));
        } else {
            instructions.push_str(text);
        }
        instructions
    }

    fn call(&self, params: &Value, caller: &Caller) -> Result<Value, (i64, String)> {
        let name = params
            .get("name")
            .and_then(Value::as_str)
            .ok_or((-32602, "missing tool name".to_string()))?;
        let empty = Map::new();
        let args = match params.get("arguments") {
            None | Some(Value::Null) => &empty,
            Some(Value::Object(args)) => args,
            Some(_) => return Err((-32602, "arguments must be an object".to_string())),
        };
        let tool = self
            .available(caller)
            .into_iter()
            .find(|tool| tool.name == name)
            .ok_or((-32602, format!("unknown tool: {name}")))?;
        if let (batch::COMMIT_TOOL, Some(batch)) = (tool.name, &self.batch) {
            return Ok(batch.commit_tool_call(args));
        }
        // The unnamed owner signs with `--agent` when the app named it; a
        // local client nobody named signs as the client it came through, so
        // a scheduled Claude run reads "Claude" in the history, not "MCP".
        let client = self.client_name.lock().ok().and_then(|slot| slot.clone());
        let caller_name = caller
            .name
            .clone()
            .or_else(|| self.owner_name.clone())
            .or_else(|| client.as_deref().and_then(AgentIdentity::client_name));
        let invocation = match invocation_for(&tool, args, caller_name.as_deref()) {
            Ok(invocation) => invocation,
            Err(message) => return Ok(tool_text(message, true)),
        };
        let agent = AgentIdentity::for_caller(caller_name.as_deref());
        if caller.access == Access::Propose && tool.effect != Effect::Read {
            return Ok(self.propose(&agent, &tool, args));
        }
        let run = |invocation: &Invocation| {
            let run_one = |invocation: &Invocation| {
                self.runner.run_as(
                    &invocation.args,
                    invocation.stdin.as_deref(),
                    &agent,
                    client.as_deref(),
                )
            };
            let output = run_one(invocation);
            // A failed record never fails the write, which is already on disk.
            if let Some(log) =
                receipt::for_write(self.memory_kit.as_deref(), tool.name, args, &output)
            {
                run_one(&log);
            }
            tool_text(output.text, !output.success)
        };
        Ok(
            match self.batch.as_ref().filter(|_| tool.effect != Effect::Read) {
                Some(batch) => batch.run_write(tool.name, &agent, invocation, run),
                None => run(&invocation),
            },
        )
    }

    /// Run a subcommand and parse its `--json` output; a failure carries the
    /// CLI's own message.
    pub(super) fn run_json(&self, args: &[String]) -> Result<Value, String> {
        let output = self.runner.run(args, None);
        if !output.success {
            return Err(output.text);
        }
        serde_json::from_str(&output.text)
            .map_err(|err| format!("unexpected output from kore {}: {err}", args[0]))
    }

    fn list_resources(&self, params: &Value) -> Result<Value, (i64, String)> {
        let offset = match params.get("cursor") {
            None | Some(Value::Null) => 0,
            Some(cursor) => cursor
                .as_str()
                .and_then(|cursor| cursor.parse::<usize>().ok())
                .ok_or((-32602, "invalid cursor".to_string()))?,
        };
        // One extra row tells whether another page follows.
        let limit = offset + RESOURCE_PAGE + 1;
        // Without an index (the app never opened this graph) there is no note
        // list; the fixed resources and the templates still work, so a client
        // connecting gets those rather than an error.
        let notes = self
            .run_json(&["list".to_string(), format!("--limit={limit}")])
            .ok()
            .and_then(|listed| listed["notes"].as_array().cloned())
            .unwrap_or_default();
        let mut resources = if offset == 0 {
            fixed_resources()
        } else {
            Vec::new()
        };
        resources.extend(
            notes
                .iter()
                .skip(offset)
                .take(RESOURCE_PAGE)
                .filter_map(|note| {
                    let path = note["path"].as_str()?;
                    Some(json!({
                        "uri": note_uri(path),
                        "name": path,
                        "title": note["title"].as_str().unwrap_or(path),
                        "mimeType": "text/markdown"
                    }))
                }),
        );
        let mut result = json!({ "resources": resources });
        if notes.len() > offset + RESOURCE_PAGE {
            result["nextCursor"] = json!((offset + RESOURCE_PAGE).to_string());
        }
        Ok(result)
    }

    fn read_resource(&self, params: &Value) -> Result<Value, (i64, String)> {
        let uri = params
            .get("uri")
            .and_then(Value::as_str)
            .ok_or((-32602, "missing resource uri".to_string()))?;
        let target =
            resource_target(uri).ok_or((RESOURCE_NOT_FOUND, format!("unknown resource: {uri}")))?;
        let contents = match target {
            ResourceTarget::Note(args) => {
                let note = self
                    .run_json(&args)
                    .map_err(|message| (RESOURCE_NOT_FOUND, message))?;
                note_resource(&note, Some(uri))
            }
            ResourceTarget::Tasks | ResourceTarget::Guide => {
                let command = if matches!(target, ResourceTarget::Tasks) {
                    "tasks"
                } else {
                    "guide"
                };
                let output = self.runner.run(&[command.to_string()], None);
                if !output.success {
                    return Err((RESOURCE_NOT_FOUND, output.text));
                }
                json!({ "uri": uri, "mimeType": "application/json", "text": output.text })
            }
        };
        Ok(json!({ "contents": [contents] }))
    }
}

fn error_response(id: Value, code: i64, message: &str) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "error": { "code": code, "message": message } })
}

/// Serve newline-delimited JSON-RPC until `input` closes.
pub fn serve<R: Runner>(
    server: &Server<R>,
    input: impl BufRead,
    mut output: impl Write,
) -> io::Result<()> {
    for line in input.lines() {
        let line = line?;
        if line.trim().is_empty() {
            continue;
        }
        if let Some(response) = server.handle_payload(line.as_bytes()) {
            writeln!(output, "{response}")?;
            output.flush()?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests;
