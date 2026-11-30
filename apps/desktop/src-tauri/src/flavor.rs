//! The names a build may share with other Kore installs on the same machine.
//!
//! Every flavor already gets its own Tauri data folder and webview storage
//! from its bundle identifier. What the identifier does not reach is chosen
//! here: the per-user config directory (settings, recent vaults), the
//! keychain service, and the machine-wide browser-capture registration. The
//! installed app (Kore, and Kore Beta beside it) owns the shared names; the
//! desktop dev flavor (`pnpm tauri:dev`, `app.kore.desktop.dev`) gets its own,
//! so a development build never reads the installed app's vault list or keys
//! and never reopens or syncs a real vault on its own. Mobile flavors need no
//! split: each bundle id is its own sandbox.

use std::sync::OnceLock;

pub(crate) struct Flavor {
    /// Directory under the OS config dir (see `app_dir.rs`).
    pub config_dir: &'static str,
    /// The pre-rename config directory moved into `config_dir` on first use.
    pub legacy_config_dir: Option<&'static str>,
    /// The keychain service secrets are filed under (see `secrets.rs`).
    pub keychain_service: &'static str,
    /// Services earlier builds used, read as migration fallbacks, newest
    /// first: "lore" (the `app.lore.*` identity) and "reflect-open" (upstream).
    pub legacy_keychain_services: &'static [&'static str],
    /// Whether to register the browser-capture native host, whose manifests
    /// are machine-wide (see `capture.rs`; macOS only for now).
    #[cfg_attr(not(target_os = "macos"), allow(dead_code))]
    pub registers_capture_host: bool,
}

const INSTALLED: Flavor = Flavor {
    config_dir: "kore",
    legacy_config_dir: Some("reflect-open"),
    keychain_service: "kore",
    legacy_keychain_services: &["lore", "reflect-open"],
    registers_capture_host: true,
};

/// Nothing legacy and nothing machine-wide: those belong to the installed app.
const DEV: Flavor = Flavor {
    config_dir: "kore-dev",
    legacy_config_dir: None,
    keychain_service: "kore-dev",
    legacy_keychain_services: &[],
    registers_capture_host: false,
};

static CURRENT: OnceLock<&'static Flavor> = OnceLock::new();

/// Pick the flavor from the bundle identifier. Called first thing at launch,
/// before any plugin or command resolves a directory or a keychain entry.
pub(crate) fn init(identifier: &str) {
    let _ = CURRENT.set(for_identifier(identifier));
}

/// The running build's flavor; the installed app's when `init` never ran
/// (unit tests).
pub(crate) fn current() -> &'static Flavor {
    CURRENT.get().copied().unwrap_or(&INSTALLED)
}

fn for_identifier(identifier: &str) -> &'static Flavor {
    if cfg!(desktop) && identifier.ends_with(".dev") {
        &DEV
    } else {
        &INSTALLED
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_desktop_dev_identifier_gets_its_own_names() {
        assert_eq!(
            for_identifier("app.kore.desktop.dev").config_dir,
            "kore-dev"
        );
        assert_eq!(for_identifier("app.kore.desktop").config_dir, "kore");
        assert_eq!(for_identifier("app.kore.desktop.beta").config_dir, "kore");
    }
}
