//! The vault's own memory kit (Plan 35), shared by the desktop shell and the
//! `kore` CLI. A vault opts in by declaring `cyber_brain:` in the frontmatter
//! of its `AGENTS.md`; memory is then written only by the vault's own script
//! (`<system>/scripts/brain.mjs`), the same code every other agent runs, so
//! Kore never re-implements the kit's formats.
//!
//! The script is code that arrives with the vault, and a synced vault can
//! change it from another machine. So nothing here runs it until the user
//! has allowed that exact content: [`digest`] hashes the whole scripts
//! folder (the entry point imports its siblings), and [`Permissions`] says
//! whether the digest matches the one the user last allowed on this
//! machine, which is kept outside the vault.
//!
//! What this crate does not do: spawn Node (each surface has its own
//! process plumbing) or decide which memory a turn writes (policy lives with
//! the callers). It answers four questions the same way for both: is the
//! kit on, which script, may it run, and with which arguments ([`kit_argv`]).

use std::fmt::Write as _;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use kore_note_policy::{parse_frontmatter, split_frontmatter};
use saphyr::{LoadableYamlNode, Scalar, Yaml};
use sha2::{Digest, Sha256};

mod argv;
pub mod bundled;
mod trust;

pub use argv::kit_argv;
pub use trust::{untrusted_message, Permissions, TrustState};

/// The contract file whose frontmatter switches the kit on.
pub const CONTRACT_PATH: &str = "AGENTS.md";

/// The kit's own default for `paths.system`.
const DEFAULT_SYSTEM: &str = "System";

/// The script, relative to the system folder.
const SCRIPT_IN_SYSTEM: &str = "scripts/brain.mjs";

/// Bounds on the scripts folder the digest walks: a kit is a handful of
/// modules, so anything bigger is not a kit and is refused, not hashed.
const MAX_DIGEST_FILES: usize = 400;
const MAX_DIGEST_DEPTH: usize = 12;

/// The kit as the vault declares it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Kit {
    /// The `cyber_brain:` value (the kit's contract version).
    pub version: String,
    /// `paths.system`, graph-relative.
    pub system: String,
    /// The entry script, graph-relative (`<system>/scripts/brain.mjs`).
    pub script: String,
    /// `daily_notes`, when `daily_runs` has the script add a line to the day's
    /// daily note at every run.
    pub daily_runs: Option<String>,
}

impl Kit {
    /// The folder the digest covers: the entry script's own.
    pub fn scripts_dir(&self) -> String {
        match self.script.rsplit_once('/') {
            Some((dir, _)) => dir.to_string(),
            None => String::new(),
        }
    }
}

/// A folder or a note as an `AGENTS.md` or an agent writes it (`./Brain/`), by
/// its path in the vault (`Brain`); `None` when it is not in the vault: an
/// absolute path, a backslash, an empty, `.` or `..` segment. Mirrors
/// `pathInVault` in `packages/core/src/cyber-brain/vault-path.ts`.
fn path_in_vault(written: &str) -> Option<&str> {
    let path = written
        .trim()
        .trim_start_matches("./")
        .trim_end_matches('/');
    // `C:…` is a drive on Windows: `Path::join` would replace the vault.
    let drive = path.as_bytes().get(1) == Some(&b':') && path.as_bytes()[0].is_ascii_alphabetic();
    if path.is_empty() || path.starts_with('/') || path.contains('\\') || drive {
        return None;
    }
    path.split('/')
        .all(|segment| !segment.is_empty() && segment != "." && segment != "..")
        .then_some(path)
}

fn scalar_text(node: &Yaml) -> Option<String> {
    match node {
        Yaml::Value(Scalar::String(text)) => Some(text.trim().to_string()),
        Yaml::Value(Scalar::Integer(number)) => Some(number.to_string()),
        Yaml::Value(Scalar::FloatingPoint(number)) => Some(number.into_inner().to_string()),
        _ => None,
    }
}

