//! The cyber-brain kit Kore ships (`kit/`, embedded by `build.rs`): what
//! "Update memory" installs into a vault with the kit's own `upgrade`.

use std::fs;
use std::io;
use std::path::Path;

include!(concat!(env!("OUT_DIR"), "/bundled_kit.rs"));

/// The shipped kit's version (`KIT_VERSION` in its script), e.g. `0.5`.
pub fn bundled_version() -> &'static str {
    BUNDLED_KIT
        .iter()
        .find(|(path, _)| *path == "scripts/brain.mjs")
        .and_then(|(_, text)| script_version(text))
        .unwrap_or("0")
}

/// The version a kit's script says it is.
pub(crate) fn script_version(script: &str) -> Option<&str> {
    let (_, version) = script.split_once("KIT_VERSION = \"")?;
    Some(version.split_once('"')?.0)
}

/// Write the shipped kit under `dir`, ready for `node <dir>/scripts/brain.mjs upgrade`.
pub fn write_bundled_kit(dir: &Path) -> io::Result<()> {
    for (relative, text) in BUNDLED_KIT {
        let path = dir.join(relative);
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }
        fs::write(path, text)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ships_a_whole_kit() {
        let paths: Vec<_> = BUNDLED_KIT.iter().map(|(path, _)| *path).collect();
        for needed in [
            "scripts/brain.mjs",
            "scripts/core.mjs",
            "SPEC.md",
            "templates/brain/AGENTS.md",
            "skills/remember/SKILL.md",
        ] {
            assert!(paths.contains(&needed), "{needed} missing");
        }
        assert!(bundled_version().contains('.'), "{}", bundled_version());
    }
}
