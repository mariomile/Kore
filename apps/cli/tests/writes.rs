//! Integration tests for the CLI's structured writes (Plan 30): `set`,
//! `tag`/`untag`, `done`, `append`, typed `new`, and `capture --stdin`, run
//! against the real binary and fixture graphs.

mod common;

use std::fs;

use common::*;

#[test]
fn set_writes_typed_values_through_the_tag_schema_and_keeps_the_rest() {
    let fixture = graph();
    fixture.write_note(
        "notes/dune.md",
        "---\n# identity\nid: 01abc\nrating: 2\ndraft: yes\n---\n# Dune\n\nBody stays.\n\n#book\n",
    );
    fixture.write_note("notes/secret.md", "---\nprivate: true\n---\n# S\n#book\n");
    fixture.build_index();
    fixture.insert_tag("notes/dune.md", "book");
    fixture.insert_tag("notes/secret.md", "book");
    fixture.insert_tag_type("book", BOOK_SCHEMA);

    let value = json(&kore(
        &fixture,
        &[
            "set",
            "Dune",
            "rating=4",
            "read=yes",
            "read-on=2026-01-02",
            "author=Frank Herbert",
            "genres=scifi, classic",
            "note=Plain: text",
            "--unset",
            "draft",
            "--json",
        ],
    ));
    assert_eq!(value["path"], "notes/dune.md");
    assert_eq!(
        value["set"],
        serde_json::json!({
            "rating": 4, "read": true, "read-on": "2026-01-02",
            "author": "[[Frank Herbert]]", "genres": ["scifi", "classic"], "note": "Plain: text"
        })
    );
    assert_eq!(value["unset"], serde_json::json!(["draft"]));
    assert_eq!(
        read(&fixture, "notes/dune.md"),
        "---\n# identity\nid: 01abc\nrating: 4\nread: true\nread-on: 2026-01-02\n\
         author: \"[[Frank Herbert]]\"\ngenres:\n  - scifi\n  - classic\nnote: \"Plain: text\"\n---\n\
         # Dune\n\nBody stays.\n\n#book\n"
    );
    // The written values read back typed through the CLI's own reader.
    let properties = json(&kore(&fixture, &["properties", "Dune", "--json"]));
    assert_eq!(properties["properties"]["rating"], 4);
    assert_eq!(properties["properties"]["read"], true);
    assert!(properties["properties"].get("draft").is_none());

    let bad_rating = kore(&fixture, &["set", "Dune", "rating=9"]);
    assert_eq!(bad_rating.status.code(), Some(2));
    let reserved = kore(&fixture, &["set", "Dune", "private=true"]);
    assert_eq!(reserved.status.code(), Some(2));
    let view_only = kore(&fixture, &["set", "Dune", "pages=3"]);
    assert_eq!(view_only.status.code(), Some(2));
    assert!(stderr(&view_only).contains("computed"));
    let private = kore(&fixture, &["set", "notes/secret.md", "rating=1"]);
    assert_eq!(private.status.code(), Some(3));
    assert!(read(&fixture, "notes/secret.md").contains("private: true\n---\n# S"));

    // No index: still writes, as text, with a warning.
    fs::remove_file(fixture.root().join(".kore/index.sqlite")).unwrap();
    let untyped = kore(&fixture, &["set", "notes/dune.md", "year=1965", "--json"]);
    assert_eq!(untyped.status.code(), Some(0));
    assert!(stderr(&untyped).contains("no index"));
    assert_eq!(json(&untyped)["set"]["year"], "1965");
    assert!(read(&fixture, "notes/dune.md").contains("year: \"1965\"\n"));
}

