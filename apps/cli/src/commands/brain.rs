//! `kore brain` — write memory through the vault's own kit script (Plan 35).
//!
//! A vault that declares `cyber_brain:` in its `AGENTS.md` frontmatter keeps
//! memory with its own `brain.mjs`; this command runs that script with the
//! kit's own argv (`kore brain remember --kind=fact --text=…`), so a fact,
//! loop or decision written through Kore (its chat, `kore mcp` for ChatGPT
//! or Grok) lands exactly as one Claude Code writes, with its run record
//! and commit. Kore adds three things and nothing else: only the kit's
//! write commands pass, and none into a private note
//! ([`kore_kit_script::kit_argv`]), the run record is signed with the calling
//! agent's name, and the script runs only once the user allowed its current
//! content (`kore brain trust`; `kore brain untrust` takes that back, for
//! good).
//!
//! `kore brain` alone (or `kore brain status`) reports whether the kit is on,
//! whether its script is allowed and which kit Kore ships; `kore brain
//! upgrade` installs that one.

use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use kore_kit_script::{bundled, detect, kit_argv, untrusted_message, Kit, Permissions, TrustState};
use serde_json::json;

use crate::error::CliError;
use crate::graph::Graph;

/// A kit command writes a few lines and commits; anything slower is stuck.
const TIMEOUT: Duration = Duration::from_secs(30);

/// `upgrade` rewrites the kit's own files and the index.
const UPGRADE_TIMEOUT: Duration = Duration::from_secs(60);

/// Output a kit command may print before the rest is dropped.
const MAX_OUTPUT_BYTES: usize = 64 * 1024;

const NO_KIT: &str =
    "this vault has no cyber-brain contract (`cyber_brain:` in the frontmatter of AGENTS.md)";

pub fn run(graph: &Graph, json: bool, args: &[String]) -> Result<(), CliError> {
    let root = &graph.root;
    let machine = Permissions::on_this_machine()?;
    let command = args.first().map(String::as_str);
    if command == Some("untrust") {
        return disallow(&machine, root, json, &args[1..]);
    }
    let kit = detect(root).ok_or_else(|| CliError::Usage(NO_KIT.to_string()))?;
    match command {
        None | Some("status") => status(&machine, root, &kit, json),
        Some("trust") => allow(&machine, root, &kit, json, &args[1..]),
        Some("upgrade") => upgrade(&machine, root, &kit, json),
        Some(_) => write(&machine, root, &kit, json, args),
    }
}

fn state_of(machine: &Permissions, root: &Path, kit: &Kit) -> Result<TrustState, CliError> {
    machine
        .state(root, kit)
        .map_err(|err| CliError::runtime(format!("could not read {}: {err}", kit.scripts_dir())))
}

fn status(machine: &Permissions, root: &Path, kit: &Kit, json: bool) -> Result<(), CliError> {
    let state = state_of(machine, root, kit)?;
    if json {
        println!(
            "{}",
            json!({
                "kit": "cyber-brain",
                "version": kit.version,
                "script": kit.script,
                "trust": state.label(),
                "digest": state.digest(),
                "bundled": bundled::bundled_version(),
            })
        );
    } else {
        println!(
            "cyber-brain {} · {} · script {}",
            kit.version,
            kit.script,
            state.label()
        );
    }
    Ok(())
}

/// Allow the script as it is on disk. `--digest=<hex>` is what the user was
/// shown: refused when the scripts changed since, so what runs is what was
/// approved.
fn allow(
    machine: &Permissions,
    root: &Path,
    kit: &Kit,
    json: bool,
    args: &[String],
) -> Result<(), CliError> {
    let state = state_of(machine, root, kit)?;
    for arg in args {
        let Some(shown) = arg.strip_prefix("--digest=") else {
            return Err(CliError::Usage(format!(
                "`kore brain trust` takes only --digest=<hex>, not `{arg}`"
            )));
        };
        if shown != state.digest() {
            return Err(CliError::runtime(
                "the memory script changed while you were looking at it: check it again",
            ));
        }
    }
    machine
        .trust(root, state.digest())
        .map_err(|err| CliError::runtime(format!("could not record the allowed script: {err}")))?;
    if json {
        println!(
            "{}",
            json!({ "trust": "trusted", "digest": state.digest(), "script": kit.script })
        );
    } else {
        println!("allowed {} ({})", kit.script, &state.digest()[..12]);
    }
    Ok(())
}

