//! `kore sync [--sources] [--confirm-deletions]`: one pass between the clone
//! and its remote, and with `--sources` the connectors' run and another pass.

use std::path::Path;

use super::output::print_json;
use crate::error::CliError;
use crate::mcp::ProcessRunner;
use crate::vault_sync::{SyncReport, VaultSync};

/// Sync the clone at `root` once.
pub fn run(
    root: &Path,
    sources: bool,
    confirm_deletions: bool,
    json: bool,
) -> Result<(), CliError> {
    let runner = ProcessRunner {
        exe: std::env::current_exe()?,
        graph: root.to_path_buf(),
        records: false,
    };
    let sync = VaultSync::open(root, runner, Default::default())?;
    let first = if confirm_deletions {
        sync.sync_confirming_deletions()?
    } else {
        sync.sync()?
    };
    if !sources {
        return if json {
            print_json(&first)
        } else {
            print_text(&first)
        };
    }
    // Before the connectors run: whatever they do, this has happened.
    if !json {
        print_or_warn(&first);
    }
    let (later, outcome) = pull_sources(&sync, root);
    if json {
        print_json(&first.then(later))?;
    } else if outcome.is_ok() {
        return print_text(&later);
    } else {
        print_or_warn(&later);
    }
    outcome
}

/// Run the connectors as a journaled write like an agent's: committed, pushed,
/// and run again over the same window if another device's push wins the race.
fn pull_sources(
    sync: &VaultSync<ProcessRunner>,
    root: &Path,
) -> (SyncReport, Result<(), CliError>) {
    let (output, report) = sync.run_reporting(&super::sources::replay_args(root));
    eprintln!("{}", output.text.trim_end());
    if !output.success {
        // A run repeated on top of another device's push can be refused too.
        let failed = if report.dropped.iter().any(|what| what.contains("sources")) {
            "kore sources failed; what it pulled is not in the vault, but on the branch named above"
        } else {
            "kore sources failed; what it pulled before is committed"
        };
        return (report, Err(CliError::runtime(failed)));
    }
    match sync.sync() {
        Ok(last) => (report.then(last), Ok(())),
        Err(err) => (report, Err(err)),
    }
}

/// Say what a pass did; one that did not reach the remote is an error.
fn print_text(report: &SyncReport) -> Result<(), CliError> {
    for dropped in &report.dropped {
        eprintln!("kore: not on the remote: {dropped}");
    }
    if let Some(offline) = &report.offline {
        return Err(CliError::runtime(format!("remote unreachable: {offline}")));
    }
    if let Some(paused) = &report.paused {
        return Err(CliError::runtime(paused.message()));
    }
    println!(
        "Pulled {}, pushed {}, replayed {} commit(s){}.",
        report.pulled,
        report.pushed,
        report.replayed,
        if report.reindexed {
            "; index refreshed"
        } else {
            ""
        }
    );
    if let Some(line) = report.unpublished_line() {
        println!("{line}.");
    }
    Ok(())
}

/// [`print_text`] for a pass that is not the command's last word.
fn print_or_warn(report: &SyncReport) {
    if let Err(err) = print_text(report) {
        eprintln!("kore: {err}");
    }
}
