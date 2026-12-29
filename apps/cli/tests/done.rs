//! `kore done` through the real binary and the core it runs. The rules are the
//! core's and tested there (`packages/core/src/headless/task-command.test.ts`);
//! these hold the command to them end to end. They need the core's script,
//! `pnpm --filter @kore/core build:indexer`: without it they pass on a machine
//! of yours and fail in CI.

mod common;

use std::path::{Path, PathBuf};
use std::process::{Command, Output};

use common::*;

fn core_script() -> Option<PathBuf> {
    let built =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../packages/core/dist/kore-indexer.mjs");
    let script = std::env::var_os("KORE_INDEXER")
        .map(PathBuf::from)
        .or(Some(built))
        .filter(|script| script.is_file());
    assert!(
        script.is_some() || std::env::var_os("CI").is_none(),
        "the core's script is not built"
    );
    script
}

fn done(fixture: &Fixture, script: &Path, agent: Option<&str>, args: &[&str]) -> Output {
    let mut command = Command::new(env!("CARGO_BIN_EXE_kore"));
    command
        .arg("done")
        .args(args)
        .current_dir(fixture.root())
        .env("KORE_INDEXER", script)
        .env_remove("KORE_GRAPH")
        .env_remove("KORE_AGENT")
        .env_remove("KORE_AGENT_EMAIL")
        .env_remove("KORE_AGENT_GRAPH");
    if let Some(agent) = agent {
        command
            .env("KORE_AGENT", agent)
            .env("KORE_AGENT_EMAIL", "grok@agents.kore");
    }
    command.output().unwrap()
}

#[test]
fn done_ticks_by_text_without_an_index_and_refuses_ambiguity() {
    let Some(script) = core_script() else { return };
    let fixture = graph();
    let project = "# Project\n+ [ ] pay bill\n+ [/] call Ann\n  - [ ] call Ann again\n+ [x] shipped\n\n```md\n+ [ ] sample\n```\n";
    fixture.write_note("notes/project.md", project);
    fixture.write_note("daily/2026-06-11.md", "- [ ] pay bill\n");
    fixture.write_note(
        "notes/secret.md",
        "---\nprivate: true\n---\n- [ ] hidden task\n",
    );
    let run = |args: &[&str]| done(&fixture, &script, None, args);

    let ambiguous = run(&["pay bill"]);
    assert_eq!(ambiguous.status.code(), Some(3));
    assert!(stderr(&ambiguous).contains("daily/2026-06-11.md\tpay bill"));
    assert_eq!(
        json(&run(&["pay bill", "--in", "Project", "--json"])),
        serde_json::json!({"path": "notes/project.md", "text": "pay bill", "checked": true})
    );
    // An exact match beats a partial one, and a task being done counts as open.
    assert_eq!(json(&run(&["Call Ann", "--json"]))["text"], "call Ann");
    assert_eq!(
        json(&run(&["shipped", "--undo", "--json"]))["checked"],
        false
    );
    assert_eq!(
        read(&fixture, "notes/project.md"),
        project
            .replace("[ ] pay bill", "[x] pay bill")
            .replace("[/] call Ann", "[x] call Ann")
            .replace("[x] shipped", "[ ] shipped")
    );
    for missing in ["nope", "sample", "hidden task"] {
        assert_eq!(run(&[missing]).status.code(), Some(3), "{missing}");
    }
    let private = run(&["hidden task", "--in", "notes/secret.md"]);
    assert_eq!(private.status.code(), Some(3));
}

#[test]
fn done_repeats_a_task_and_leaves_an_approval_to_the_user() {
    let Some(script) = core_script() else { return };
    let fixture = graph();
    fixture.write_note(
        "notes/a.md",
        "- [ ] Water [[2031-01-06]] @repeat(weekly)\n- [ ] Pay #approve\n",
    );
    let agent = done(&fixture, &script, Some("Grok"), &["pay"]);
    assert_eq!(agent.status.code(), Some(2), "{}", stderr(&agent));
    assert!(stderr(&agent).contains("Only the user can close \"Pay\""));
    let water = done(&fixture, &script, Some("Grok"), &["water"]);
    assert!(water.status.success(), "{}", stderr(&water));
    assert!(done(&fixture, &script, None, &["pay"]).status.success());
    assert_eq!(
        read(&fixture, "notes/a.md"),
        "- [x] Water [[2031-01-06]] @repeat(weekly)\n\
         - [ ] Water [[2031-01-13]] @repeat(weekly)\n- [x] Pay #approve\n"
    );
}

#[test]
fn undoing_a_repeating_task_takes_its_next_occurrence_back() {
    let Some(script) = core_script() else { return };
    let fixture = graph();
    let before = "- [ ] Water [[2031-01-06]] @repeat(weekly)\n";
    fixture.write_note("notes/a.md", before);
    assert!(done(&fixture, &script, None, &["water"]).status.success());
    let undone = done(&fixture, &script, None, &["water", "--undo"]);
    assert!(undone.status.success());
    assert_eq!(stderr(&undone), "");
    assert_eq!(read(&fixture, "notes/a.md"), before);

    let taken = "- [ ] Water [[2031-01-13]] @repeat(weekly) @ada\n";
    let done_before = before.replace("[ ]", "[x]");
    fixture.write_note("notes/a.md", &format!("{done_before}{taken}"));
    let undone = done(&fixture, &script, None, &["water", "--undo"]);
    assert!(undone.status.success());
    assert!(stderr(&undone).contains("next occurrence"));
    assert_eq!(read(&fixture, "notes/a.md"), format!("{before}{taken}"));
}
