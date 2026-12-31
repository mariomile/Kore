//! The user's permission for the vault's memory script: given for one exact
//! content, and taken back for good until the user gives it again. It is kept
//! outside the vault, because whoever can push to the vault's repository can
//! put any file in it, an ignored one included.

use std::fmt::Write as _;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::{digest, runs_bundled_kit, Kit};

/// What the user last said about one vault's script.
#[derive(Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
enum Answer {
    /// Allowed, for the scripts with this digest.
    Digest(String),
    /// Taken back: nothing but the user allows a script here again.
    Untrusted(bool),
}

/// The answers kept on one machine, a file for each vault.
#[derive(Debug, Clone)]
pub struct Permissions {
    dir: PathBuf,
}

impl Permissions {
    /// This machine's, in the Kore config folder the apps and the CLI share.
    pub fn on_this_machine() -> io::Result<Self> {
        let config = dirs::config_dir().ok_or_else(|| io::Error::other("no OS config folder"))?;
        Ok(Self::in_folder(config.join("kore").join("kit-trust")))
    }

    /// The ones kept in `dir`.
    pub fn in_folder(dir: PathBuf) -> Self {
        Self { dir }
    }

    /// Named after the vault's real path, so every way to spell it is one.
    fn file(&self, root: &Path) -> io::Result<PathBuf> {
        let root = root.canonicalize()?;
        let hash = Sha256::digest(root.as_os_str().as_encoded_bytes());
        let mut name = String::new();
        for byte in hash {
            let _ = write!(name, "{byte:02x}");
        }
        Ok(self.dir.join(name + ".json"))
    }

    /// The recorded answer; `None` when the user was never asked. A file that
    /// is there and cannot be read counts as a permission taken back.
    fn answer(&self, root: &Path) -> io::Result<Option<Answer>> {
        Ok(match fs::read_to_string(self.file(root)?) {
            Ok(text) => Some(serde_json::from_str(&text).unwrap_or(Answer::Untrusted(true))),
            Err(err) if err.kind() == io::ErrorKind::NotFound => None,
            Err(_) => Some(Answer::Untrusted(true)),
        })
    }

    /// Written whole through a temp file, so a crash leaves the old answer,
    /// never half of one.
    fn record(&self, root: &Path, answer: &Answer) -> io::Result<()> {
        let path = self.file(root)?;
        fs::create_dir_all(&self.dir)?;
        let temp = path.with_extension("json.tmp");
        fs::write(&temp, serde_json::to_string(answer)?)?;
        fs::rename(&temp, &path)
    }

    /// Record `digest` as allowed.
    pub fn trust(&self, root: &Path, digest: &str) -> io::Result<()> {
        self.record(root, &Answer::Digest(digest.to_string()))
    }

    /// Take the permission back: no script runs here, whatever installs it,
    /// until the user allows one again ([`Self::trust`]).
    pub fn untrust(&self, root: &Path) -> io::Result<()> {
        self.record(root, &Answer::Untrusted(true))
    }

    /// After the kit's own `upgrade` put in the scripts Kore ships: Kore wrote
    /// this code, so it stays allowed when the old kit was, or when nothing
    /// but the shipped scripts can load. A permission the user took back stays
    /// so.
    pub fn keep_after_upgrade(&self, root: &Path, kit: &Kit, was_trusted: bool) -> io::Result<()> {
        let refused = matches!(self.answer(root)?, Some(Answer::Untrusted(_)));
        if !refused && (was_trusted || runs_bundled_kit(root, kit)?) {
            self.trust(root, &digest(root, kit)?)?;
        }
        Ok(())
    }

    /// Compare the scripts on disk with the allowed digest.
    pub fn state(&self, root: &Path, kit: &Kit) -> io::Result<TrustState> {
        let digest = digest(root, kit)?;
        Ok(match self.answer(root)? {
            Some(Answer::Digest(allowed)) if allowed == digest => TrustState::Trusted { digest },
            Some(Answer::Digest(_)) => TrustState::Changed { digest },
            Some(Answer::Untrusted(_)) | None => TrustState::New { digest },
        })
    }
}

/// Whether the kit may run as it is on disk now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TrustState {
    /// The scripts match what the user allowed.
    Trusted { digest: String },
    /// Not allowed on this machine: never, or no more.
    New { digest: String },
    /// Allowed once, and the scripts changed since.
    Changed { digest: String },
}

impl TrustState {
    pub fn digest(&self) -> &str {
        match self {
            Self::Trusted { digest } | Self::New { digest } | Self::Changed { digest } => digest,
        }
    }

    pub fn is_trusted(&self) -> bool {
        matches!(self, Self::Trusted { .. })
    }

    /// `trusted`, `new` or `changed`, for JSON surfaces.
    pub fn label(&self) -> &'static str {
        match self {
            Self::Trusted { .. } => "trusted",
            Self::New { .. } => "new",
            Self::Changed { .. } => "changed",
        }
    }
}

/// The refusal a caller relays when the kit may not run.
pub fn untrusted_message(state: &TrustState) -> String {
    let what = match state {
        TrustState::Trusted { .. } => return String::new(),
        TrustState::New { .. } => "is new on this Mac, or no longer allowed",
        TrustState::Changed { .. } => "changed since you last allowed it",
    };
    format!(
        "the vault's memory script {what}: allow it in Kore (Settings → Agents) or run `kore brain trust`, then try again"
    )
}