#[test]
fn tag_appends_a_trailing_line_and_stamps_created_and_untag_removes_only_that() {
    let fixture = graph();
    fixture.write_note("notes/dune.md", "---\nid: 01abc\n---\n# Dune\n\nBody.\n");
    fixture.write_note("notes/emma.md", "# Emma\nA #book about manners.\n");
    fixture.build_index();
    fixture.insert_tag_type("book", BOOK_SCHEMA);

    let value = json(&kore(&fixture, &["tag", "Dune", "#Book", "--json"]));
    assert_eq!(value["added"], true);
    let today = kore_cli::paths::today_date();
    assert_eq!(value["stamped"]["added"], today);
    assert_eq!(
        read(&fixture, "notes/dune.md"),
        format!("---\nid: 01abc\nadded: {today}\n---\n# Dune\n\nBody.\n\n#Book\n")
    );
    let again = json(&kore(&fixture, &["tag", "Dune", "book", "--json"]));
    assert_eq!(again["added"], false, "idempotent: {again}");
    assert_eq!(again["stamped"], serde_json::json!({}));

    let removed = json(&kore(&fixture, &["untag", "Dune", "book", "--json"]));
    assert_eq!(removed["removed"], true);
    assert_eq!(
        read(&fixture, "notes/dune.md"),
        format!("---\nid: 01abc\nadded: {today}\n---\n# Dune\n\nBody.\n")
    );
    let absent = json(&kore(&fixture, &["untag", "Dune", "book", "--json"]));
    assert_eq!(absent["removed"], false);

    let inline = kore(&fixture, &["untag", "Emma", "book"]);
    assert_eq!(inline.status.code(), Some(1));
    assert!(stderr(&inline).contains("inline"));
    assert_eq!(
        read(&fixture, "notes/emma.md"),
        "# Emma\nA #book about manners.\n"
    );

    let bad = kore(&fixture, &["tag", "Dune", "2nd"]);
    assert_eq!(bad.status.code(), Some(2));

    // Frontmatter `tags:` is membership too: no body line, and untag drops it.
    fixture.write_note(
        "notes/arrival.md",
        "---\ntags:\n  - type/film\n  - \"#Book\"\n---\n# Arrival\n",
    );
    let declared = json(&kore(
        &fixture,
        &["tag", "notes/arrival.md", "book", "--json"],
    ));
    assert_eq!(declared["added"], false, "already declared: {declared}");
    // Already in the tag: nothing joins, so nothing is stamped, not even
    // the `created` field it lacks.
    assert_eq!(declared["stamped"], serde_json::json!({}), "{declared}");
    assert!(!read(&fixture, "notes/arrival.md").contains("added:"));
    let cleared = json(&kore(
        &fixture,
        &["untag", "notes/arrival.md", "book", "--json"],
    ));
    assert_eq!(cleared["removed"], true);
    let arrival = read(&fixture, "notes/arrival.md");
    assert!(arrival.contains("tags:\n  - type/film\n"), "{arrival}");
    assert!(
        !arrival.contains("Book") && !arrival.contains("#book"),
        "{arrival}"
    );
}