/// Take the permission back: no memory is written until the script is allowed
/// again. A vault whose contract declares no kit, or not one Kore can read,
/// takes the refusal too: a kit may come back with the next sync.
fn disallow(
    machine: &Permissions,
    root: &Path,
    json: bool,
    args: &[String],
) -> Result<(), CliError> {
    if let Some(arg) = args.first() {
        return Err(CliError::Usage(format!(
            "`kore brain untrust` takes no `{arg}`"
        )));
    }
    machine
        .untrust(root)
        .map_err(|err| CliError::runtime(format!("could not take the permission back: {err}")))?;
    if let Some(kit) = detect(root) {
        return status(machine, root, &kit, json);
    }
    if json {
        println!("{}", json!({ "kit": null, "trust": "new" }));
    } else {
        println!("no memory script runs here until you allow it");
    }
    Ok(())
}

/// Bring the vault's kit to the one Kore ships, with the kit's own `upgrade`
/// run from a temporary copy: it rewrites the scripts, the skills, the SPEC
/// and the managed block of `AGENTS.md`, and keeps what the user wrote.
fn upgrade(machine: &Permissions, root: &Path, kit: &Kit, json: bool) -> Result<(), CliError> {
    let was_trusted = machine
        .state(root, kit)
        .is_ok_and(|state| state.is_trusted());
    let shipped = tempfile::tempdir()
        .and_then(|dir| bundled::write_bundled_kit(dir.path()).map(|()| dir))
        .map_err(|err| CliError::runtime(format!("could not unpack the kit: {err}")))?;
    let script = shipped.path().join("scripts").join("brain.mjs");
    let argv = [
        "upgrade".to_string(),
        "--root".to_string(),
        root.to_string_lossy().into_owned(),
    ];
    run_kit(&script, root, &argv, UPGRADE_TIMEOUT)?;
    let kit = detect(root).ok_or_else(|| CliError::runtime(NO_KIT))?;
    machine
        .keep_after_upgrade(root, &kit, was_trusted)
        .map_err(|err| CliError::runtime(format!("could not allow the new script: {err}")))?;
    status(machine, root, &kit, json)
}

fn write(
    machine: &Permissions,
    root: &Path,
    kit: &Kit,
    json: bool,
    args: &[String],
) -> Result<(), CliError> {
    // The calling agent signs: its own name when a tool call runs this (`kore
    // mcp` sets it), else `kore`, never an `--agent` the arguments claim.
    let agent = std::env::var(crate::write::AGENT_ENV).ok();
    let agent = agent.as_deref().unwrap_or("kore");
    let argv = kit_argv(root, kit, Some(agent), args).map_err(CliError::Usage)?;
    let state = state_of(machine, root, kit)?;
    if !state.is_trusted() {
        return Err(CliError::runtime(untrusted_message(&state)));
    }
    let script = script_path(root, kit)?;
    let stdout = run_kit(&script, root, &argv, TIMEOUT)?;
    let output = stdout.trim();
    if json {
        println!(
            "{}",
            json!({ "ok": true, "output": output, "commit": commit_of(output) })
        );
    } else if !output.is_empty() {
        println!("{output}");
    }
    Ok(())
}

/// Run a kit script under Node and hand back what it printed, or why it
/// failed in its own words.
fn run_kit(
    script: &Path,
    root: &Path,
    args: &[String],
    timeout: Duration,
) -> Result<String, CliError> {
    let node = resolve_node().ok_or_else(|| {
        CliError::runtime("Node.js was not found: install Node 18 or newer to write memory")
    })?;
    let outcome = run_bounded(&node, script, root, args, timeout)?;
    if outcome.timed_out {
        return Err(CliError::runtime(
            "the memory script did not finish in time",
        ));
    }
    if outcome.code != Some(0) {
        let last = failure_line(&outcome.stderr);
        return Err(CliError::runtime(if last.is_empty() {
            format!(
                "the memory script exited with code {}",
                outcome
                    .code
                    .map_or("?".to_string(), |code| code.to_string())
            )
        } else {
            last.to_string()
        }));
    }
    Ok(outcome.stdout)
}

/// The line that says why the kit failed: its own `error: …` refusal, or a
/// crash's `Error: …` (the last line of a Node stack is only its version).
fn failure_line(stderr: &str) -> &str {
    let lines: Vec<&str> = stderr
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .collect();
    let line = lines
        .iter()
        .rev()
        .find(|line| {
            line.starts_with("error:") || line.starts_with("Error:") || line.contains("Error: ")
        })
        .or(lines.last())
        .copied()
        .unwrap_or("");
    line.strip_prefix("error:").unwrap_or(line).trim()
}

/// The commit the kit reports as `(commit <sha>)` at the end of a line.
fn commit_of(output: &str) -> Option<String> {
    output.lines().find_map(|line| {
        let rest = line.trim_end().strip_suffix(')')?;
        let at = rest.rfind("(commit ")?;
        let sha = &rest[at + "(commit ".len()..];
        (sha.len() >= 4 && sha.chars().all(|ch| ch.is_ascii_hexdigit())).then(|| sha.to_string())
    })
}

