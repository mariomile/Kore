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
        .and_then(|(_, text)| {
            let start = text.find("KIT_VERSION = \"")? + "KIT_VERSION = \"".len();
            let len = text[start..].find('"')?;
            Some(&text[start..start + len])
        })
        .unwrap_or("0")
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