#[test]
fn done_toggles_the_marker_by_text_and_refuses_ambiguity_or_drift() {
    let fixture = graph();
    fixture.write_note(
        "notes/project.md",
        "# Project\n+ [ ] pay bill\n+ [ ] call Ann\n  - [ ] call Ann again\n+ [x] shipped\n",
    );
    fixture.write_note("daily/2026-06-11.md", "- [ ] pay bill\n");
    fixture.build_index();
    fixture.insert_task("notes/project.md", 12, "pay bill", false, None, None);
    fixture.insert_task("notes/project.md", 27, "call Ann", false, None, None);
    fixture.insert_task("notes/project.md", 44, "call Ann again", false, None, None);
    fixture.insert_task("daily/2026-06-11.md", 2, "pay bill", false, None, None);
    fixture.index_conn()
        .execute(
            "INSERT INTO tasks(note_path, marker_offset, text, raw, checked) VALUES('notes/project.md', 65, 'shipped', '[x] shipped', 1)",
            [],
        )
        .unwrap();

    let ambiguous = kore(&fixture, &["done", "pay bill"]);
    assert_eq!(ambiguous.status.code(), Some(3));
    assert!(stderr(&ambiguous).contains("daily/2026-06-11.md\tpay bill"));

    let value = json(&kore(
        &fixture,
        &["done", "pay bill", "--in", "Project", "--json"],
    ));
    assert_eq!(
        value,
        serde_json::json!({"path": "notes/project.md", "text": "pay bill", "checked": true})
    );
    // Exact match beats the substring match; only the marker changed.
    let value = json(&kore(&fixture, &["done", "Call Ann", "--json"]));
    assert_eq!(value["text"], "call Ann");
    assert_eq!(
        read(&fixture, "notes/project.md"),
        "# Project\n+ [x] pay bill\n+ [x] call Ann\n  - [ ] call Ann again\n+ [x] shipped\n"
    );
    let undone = json(&kore(&fixture, &["done", "shipped", "--undo", "--json"]));
    assert_eq!(undone["checked"], false);
    assert!(read(&fixture, "notes/project.md").contains("+ [ ] shipped\n"));

    // The line moved: still found when it is the unique match…
    fixture.write_note(
        "notes/project.md",
        "# Project\nIntro line.\n+ [x] pay bill\n+ [x] call Ann\n  - [ ] call Ann again\n+ [ ] shipped\n",
    );
    let moved = json(&kore(&fixture, &["done", "again", "--json"]));
    assert_eq!(moved["text"], "call Ann again");
    assert!(read(&fixture, "notes/project.md").contains("  - [x] call Ann again\n"));
    // …and refused when it is gone.
    fixture.write_note("notes/project.md", "# Project\n+ [ ] something else\n");
    // (The index still lists `shipped` as done — the CLI never re-indexes.)
    let drifted = kore(&fixture, &["done", "shipped", "--undo"]);
    assert_eq!(drifted.status.code(), Some(1));
    assert!(stderr(&drifted).contains("no longer matches"));

    let nothing = kore(&fixture, &["done", "nope"]);
    assert_eq!(nothing.status.code(), Some(3));
}

#[test]
fn append_adds_a_block_and_creates_dailies_and_capture_reads_stdin() {
    let fixture = graph();
    fixture.write_note("notes/dune.md", "# Dune\n\nBody.\n");
    fixture.write_note("notes/secret.md", "---\nprivate: true\n---\n# S\n");

    let value = json(&kore_stdin(
        &fixture,
        &["append", "Dune", "--stdin", "--json"],
        "## Notes\n\n- one\n- two\n",
    ));
    assert_eq!(value["path"], "notes/dune.md");
    assert_eq!(value["created"], false);
    assert_eq!(
        read(&fixture, "notes/dune.md"),
        "# Dune\n\nBody.\n\n## Notes\n\n- one\n- two\n"
    );

    let daily = json(&kore(
        &fixture,
        &["append", "2026-06-11", "First entry", "--json"],
    ));
    assert_eq!(daily["created"], true);
    assert_eq!(daily["date"], "2026-06-11");
    assert_eq!(read(&fixture, "daily/2026-06-11.md"), "First entry\n");

    let private = kore(&fixture, &["append", "notes/secret.md", "x"]);
    assert_eq!(private.status.code(), Some(3));
    let missing = kore(&fixture, &["append", "Nope", "x"]);
    assert_eq!(missing.status.code(), Some(3));
    let empty = kore_stdin(&fixture, &["append", "Dune", "--stdin"], "  \n");
    assert_eq!(empty.status.code(), Some(2));

    let captured = json(&kore_stdin(
        &fixture,
        &["capture", "--stdin", "--to", "Dune", "--json"],
        "from\nstdin\n",
    ));
    assert_eq!(captured["item"], "- from stdin");
    assert!(read(&fixture, "notes/dune.md").ends_with("- two\n- from stdin\n"));
}

