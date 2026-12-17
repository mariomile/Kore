//! Who an agent's write is attributed to (Plan 33, A1). The one rule for the
//! name, commit address and trailer an agent's commits carry: the CLI's
//! always-on host signs its commits with it, `kore mcp` resolves it into the
//! journal the app commits from, and the app resolves it for the agents whose
//! writes arrive through Kore Cloud.

use serde::{Deserialize, Serialize};

/// Trailer naming the agent on its commits, read by the app's activity log.
pub const TRAILER: &str = "Kore-Agent";

/// Trailer carrying the reason the agent gave for a write, when it gave one.
pub const WHY_TRAILER: &str = "Kore-Why";

/// Domain of the address an agent's commits carry.
const EMAIL_DOMAIN: &str = "agents.kore";

/// The agent behind a tool call from a caller without its own key (the
/// local stdio client, or the HTTP server's own secret).
pub const UNNAMED: &str = "MCP";

/// MCP clients whose own name is not how people know them (the app's
/// `agentDisplayName` reads the same table for older activity lines).
const CLIENT_NAMES: &[(&str, &str)] = &[
    ("claude-code", "Claude Code"),
    ("claude-ai", "Claude"),
    ("codex", "Codex"),
    ("codex-mcp-client", "Codex"),
    ("cursor", "Cursor"),
    ("cursor-vscode", "Cursor"),
    ("gemini-cli", "Gemini CLI"),
    ("windsurf", "Windsurf"),
    ("zed", "Zed"),
];

/// Prefix of the client name Claude's desktop app uses in its local agent
/// mode, followed by the server's own label (`local-agent-mode-kore`).
const LOCAL_AGENT_MODE: &str = "local-agent-mode";

/// An agent as a git author.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AgentIdentity {
    pub name: String,
    pub email: String,
}

impl AgentIdentity {
    /// The agent behind an MCP caller. A caller without a usable name is the
    /// generic [`UNNAMED`] agent, never the vault's owner.
    pub fn for_caller(name: Option<&str>) -> Self {
        let name = name
            .map(display_name)
            .filter(|name| !name.is_empty())
            .unwrap_or_else(|| UNNAMED.to_string());
        let email = format!("{}@{EMAIL_DOMAIN}", slug(&name));
        Self { name, email }
    }

    /// The agent behind a local MCP client that did not name itself, known
    /// by the client it came through (`clientInfo.name`): `claude-code` is
    /// Claude Code, Claude's desktop agent mode (`local-agent-mode-…`) is
    /// Claude. `None` when the client gave no usable name either.
    pub fn client_name(client: &str) -> Option<String> {
        let key = display_name(client).to_lowercase();
        if key.is_empty() {
            return None;
        }
        if key.starts_with(LOCAL_AGENT_MODE) {
            return Some("Claude".to_string());
        }
        let known = CLIENT_NAMES
            .iter()
            .find(|(client, _)| *client == key)
            .map(|(_, name)| (*name).to_string());
        Some(known.unwrap_or_else(|| {
            key.split(|ch: char| ch == '-' || ch == '_' || ch.is_whitespace())
                .filter(|word| !word.is_empty())
                .map(|word| {
                    let mut chars = word.chars();
                    chars.next().map_or_else(String::new, |first| {
                        first.to_uppercase().chain(chars).collect()
                    })
                })
                .collect::<Vec<_>>()
                .join(" ")
        }))
    }

    /// The `Kore-Agent: <name>` line closing the agent's commit messages.
    pub fn trailer(&self) -> String {
        format!("{TRAILER}: {}", self.name)
    }
}

/// One line, none of the characters git reserves for the address.
fn display_name(agent: &str) -> String {
    agent
        .chars()
        .map(|ch| {
            if ch.is_control() || "<>".contains(ch) {
                ' '
            } else {
                ch
            }
        })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

/// Lowercase ASCII letters, digits and dashes.
fn slug(name: &str) -> String {
    let slug = name
        .to_lowercase()
        .chars()
        .map(|ch| if ch.is_ascii_alphanumeric() { ch } else { '-' })
        .collect::<String>()
        .split('-')
        .filter(|part| !part.is_empty())
        .collect::<Vec<_>>()
        .join("-");
    if slug.is_empty() {
        "agent".to_string()
    } else {
        slug
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_cleaned_and_an_unnamed_caller_is_the_mcp_agent() {
        let grok = AgentIdentity::for_caller(Some("  Grok <bot>\n"));
        assert_eq!(grok.name, "Grok bot");
        assert_eq!(grok.email, "grok-bot@agents.kore");
        assert_eq!(grok.trailer(), "Kore-Agent: Grok bot");
        for unnamed in [None, Some(""), Some(" <> ")] {
            let identity = AgentIdentity::for_caller(unnamed);
            assert_eq!(identity.name, "MCP");
            assert_eq!(identity.email, "mcp@agents.kore");
        }
        assert_eq!(
            AgentIdentity::for_caller(Some("Ünïcode")).email,
            "n-code@agents.kore"
        );
    }

    #[test]
    fn an_unnamed_client_is_known_by_the_client_it_came_through() {
        let name = |client| AgentIdentity::client_name(client);
        assert_eq!(name("local-agent-mode-kore").as_deref(), Some("Claude"));
        assert_eq!(name("claude-code").as_deref(), Some("Claude Code"));
        assert_eq!(name(" Codex ").as_deref(), Some("Codex"));
        assert_eq!(name("my_own-bot").as_deref(), Some("My Own Bot"));
        assert_eq!(name(" <> "), None);
    }
}
