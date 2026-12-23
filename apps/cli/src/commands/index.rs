//! `kore index` — build or refresh the search index without the app: run
//! the bundled core on [`crate::engine`] and serve its native
//! commands with [`crate::indexer::Host`].

use std::path::Path;
use std::time::Instant;

use serde_json::json;

use crate::commands::output::print_json;
use crate::commands::script::run_core;
use crate::commands::warn;
use crate::embed;
use crate::error::CliError;
use crate::indexer::Host;

/// Run one headless index pass over `root` and print what it wrote. With
/// `embed`, the pass also refreshes the semantic vectors when the model is here.
pub fn run(root: &Path, json: bool, rebuild: bool, embed: bool) -> Result<(), CliError> {
    let mut host = Host::open(root)?;
    if embed {
        match embed::locate_model() {
            Some(model) => host = host.with_model(model),
            None => warn("semantic vectors left as they are: the embedding model isn't on this machine (kore model --download fetches it)"),
        }
    }
    let started = Instant::now();
    let args: &[&str] = if rebuild {
        &["index", "--rebuild"]
    } else {
        &["index"]
    };
    let code = run_core(args, |command, args| host.reply(command, args))?;
    let elapsed_ms = started.elapsed().as_millis() as u64;
    let stats = host.stats();
    match code {
        0 => {}
        2 => {
            warn("some notes could not be indexed (named above); the rest of the index is current")
        }
        _ => {
            return Err(CliError::runtime(
                "the indexer failed; the index keeps what it had written",
            ))
        }
    }
    if json {
        return print_json(&json!({
            "notes": stats.notes,
            "written": stats.written,
            "removed": stats.removed,
            "moved": stats.moved,
            "embedded": stats.embedded,
            "elapsedMs": elapsed_ms,
        }));
    }
    println!(
        "Indexed {} notes in {:.1}s: {} written, {} removed, {} moved, {} embedded.",
        stats.notes,
        elapsed_ms as f64 / 1000.0,
        stats.written,
        stats.removed,
        stats.moved,
        stats.embedded
    );
    Ok(())
}