#[test]
fn new_with_tags_and_sets_births_a_typed_row() {
    let fixture = graph();
    fixture.write_note("templates/book.md", "---\nid: t\n---\nRating: {{title}}\n");
    fixture.build_index();
    fixture.insert_tag_type(
        "book",
        r#"{"properties":[{"name":"Rating","key":"rating","type":"rating"},{"name":"Added","key":"added","type":"created","start":{"kind":"today"}}],"template":"templates/book.md"}"#,
    );

    let value = json(&kore(
        &fixture,
        &[
            "new",
            "Left Hand",
            "--tag",
            "#book",
            "--tag",
            "idea",
            "--set",
            "rating=5",
            "--json",
        ],
    ));
    assert_eq!(value["path"], "notes/left-hand.md");
    assert_eq!(value["tags"], serde_json::json!(["book", "idea"]));
    let today = kore_cli::paths::today_date();
    assert_eq!(
        value["properties"],
        serde_json::json!({"rating": 5, "added": today})
    );
    assert_eq!(
        read(&fixture, "notes/left-hand.md"),
        format!("---\nrating: 5\nadded: {today}\n---\n# Left Hand\n\nRating: Left Hand\n\n#book\n\n#idea\n")
    );

    let from_stdin = json(&kore_stdin(
        &fixture,
        &["new", "Plain", "--stdin", "--json"],
        "Some body.\n",
    ));
    assert_eq!(from_stdin["properties"], serde_json::json!({}));
    assert_eq!(read(&fixture, "notes/plain.md"), "# Plain\n\nSome body.\n");

    let bad = kore(
        &fixture,
        &["new", "Bad", "--tag", "book", "--set", "rating=nine"],
    );
    assert_eq!(bad.status.code(), Some(2));
    assert!(!fixture.root().join("notes/bad.md").exists());
}

#[test]
fn set_handles_zero_indent_block_sequences_and_refuses_conflicting_flags() {
    let fixture = graph();
    fixture.write_note(
        "notes/seq.md",
        "---\ntitle: Seq\ngenres:\n- a\n- b\n---\n# Seq\n",
    );

    let removed = kore(&fixture, &["set", "notes/seq.md", "--unset", "genres"]);
    assert_eq!(removed.status.code(), Some(0), "{}", stderr(&removed));
    assert_eq!(
        read(&fixture, "notes/seq.md"),
        "---\ntitle: Seq\n---\n# Seq\n"
    );

    fixture.write_note(
        "notes/seq.md",
        "---\ntitle: Seq\ngenres:\n- a\n- b\n---\n# Seq\n",
    );
    let replaced = kore(&fixture, &["set", "notes/seq.md", "genres=noir"]);
    assert_eq!(replaced.status.code(), Some(0), "{}", stderr(&replaced));
    assert_eq!(
        read(&fixture, "notes/seq.md"),
        "---\ntitle: Seq\ngenres: noir\n---\n# Seq\n"
    );

    let conflict = kore(
        &fixture,
        &["set", "notes/seq.md", "genres=x", "--unset", "genres"],
    );
    assert_eq!(conflict.status.code(), Some(2));
    assert_eq!(
        read(&fixture, "notes/seq.md"),
        "---\ntitle: Seq\ngenres: noir\n---\n# Seq\n"
    );
}

#[test]
fn done_never_toggles_a_task_sample_inside_a_code_fence() {
    let fixture = graph();
    fixture.write_note(
        "notes/tasks.md",
        "# Tasks\n+ [ ] something else\n\nExample:\n```md\n+ [ ] pay bill\n```\n",
    );
    fixture.build_index();
    // A drifted index still lists the real task that the user edited away.
    fixture.insert_task("notes/tasks.md", 10, "pay bill", false, None, None);

    let drifted = kore(&fixture, &["done", "pay bill"]);
    assert_eq!(drifted.status.code(), Some(1), "{}", stderr(&drifted));
    assert!(stderr(&drifted).contains("no longer matches"));
    assert!(read(&fixture, "notes/tasks.md").contains("```md\n+ [ ] pay bill\n```"));
}

