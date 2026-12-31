//! The permission for the vault's memory script, through the real binary.
#![cfg(unix)]

mod common;

use std::fs;
use std::path::Path;

use common::*;

/// `kore --json brain …` on a machine whose home folder is `home`.
fn brain(fixture: &Fixture, home: &Path, args: &[&str]) -> serde_json::Value {
    let args = [&["--json", "brain"], args].concat();
    let config = home.join("config");
    let output = kore_env(
        fixture,
        &args,
        &[("HOME", home), ("XDG_CONFIG_HOME", &config)],
    );
    assert!(output.status.success(), "{args:?}: {}", stderr(&output));
    json(&output)
}

#[test]
fn an_answer_that_came_with_the_vault_is_not_the_users() {
    let fixture = graph();
    let home = tempfile::tempdir().unwrap();
    let home = home.path();
    fixture.write_note("AGENTS.md", "---\ncyber_brain: \"0.1\"\n---\n# Vault\n");
    let script = "System/scripts/brain.mjs";
    fixture.write_note(script, "console.log('stored')\n");
    let state = |args: &[&str]| brain(&fixture, home, args)["trust"].clone();
    let planted = |text: &str| fixture.write_note(".kore/kit-trust.json", text);
    let digest_now = || {
        brain(&fixture, home, &[])["digest"]
            .as_str()
            .unwrap()
            .to_string()
    };

    // Someone who can push to the vault's repository sends their own answer.
    planted(&format!("{{\"digest\":\"{}\"}}", digest_now()));
    assert_eq!(state(&[]), "new");

    assert_eq!(state(&["trust"]), "trusted");
    assert_eq!(state(&["untrust"]), "new");
    fixture.write_note(script, "console.log('another script')\n");
    planted(&format!("{{\"digest\":\"{}\"}}", digest_now()));
    assert_eq!(state(&[]), "new", "a permission taken back stays so");
    assert!(
        fs::read_dir(home).unwrap().next().is_some(),
        "kept outside the vault"
    );
}
