//! `kore index` — build or refresh the search index without the app: spawn
//! the bundled core indexer under Node and serve its native commands with
//! [`crate::indexer::Host`].

use std::io::BufReader;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Instant;

use serde_json::json;

use crate::commands::output::print_json;
use crate::commands::warn;
use crate::embed::{self, Embedder};
use crate::error::CliError;
use crate::indexer::{serve, Host, INDEXER_SCRIPT};

fn indexer_script() -> Result<PathBuf, CliError> {
    if let Some(path) = std::env::var_os("KORE_INDEXER").filter(|path| !path.is_empty()) {
        return Ok(PathBuf::from(path));
    }
    let exe = std::env::current_exe()?;
    if let Some(found) = bundled_script(&exe) {
        return Ok(found);
    }
    Err(CliError::runtime(format!(
        "{INDEXER_SCRIPT} not found next to {}; set KORE_INDEXER to its path \
         (build it with `pnpm --filter @kore/core build:indexer`)",
        exe.display()
    )))
}

/// The script shipped with the `kore` at `exe`: beside it, or in the app
/// bundle's `Contents/Resources` when `exe` sits in `Contents/MacOS` (Kore
/// Native for Mac, where only code belongs beside the executable).
fn bundled_script(exe: &Path) -> Option<PathBuf> {
    let beside = exe.with_file_name(INDEXER_SCRIPT);
    let resources = exe
        .parent()
        .filter(|dir| dir.ends_with("Contents/MacOS"))
        .and_then(Path::parent)
        .map(|contents| contents.join("Resources").join(INDEXER_SCRIPT));
    [Some(beside), resources]
        .into_iter()
        .flatten()
        .find(|path| path.is_file())
}

/// Spawn the bundled core under Node with `args` and serve it with `host`
/// until it exits; returns the script's exit code.
pub(crate) fn run_script(host: &mut Host, args: &[&str]) -> Result<Option<i32>, CliError> {
    let script = indexer_script()?;
    let node = std::env::var_os("KORE_NODE")
        .filter(|node| !node.is_empty())
        .unwrap_or_else(|| "node".into());
    let mut command = Command::new(&node);
    command
        .arg(&script)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit());
    let mut child = command.spawn().map_err(|err| {
        CliError::runtime(format!(
            "could not start Node ({}): {err}; install Node 22 or set KORE_NODE",
            Path::new(&node).display()
        ))
    })?;
    let requests = BufReader::new(child.stdout.take().expect("piped stdout"));
    let replies = child.stdin.take().expect("piped stdin");
    let served = serve(host, requests, replies);
    let status = child.wait()?;
    served?;
    Ok(status.code())
}

/// The embedding model for `kore index --embed`, or why the pass is skipped.
fn embedder() -> Result<Embedder, String> {
    let model = embed::locate_model()
        .ok_or("the embedding model isn't on this machine (the Kore app downloads it)")?;
    Embedder::load(&model)
}

/// Run one headless index pass over `root` and print what it wrote. With
/// `embed`, the pass also refreshes the semantic vectors when the model loads.
pub fn run(root: &Path, json: bool, rebuild: bool, embed: bool) -> Result<(), CliError> {
    let mut host = Host::open(root)?;
    if embed {
        match embedder() {
            Ok(embedder) => host = host.with_embedder(embedder),
            Err(why) => warn(format!("semantic vectors left as they are: {why}")),
        }
    }
    let started = Instant::now();
    let args: &[&str] = if rebuild { &["--rebuild"] } else { &[] };
    let code = run_script(&mut host, args)?;
    let elapsed_ms = started.elapsed().as_millis() as u64;
    let stats = host.stats();
    match code {
        Some(0) => {}
        Some(2) => {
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_script_is_found_in_a_mac_app_bundles_resources() {
        let dir = tempfile::tempdir().unwrap();
        let macos = dir.path().join("Kore Native.app/Contents/MacOS");
        let resources = dir.path().join("Kore Native.app/Contents/Resources");
        std::fs::create_dir_all(&macos).unwrap();
        std::fs::create_dir_all(&resources).unwrap();
        let exe = macos.join("kore");
        assert_eq!(bundled_script(&exe), None);
        std::fs::write(resources.join(INDEXER_SCRIPT), "").unwrap();
        assert_eq!(bundled_script(&exe), Some(resources.join(INDEXER_SCRIPT)));
        std::fs::write(macos.join(INDEXER_SCRIPT), "").unwrap();
        assert_eq!(bundled_script(&exe), Some(macos.join(INDEXER_SCRIPT)));
    }
}
