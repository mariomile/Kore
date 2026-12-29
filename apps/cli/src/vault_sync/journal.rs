//! The host's journal: the operations not yet known to be on the remote.

use std::fs;
use std::io::Write;
use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use super::git::Commit;
use crate::agent_identity::AgentIdentity;
use crate::error::CliError;

/// One agent write, as the CLI ran it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Operation {
    /// Names the write in its commit. Empty in a journal an older host left.
    #[serde(default)]
    pub id: String,
    pub args: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub stdin: Option<String>,
    /// The agent that asked for the write; `None` is the owner.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub agent: Option<AgentIdentity>,
}

impl Operation {
    /// Whether `commit` is this operation's. One an older host made names no
    /// operation, so there is only its subject to go by.
    pub(super) fn is_in(&self, commit: &Commit) -> bool {
        if commit.operations.is_empty() {
            commit.subject == self.subject()
        } else {
            commit.operations.split(',').any(|id| id == self.id)
        }
    }

    /// The commit subject.
    pub(super) fn subject(&self) -> String {
        format!("kore: {} (via MCP)", self.summary())
    }

    /// The subcommand and its first arguments, never the stdin body.
    pub(super) fn summary(&self) -> String {
        let mut words: Vec<&str> = self.args.iter().map(String::as_str).collect();
        words.retain(|word| *word != "--");
        let mut text = words.join(" ");
        if text.chars().count() > 72 {
            text = text.chars().take(71).collect::<String>() + "…";
        }
        text.replace('\n', " ")
    }
}

/// A new operation's id.
pub(super) fn new_id() -> String {
    let mut random = [0u8; 8];
    getrandom::fill(&mut random).expect("the OS random number generator is unavailable");
    random.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// The operations to run again should the host's commits not reach the
/// remote. It is the source of truth after a crash: an operation leaves it
/// only once its push succeeded, or once a replay refused it.
pub(super) struct Journal {
    path: PathBuf,
    pub(super) operations: Vec<Operation>,
}

impl Journal {
    pub(super) fn load(path: PathBuf) -> Result<Self, CliError> {
        let operations = match fs::read_to_string(&path) {
            Ok(text) => text
                .lines()
                .filter(|line| !line.trim().is_empty())
                .map(serde_json::from_str)
                .collect::<Result<_, _>>()
                .map_err(|err| {
                    CliError::runtime(format!("unreadable sync journal {}: {err}", path.display()))
                })?,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Vec::new(),
            Err(err) => return Err(err.into()),
        };
        Ok(Self { path, operations })
    }

    pub(super) fn save(&self) -> Result<(), CliError> {
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent)?;
        }
        let temporary = self.path.with_extension("jsonl.tmp");
        let mut file = fs::File::create(&temporary)?;
        for operation in &self.operations {
            let line = serde_json::to_string(operation)
                .map_err(|err| CliError::runtime(err.to_string()))?;
            writeln!(file, "{line}")?;
        }
        file.sync_all()?;
        fs::rename(&temporary, &self.path)?;
        Ok(())
    }

    /// Everything in it is on the remote.
    pub(super) fn clear(&mut self) -> Result<(), CliError> {
        if self.operations.is_empty() {
            return Ok(());
        }
        self.operations.clear();
        self.save()
    }
}