#[test]
fn values_a_command_cannot_honour_are_usage_errors() {
    let fixture = graph();
    fixture.write_note("notes/a.md", "# A\n");
    fixture.build_index();
    assert_eq!(
        kore(&fixture, &["list", "--kind", "page"]).status.code(),
        Some(2)
    );
    assert_eq!(kore(&fixture, &["new", "   "]).status.code(), Some(2));
    assert_eq!(kore(&fixture, &["set", "A"]).status.code(), Some(2));
}

#[test]
fn a_note_created_after_indexing_resolves_by_title_and_its_task_ticks_by_in() {
    let fixture = graph();
    fixture.write_note("notes/old.md", "# Old\n");
    fixture.build_index();

    // Created after the index was built: the index knows nothing about it.
    let created = json(&kore(&fixture, &["new", "Fresh Note", "--json"]));
    assert_eq!(created["path"], "notes/fresh-note.md");
    let shown = kore(&fixture, &["show", "Fresh Note"]);
    assert_eq!(shown.status.code(), Some(0), "{}", stderr(&shown));
    assert!(!stderr(&shown).contains("did you mean"));

    let captured = kore(
        &fixture,
        &["capture", "--task", "call Ann", "--to", "Fresh Note"],
    );
    assert_eq!(captured.status.code(), Some(0));
    let done = json(&kore(
        &fixture,
        &["done", "call ann", "--in", "Fresh Note", "--json"],
    ));
    assert_eq!(done["checked"], true);
    assert!(read(&fixture, "notes/fresh-note.md").ends_with("+ [x] call Ann\n"));
    let undone = json(&kore(
        &fixture,
        &["done", "call Ann", "--in", "Fresh Note", "--undo", "--json"],
    ));
    assert_eq!(undone["checked"], false);

    // Graph-wide, the index is still the source and still required.
    let graph_wide = kore(&fixture, &["done", "call Ann"]);
    assert_eq!(graph_wide.status.code(), Some(3), "{}", stderr(&graph_wide));
    fs::remove_file(fixture.root().join(".kore/index.sqlite")).unwrap();
    assert_eq!(kore(&fixture, &["done", "call Ann"]).status.code(), Some(4));
    assert_eq!(
        kore(&fixture, &["done", "call Ann", "--in", "Fresh Note"])
            .status
            .code(),
        Some(0)
    );
}

#[test]
fn a_write_for_an_agent_is_journaled_and_a_plain_write_is_not() {
    let fixture = graph();
    fixture.write_note("notes/dune.md", "# Dune\n");
    let journal = fixture.root().join(".kore/agent-writes.jsonl");

    assert_eq!(
        kore(&fixture, &["append", "Dune", "by hand"]).status.code(),
        Some(0)
    );
    assert!(!journal.exists());

    let output = std::process::Command::new(env!("CARGO_BIN_EXE_kore"))
        .args(["append", "2026-06-11", "from grok"])
        .current_dir(fixture.root())
        .env_remove("KORE_GRAPH")
        .env("KORE_AGENT", "Grok")
        .env("KORE_AGENT_EMAIL", "grok@agents.kore")
        .env("KORE_AGENT_GRAPH", fixture.root())
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(0));
    let line: serde_json::Value =
        serde_json::from_str(fs::read_to_string(&journal).unwrap().trim()).unwrap();
    assert_eq!(line["agent"], "Grok");
    assert_eq!(line["email"], "grok@agents.kore");
    assert_eq!(line["path"], "daily/2026-06-11.md");
    assert!(line["at"].as_u64().unwrap() > 0);
    assert!(line.get("why").is_none());

    // `kore mcp` passes the reason the agent gave as `--why`, after the subcommand.
    fs::remove_file(&journal).unwrap();
    let output = std::process::Command::new(env!("CARGO_BIN_EXE_kore"))
        .args([
            "append",
            "--why=Logged the\n call",
            "--",
            "Dune",
            "from grok",
        ])
        .current_dir(fixture.root())
        .env_remove("KORE_GRAPH")
        .env("KORE_AGENT", "Grok")
        .env("KORE_AGENT_EMAIL", "grok@agents.kore")
        .env("KORE_AGENT_GRAPH", fixture.root())
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(0), "{}", stderr(&output));
    let line: serde_json::Value =
        serde_json::from_str(fs::read_to_string(&journal).unwrap().trim()).unwrap();
    assert_eq!(line["why"], "Logged the call");
}