/// The kit declared by a contract's source, or `None` when the frontmatter
/// has no `cyber_brain:` key, does not parse, or marks the contract private
/// (the user withheld the rules, so Kore does not act on them). A bad
/// `paths.system` falls back to the kit's default, as the TS loader does.
pub fn parse_contract(source: &str) -> Option<Kit> {
    let raw = split_frontmatter(source).raw?;
    if parse_frontmatter(Some(raw)).private {
        return None;
    }
    let documents = Yaml::load_from_str(raw).ok()?;
    let document = documents.first()?;
    let version = document
        .as_mapping_get("cyber_brain")
        .and_then(scalar_text)?;
    let system = document
        .as_mapping_get("paths")
        .and_then(|paths| paths.as_mapping_get("system"))
        .and_then(scalar_text)
        .and_then(|path| path_in_vault(&path).map(str::to_string))
        .unwrap_or_else(|| DEFAULT_SYSTEM.to_string());
    let script = format!("{system}/{SCRIPT_IN_SYSTEM}");
    let logs_runs = match document.as_mapping_get("daily_runs") {
        Some(Yaml::Value(Scalar::Boolean(is_on))) => *is_on,
        Some(other) => scalar_text(other).is_some_and(|text| text == "true"),
        None => false,
    };
    let daily_runs = document
        .as_mapping_get("daily_notes")
        .and_then(scalar_text)
        .filter(|pattern| logs_runs && !pattern.is_empty());
    Some(Kit {
        version,
        system,
        script,
        daily_runs,
    })
}

/// The kit of the graph at `root`, read from its `AGENTS.md`.
pub fn detect(root: &Path) -> Option<Kit> {
    let source = fs::read_to_string(root.join(CONTRACT_PATH)).ok()?;
    parse_contract(&source)
}

/// Whether a file outside `node_modules` is code Node could load: a module,
/// a native addon, WebAssembly, JSON, or an extensionless file `require`
/// resolves. Notes beside the scripts (`README.md`) are not.
fn is_code(name: &str) -> bool {
    let stem = name.trim_start_matches('.');
    !stem.contains('.')
        || [
            ".mjs", ".js", ".cjs", ".json", ".mts", ".cts", ".ts", ".node", ".wasm",
        ]
        .iter()
        .any(|suffix| name.ends_with(suffix))
}

/// Bytes the digest reads at most: a kit is a few small scripts, so a
/// folder past this is refused rather than half pinned.
const MAX_DIGEST_BYTES: u64 = 32 * 1024 * 1024;

struct Collected {
    /// `(path relative to the vault, absolute path)`.
    files: Vec<(String, PathBuf)>,
    bytes: u64,
}

impl Collected {
    fn push(&mut self, relative: String, path: PathBuf) -> io::Result<()> {
        // A symlink counts by what it points at, and by the bytes Node
        // would load through it; a link to a folder is refused, since
        // following it could leave the vault or loop.
        let target = fs::metadata(&path)?;
        if !target.is_file() {
            return Err(io::Error::other(format!(
                "the kit's {relative} links to something that is not a file"
            )));
        }
        self.bytes += target.len();
        self.files.push((relative, path));
        if self.files.len() > MAX_DIGEST_FILES || self.bytes > MAX_DIGEST_BYTES {
            return Err(io::Error::other(format!(
                "the kit's code is larger than Kore pins ({MAX_DIGEST_FILES} files, {} MB)",
                MAX_DIGEST_BYTES / (1024 * 1024)
            )));
        }
        Ok(())
    }
}

/// Every file under `dir` Node could load, hidden ones included. Inside a
/// `node_modules` folder every file counts, whatever its name.
fn collect(
    dir: &Path,
    prefix: &str,
    depth: usize,
    in_modules: bool,
    out: &mut Collected,
) -> io::Result<()> {
    if depth > MAX_DIGEST_DEPTH {
        return Err(io::Error::other(format!(
            "the kit's code nests deeper than {MAX_DIGEST_DEPTH} folders"
        )));
    }
    let mut entries: Vec<_> = fs::read_dir(dir)?.collect::<io::Result<_>>()?;
    entries.sort_by_key(|entry| entry.file_name());
    for entry in entries {
        let name = entry.file_name().to_string_lossy().into_owned();
        let relative = format!("{prefix}/{name}");
        let kind = entry.file_type()?;
        if kind.is_dir() {
            let modules = in_modules || name == "node_modules";
            collect(&entry.path(), &relative, depth + 1, modules, out)?;
        } else if (kind.is_symlink() || kind.is_file()) && (in_modules || is_code(&name)) {
            out.push(relative, entry.path())?;
        }
    }
    Ok(())
}