/// The entry script as a file inside the graph (a symlink out is refused).
fn script_path(root: &Path, kit: &Kit) -> Result<PathBuf, CliError> {
    let missing = || CliError::NotFound(format!("the vault has no {}", kit.script));
    let canonical = root
        .join(&kit.script)
        .canonicalize()
        .map_err(|_| missing())?;
    let inside = root
        .canonicalize()
        .map(|root| canonical.starts_with(root))
        .unwrap_or(false);
    if !inside {
        return Err(CliError::Usage(format!(
            "{} resolves outside the vault",
            kit.script
        )));
    }
    if !canonical.is_file() {
        return Err(missing());
    }
    Ok(canonical)
}

/// `node` on PATH, then where installers put it when PATH is a GUI app's
/// minimal one (the desktop's `resolve_node` probes the same places).
fn resolve_node() -> Option<PathBuf> {
    let name = if cfg!(windows) { "node.exe" } else { "node" };
    let mut probes: Vec<PathBuf> = std::env::var_os("PATH")
        .map(|path| {
            std::env::split_paths(&path)
                .map(|dir| dir.join(name))
                .collect()
        })
        .unwrap_or_default();
    probes.extend(
        ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
            .iter()
            .map(|dir| Path::new(dir).join(name)),
    );
    if let Some(home) = std::env::var_os("HOME").map(PathBuf::from) {
        probes.extend(
            [".volta/bin", ".local/bin", ".bun/bin"]
                .iter()
                .map(|dir| home.join(dir).join(name)),
        );
    }
    probes.into_iter().find(|path| path.is_file())
}

struct Outcome {
    code: Option<i32>,
    stdout: String,
    stderr: String,
    timed_out: bool,
}

fn drain(pipe: Option<impl Read + Send + 'static>) -> std::thread::JoinHandle<String> {
    std::thread::spawn(move || {
        let mut bytes = Vec::new();
        if let Some(pipe) = pipe {
            let _ = pipe.take(MAX_OUTPUT_BYTES as u64).read_to_end(&mut bytes);
        }
        String::from_utf8_lossy(&bytes).into_owned()
    })
}