#[test]
fn an_agent_tool_call_logs_what_it_read_and_the_lines_it_changed() {
    let fixture = graph();
    fixture.write_note("notes/dune.md", "# Dune\n\n- first\n");
    let log = fixture.root().join(".kore/agent-activity.jsonl");
    let as_agent = |args: &[&str]| {
        std::process::Command::new(env!("CARGO_BIN_EXE_kore"))
            .args(args)
            .current_dir(fixture.root())
            .env_remove("KORE_GRAPH")
            .env("KORE_AGENT", "MCP")
            .env("KORE_AGENT_EMAIL", "mcp@agents.kore")
            .env("KORE_AGENT_GRAPH", fixture.root())
            .env("KORE_AGENT_CLIENT", "claude-code")
            .output()
            .unwrap()
    };

    assert_eq!(kore(&fixture, &["show", "Dune"]).status.code(), Some(0));
    assert!(!log.exists(), "the owner's own reads are not logged");

    assert_eq!(as_agent(&["show", "Dune"]).status.code(), Some(0));
    assert_eq!(
        as_agent(&["append", "Dune", "second"]).status.code(),
        Some(0)
    );
    let events: Vec<serde_json::Value> = fs::read_to_string(&log)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    assert_eq!(events.len(), 2);
    assert_eq!(events[0]["kind"], "read");
    assert_eq!(events[0]["path"], "notes/dune.md");
    assert_eq!(events[0]["client"], "claude-code");
    assert_eq!(events[1]["kind"], "write");
    assert_eq!(events[1]["agent"], "MCP");
    assert_eq!(events[1]["created"], false);
    assert_eq!(events[1]["removed"], "");
    assert!(events[1]["added"].as_str().unwrap().contains("second"));
    assert_eq!(events[1]["contextBefore"], "- first\n");
}

#[test]
fn an_agent_asks_the_app_to_show_a_passage_it_quoted_exactly() {
    let fixture = graph();
    fixture.write_note("notes/dune.md", "# Dune\n\n- first line\n  of the plan\n");
    let log = fixture.root().join(".kore/agent-activity.jsonl");
    let as_agent = |args: &[&str]| {
        std::process::Command::new(env!("CARGO_BIN_EXE_kore"))
            .args(args)
            .current_dir(fixture.root())
            .env_remove("KORE_GRAPH")
            .env("KORE_AGENT", "MCP")
            .env("KORE_AGENT_EMAIL", "mcp@agents.kore")
            .env("KORE_AGENT_GRAPH", fixture.root())
            .output()
            .unwrap()
    };

    let owner = kore(&fixture, &["open", "Dune", "--show"]);
    assert_eq!(owner.status.code(), Some(2), "only an agent's call shows");
    assert!(!log.exists());

    let misquoted = as_agent(&["open", "--show", "--highlight=second line", "Dune"]);
    assert_eq!(misquoted.status.code(), Some(2));
    assert!(String::from_utf8_lossy(&misquoted.stderr).contains("not in notes/dune.md"));
    assert!(!log.exists(), "a misquote shows nothing");

    let shown = as_agent(&[
        "open",
        "--show",
        "--highlight=first line of the plan",
        "Dune",
    ]);
    assert_eq!(shown.status.code(), Some(0));
    let event: serde_json::Value =
        serde_json::from_str(fs::read_to_string(&log).unwrap().trim()).unwrap();
    assert_eq!(event["kind"], "show");
    assert_eq!(event["path"], "notes/dune.md");
    assert_eq!(event["passages"][0], "first line of the plan");
    assert_eq!(event["title"], "Dune");
}
