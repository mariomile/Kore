//! Who an agent's write is attributed to: the rule lives in
//! `kore-note-policy`, shared with the app, which signs the commits of
//! agents that wrote through Kore Cloud the same way.

pub use kore_note_policy::agent_identity::*;
