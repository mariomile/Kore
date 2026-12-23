//! Finding the bundled `@kore/core` scripts `kore` runs.

use std::path::{Path, PathBuf};

use serde_json::Value;

use crate::engine;
use crate::error::CliError;

/// `@kore/core` for the engine inside `kore`: the indexer and the task tools.
const CORE: Script = Script {
    file: "kore-indexer.mjs",
    variable: "KORE_INDEXER",
    build: "pnpm --filter @kore/core build:indexer",
};

/// Run the core with `args`, answering each of its commands with `reply`
/// (`{"ok": …}` or `{"error": AppError}`); returns its exit code.
pub(crate) fn run_core(
    args: &[&str],
    mut reply: impl FnMut(&str, &Value) -> Value,
) -> Result<i32, CliError> {
    let script = std::fs::read_to_string(find_script(&CORE)?)?;
    engine::run(&script, args, |command, args| {
        // The core writes these with JSON.stringify.
        let args = serde_json::from_str(args).unwrap_or_default();
        reply(command, &args).to_string()
    })
}

/// A script shipped with `kore`.
pub(crate) struct Script {
    pub file: &'static str,
    /// The environment variable that names another copy.
    pub variable: &'static str,
    /// The command that builds it.
    pub build: &'static str,
}

pub(crate) fn find_script(script: &Script) -> Result<PathBuf, CliError> {
    if let Some(path) = std::env::var_os(script.variable).filter(|path| !path.is_empty()) {
        return Ok(PathBuf::from(path));
    }
    let exe = std::env::current_exe()?;
    bundled(&exe, script.file).ok_or_else(|| {
        CliError::runtime(format!(
            "{} not found next to {}; set {} to its path (build it with `{}`)",
            script.file,
            exe.display(),
            script.variable,
            script.build
        ))
    })
}

/// The script shipped with the `kore` at `exe`: beside it, or in the app
/// bundle's `Contents/Resources` when `exe` sits in `Contents/MacOS` (Kore
/// Native for Mac, where only code belongs beside the executable).
fn bundled(exe: &Path, file: &str) -> Option<PathBuf> {
    let beside = exe.with_file_name(file);
    let resources = exe
        .parent()
        .filter(|dir| dir.ends_with("Contents/MacOS"))
        .and_then(Path::parent)
        .map(|contents| contents.join("Resources").join(file));
    [Some(beside), resources]
        .into_iter()
        .flatten()
        .find(|path| path.is_file())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_script_is_found_in_a_mac_app_bundles_resources() {
        let file = "kore-indexer.mjs";
        let dir = tempfile::tempdir().unwrap();
        let macos = dir.path().join("Kore Native.app/Contents/MacOS");
        let resources = dir.path().join("Kore Native.app/Contents/Resources");
        std::fs::create_dir_all(&macos).unwrap();
        std::fs::create_dir_all(&resources).unwrap();
        let exe = macos.join("kore");
        assert_eq!(bundled(&exe, file), None);
        std::fs::write(resources.join(file), "").unwrap();
        assert_eq!(bundled(&exe, file), Some(resources.join(file)));
        std::fs::write(macos.join(file), "").unwrap();
        assert_eq!(bundled(&exe, file), Some(macos.join(file)));
    }
}