/// Every quoted relative specifier (`'./x.mjs'`, `"../y"`) in `source`: a
/// superset of what its `import`, `import()` and `require` name, so a
/// module the kit pulls in from outside its folder is pinned too.
fn relative_specifiers(source: &str) -> Vec<&str> {
    let mut found = Vec::new();
    for quote in ['"', '\'', '`'] {
        let mut rest = source;
        while let Some(start) = rest.find(quote) {
            let after = &rest[start + 1..];
            let Some(end) = after.find([quote, '\n']) else {
                break;
            };
            let literal = &after[..end];
            if literal.starts_with("./") || literal.starts_with("../") {
                found.push(literal);
            }
            rest = &after[end..];
            rest = rest.strip_prefix(quote).unwrap_or(rest);
        }
    }
    found
}

/// Add, transitively, every vault file a pinned module names by a relative
/// specifier, the way Node resolves it (exact, then `.js`/`.mjs`/`.cjs`/
/// `.json`, then `index.js`). A specifier that resolves outside the vault
/// is refused: Kore cannot pin it. A computed `import(x)` is out of reach of
/// any static scan; the kit's own scripts use none.
fn follow_relative_imports(root: &Path, out: &mut Collected) -> io::Result<()> {
    let base = fs::canonicalize(root)?;
    let mut seen: std::collections::HashSet<PathBuf> = out
        .files
        .iter()
        .filter_map(|(_, path)| fs::canonicalize(path).ok())
        .collect();
    let mut queue: Vec<PathBuf> = seen.iter().cloned().collect();
    while let Some(file) = queue.pop() {
        let Ok(source) = fs::read_to_string(&file) else {
            continue;
        };
        let Some(dir) = file.parent() else {
            continue;
        };
        for specifier in relative_specifiers(&source) {
            let plain = dir.join(specifier);
            let candidates = [
                plain.clone(),
                plain.with_extension("js"),
                plain.with_extension("mjs"),
                plain.with_extension("cjs"),
                plain.with_extension("json"),
                plain.join("index.js"),
            ];
            let Some(found) = candidates
                .iter()
                .find_map(|candidate| fs::canonicalize(candidate).ok().filter(|p| p.is_file()))
            else {
                continue;
            };
            if !found.starts_with(&base) {
                return Err(io::Error::other(format!(
                    "the kit's code loads {specifier}, which is outside the vault"
                )));
            }
            if seen.insert(found.clone()) {
                let relative = found
                    .strip_prefix(&base)
                    .map(|path| path.to_string_lossy().replace('\\', "/"))
                    .unwrap_or_default();
                out.push(relative, found.clone())?;
                queue.push(found);
            }
        }
    }
    Ok(())
}

/// Lowercase-hex SHA-256 over the code the kit's script can load: every
/// code file of the scripts folder (hidden files, `node_modules` and the
/// files symlinks point at included), plus the `package.json` and
/// `node_modules` of each folder above it up to the vault root, where Node
/// resolves packages and module settings. Each entry's vault path and bytes,
/// in path order: any edit, added or removed module changes it. Code past
/// the size limits fails, so it can never be allowed half pinned.
pub fn digest(root: &Path, kit: &Kit) -> io::Result<String> {
    let mut hasher = Sha256::new();
    for (relative, path) in digest_inputs(root, kit)? {
        hasher.update(relative.as_bytes());
        hasher.update([0]);
        if fs::symlink_metadata(&path)?.file_type().is_symlink() {
            hasher.update(b"symlink:");
            hasher.update(fs::read_link(&path)?.to_string_lossy().as_bytes());
            hasher.update([0]);
        }
        let bytes = fs::read(&path)?;
        hasher.update((bytes.len() as u64).to_le_bytes());
        hasher.update(&bytes);
        hasher.update([0]);
    }
    let mut hex = String::with_capacity(64);
    for byte in hasher.finalize() {
        let _ = write!(hex, "{byte:02x}");
    }
    Ok(hex)
}

