//! `kore model`: the embedding model semantic search runs on. Reports whether
//! it is on this machine and, with `--download`, fetches it once (about
//! 330 MB, pinned by size and SHA-256, resumed after an interruption) into the
//! folder the Kore apps share.

use std::io::Write;
use std::path::Path;

use kore_embed::{MODEL_ID, MODEL_SIZE};
use serde_json::{json, Value};

use crate::embed;
use crate::error::CliError;

/// How many downloaded bytes pass between two progress lines (about 1%).
const PROGRESS_STEP: u64 = 4 << 20;

/// Print the model's state, downloading it first when asked. With `json`,
/// every line is one object: `{"done", "total"}` as a download advances, the
/// state last.
pub fn run(json: bool, download: bool) -> Result<(), CliError> {
    if !kore_embed::supported() {
        return Err(CliError::runtime(
            "this machine cannot run the embedding model",
        ));
    }
    if download && embed::locate_model().is_none() {
        let dir = embed::download_dir()
            .ok_or_else(|| CliError::runtime("no folder for the model: set KORE_MODEL_DIR"))?;
        fetch(&dir, json)?;
    }
    let path = embed::locate_model();
    if json {
        println!("{}", state(path.as_deref()));
        return Ok(());
    }
    match path {
        Some(path) => println!("{MODEL_ID}: {}", path.display()),
        None => println!("{MODEL_ID}: not on this machine (kore model --download fetches it)"),
    }
    Ok(())
}

fn state(path: Option<&Path>) -> Value {
    json!({ "model": MODEL_ID, "size": MODEL_SIZE, "path": path })
}

fn fetch(dir: &Path, json: bool) -> Result<(), CliError> {
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()?;
    let mut printed = None;
    let progress = |done: u64| {
        if printed.is_some_and(|last| done < last + PROGRESS_STEP) && done < MODEL_SIZE {
            return;
        }
        printed = Some(done);
        let line = if json {
            json!({ "done": done, "total": MODEL_SIZE }).to_string()
        } else {
            format!("Downloading {MODEL_ID}: {}%", done * 100 / MODEL_SIZE)
        };
        // Whoever asked is gone: stop, and the partial file resumes next time.
        if writeln!(std::io::stdout(), "{line}").is_err() {
            std::process::exit(1);
        }
    };
    runtime
        .block_on(kore_embed::download_model(dir, progress))
        .map_err(|err| CliError::runtime(format!("could not download the model: {err}")))?;
    Ok(())
}