/// Run the script with no shell and no stdin, killed at `timeout`.
fn run_bounded(
    node: &Path,
    script: &Path,
    root: &Path,
    args: &[String],
    timeout: Duration,
) -> Result<Outcome, CliError> {
    let mut child = Command::new(node)
        .arg(script)
        .args(args)
        .current_dir(root)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|err| CliError::runtime(format!("could not start Node: {err}")))?;
    let stdout = drain(child.stdout.take());
    let stderr = drain(child.stderr.take());
    let deadline = Instant::now() + timeout;
    let (code, timed_out) = loop {
        match child.try_wait() {
            Ok(Some(status)) => break (status.code(), false),
            Ok(None) if Instant::now() >= deadline => {
                let _ = child.kill();
                let _ = child.wait();
                break (None, true);
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(20)),
            Err(err) => {
                let _ = child.kill();
                return Err(CliError::runtime(format!(
                    "could not wait for the memory script: {err}"
                )));
            }
        }
    };
    Ok(Outcome {
        code,
        stdout: stdout.join().unwrap_or_default(),
        stderr: stderr.join().unwrap_or_default(),
        timed_out,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(unix)]
    fn strings(words: &[&str]) -> Vec<String> {
        words.iter().map(|word| (*word).to_string()).collect()
    }

    #[test]
    fn a_crash_reports_its_error_not_the_node_version() {
        let crash = "node:fs:440\n    return binding.readFileUtf8(path);\n\nError: ENOENT: no such file, open 'System/memory/loops.md'\n    at loopOpen (brain.mjs:450:42)\n\nNode.js v22.23.4\n";
        assert_eq!(
            failure_line(crash),
            "Error: ENOENT: no such file, open 'System/memory/loops.md'"
        );
        assert_eq!(
            failure_line("error: looks like a secret\n"),
            "looks like a secret"
        );
        assert_eq!(failure_line("something odd\n"), "something odd");
    }

    #[test]
    fn reads_the_commit_the_kit_reports() {
        assert_eq!(
            commit_of("stored fact in CRM/Alice.md (commit 1a2b3c4)"),
            Some("1a2b3c4".to_string())
        );
        assert_eq!(commit_of("queued to inbox"), None);
        assert_eq!(commit_of("(commit nothex)"), None);
    }

    #[cfg(unix)]
    #[test]
    fn runs_only_an_allowed_script_and_relays_its_refusal() {
        let config = tempfile::tempdir().expect("tempdir");
        let machine = &Permissions::in_folder(config.path().to_path_buf());
        let dir = tempfile::tempdir().expect("tempdir");
        let root = dir.path();
        std::fs::write(
            root.join("AGENTS.md"),
            "---\ncyber_brain: \"0.1\"\n---\n# Vault\n",
        )
        .expect("contract");
        std::fs::create_dir_all(root.join("System/scripts")).expect("scripts");
        std::fs::write(
            root.join("System/scripts/brain.mjs"),
            "const a = process.argv.slice(2);\n\
             if (a.some((x) => x.includes('secret'))) { console.error('error: looks like a secret'); process.exit(2) }\n\
             console.log('stored ' + a.join(' ') + ' (commit abc1234)')\n",
        )
        .expect("brain");
        let kit = detect(root).expect("kit");
        let args = strings(&["remember", "--text=hello"]);

        // Never allowed: refused before Node runs.
        let refused = write(machine, root, &kit, false, &args).expect_err("untrusted");
        assert!(refused.to_string().contains("new on this Mac"));

        if resolve_node().is_none() {
            return;
        }
        let stale = strings(&["--digest=0000"]);
        assert!(
            allow(machine, root, &kit, false, &stale).is_err(),
            "not what was shown"
        );
        let shown = [format!(
            "--digest={}",
            state_of(machine, root, &kit).expect("state").digest()
        )];
        allow(machine, root, &kit, false, &shown).expect("allow");
        write(machine, root, &kit, true, &args).expect("runs");
        let secret = write(
            machine,
            root,
            &kit,
            false,
            &strings(&["remember", "--text=secret"]),
        )
        .expect_err("kit refusal");
        assert_eq!(secret.to_string(), "looks like a secret");

        disallow(machine, root, false, &[]).expect("untrust");
        let taken_back = write(machine, root, &kit, false, &args).expect_err("no longer allowed");
        assert!(taken_back.to_string().contains("no longer allowed"));
        allow(machine, root, &kit, false, &shown).expect("allow again");

        // Editing the script takes the permission back.
        std::fs::write(root.join("System/scripts/brain.mjs"), "console.log(1)\n").expect("edit");
        let changed = write(machine, root, &kit, false, &args).expect_err("changed");
        assert!(changed.to_string().contains("changed since"));
    }

    #[cfg(unix)]
    #[test]
    fn upgrade_installs_the_shipped_kit_and_keeps_it_allowed() {
        let Some(node) = resolve_node() else { return };
        let config = tempfile::tempdir().expect("tempdir");
        let machine = &Permissions::in_folder(config.path().to_path_buf());
        let shipped = tempfile::tempdir().expect("tempdir");
        bundled::write_bundled_kit(shipped.path()).expect("kit");
        let dir = tempfile::tempdir().expect("tempdir");
        let root = dir.path().join("vault");
        let init = Command::new(node)
            .arg(shipped.path().join("scripts/brain.mjs"))
            .args(["init", "--git", "false", "--target"])
            .arg(&root)
            .output()
            .expect("init");
        assert!(init.status.success(), "{init:?}");
        let agents = root.join("AGENTS.md");
        let version = |text: &str| format!("cyber_brain: \"{text}\"");
        let old = std::fs::read_to_string(&agents)
            .expect("contract")
            .replace(&version(bundled::bundled_version()), &version("0.1"));
        std::fs::write(&agents, format!("{old}\nMy own line\n")).expect("old contract");
        std::fs::write(root.join("System/scripts/brain.mjs"), "// an old kit\n").expect("old");

        upgrade(machine, &root, &detect(&root).expect("kit"), true).expect("upgrade");
        let kit = detect(&root).expect("kit");
        assert_eq!(kit.version, bundled::bundled_version());
        assert!(state_of(machine, &root, &kit).expect("state").is_trusted());
        let contract = std::fs::read_to_string(&agents).expect("contract");
        assert!(contract.contains("My own line"));

        // Taken back, it stays so: an upgrade is not a new yes.
        let trusted = || state_of(machine, &root, &kit).expect("state").is_trusted();
        disallow(machine, &root, true, &[]).expect("untrust");
        upgrade(machine, &root, &kit, true).expect("upgrade again");
        assert!(!trusted());
        allow(machine, &root, &kit, true, &[]).expect("allow");
        assert!(trusted());

        std::fs::remove_file(&agents).expect("no contract");
        disallow(machine, &root, true, &[]).expect("untrust with no kit");
        std::fs::write(&agents, contract).expect("contract");
        assert!(!trusted());
    }
}