/// The files [`digest`] covers, as `(vault path, path on disk)` in path order.
fn digest_inputs(root: &Path, kit: &Kit) -> io::Result<Vec<(String, PathBuf)>> {
    let scripts = kit.scripts_dir();
    let mut out = Collected {
        files: Vec::new(),
        bytes: 0,
    };
    let label = if scripts.is_empty() { "." } else { &scripts };
    collect(&root.join(&scripts), label, 0, false, &mut out)?;
    let mut ancestor = Path::new(&scripts).parent();
    while let Some(folder) = ancestor {
        let label = folder.to_string_lossy();
        let prefix = if label.is_empty() {
            ".".to_string()
        } else {
            label.into_owned()
        };
        let path = root.join(folder);
        let manifest = path.join("package.json");
        if fs::symlink_metadata(&manifest).is_ok() {
            out.push(format!("{prefix}/package.json"), manifest)?;
        }
        let modules = path.join("node_modules");
        if fs::symlink_metadata(&modules).is_ok() {
            collect(
                &modules,
                &format!("{prefix}/node_modules"),
                0,
                true,
                &mut out,
            )?;
        }
        ancestor = folder.parent();
    }
    follow_relative_imports(root, &mut out)?;
    out.files.sort_by(|a, b| a.0.cmp(&b.0));
    Ok(out.files)
}

/// Whether the code the kit can load is exactly the scripts of the kit Kore
/// ships, byte for byte: nothing else in the scripts folder or above it.
/// Kore knows that code, so installing it needs no separate allow.
pub fn runs_bundled_kit(root: &Path, kit: &Kit) -> io::Result<bool> {
    let inputs = digest_inputs(root, kit)?;
    let scripts = kit.scripts_dir();
    // The kit installs its `scripts/` plus the brain template's own
    // `System/scripts/` files (a `.gitkeep`), both into the scripts folder.
    let shipped: Vec<(String, &str)> = bundled::BUNDLED_KIT
        .iter()
        .filter_map(|(path, text)| {
            let name = path
                .strip_prefix("scripts/")
                .or_else(|| path.strip_prefix("templates/brain/System/scripts/"))?;
            Some((format!("{scripts}/{name}"), *text))
        })
        .collect();
    if inputs.len() != shipped.len() {
        return Ok(false);
    }
    for (relative, path) in inputs {
        let Some((_, text)) = shipped.iter().find(|(name, _)| *name == relative) else {
            return Ok(false);
        };
        if fs::symlink_metadata(&path)?.file_type().is_symlink()
            || fs::read(&path)? != text.as_bytes()
        {
            return Ok(false);
        }
    }
    Ok(true)
}

/// The agent slug the kit's run records use: lowercase letters, digits and
/// dashes, so a name can never become a path. The same rule as
/// `brainAgentSlug` in `packages/core/src/cyber-brain/script.ts` for ASCII
/// names (non-ASCII letters become dashes here, not their base letter).
pub fn agent_slug(name: &str) -> String {
    let mut slug = String::new();
    let mut dash = false;
    for ch in name.to_lowercase().chars() {
        if ch.is_ascii_alphanumeric() {
            slug.push(ch);
            dash = false;
        } else if !dash && !slug.is_empty() {
            slug.push('-');
            dash = true;
        }
    }
    let slug: String = slug.trim_end_matches('-').chars().take(40).collect();
    let slug = slug.trim_end_matches('-').to_string();
    if slug.is_empty() {
        "kore".to_string()
    } else {
        slug
    }
}

#[cfg(test)]
mod tests;
