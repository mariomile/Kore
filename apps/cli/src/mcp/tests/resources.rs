//! Resources, instructions and prompts.

use super::*;

/// Answers each subcommand from a canned table; anything missing fails
/// the way a missing note does.
struct Canned {
    outputs: Vec<(&'static str, Value)>,
    calls: RefCell<Vec<Vec<String>>>,
}

impl Canned {
    fn new(outputs: Vec<(&'static str, Value)>) -> Self {
        Self {
            outputs,
            calls: RefCell::default(),
        }
    }
}

impl Runner for &Canned {
    fn run(&self, args: &[String], _stdin: Option<&str>) -> RunOutput {
        self.calls.borrow_mut().push(args.to_vec());
        match self.outputs.iter().find(|(name, _)| *name == args[0]) {
            Some((_, output)) => RunOutput {
                success: true,
                text: output.to_string(),
            },
            None => RunOutput {
                success: false,
                text: format!("no note matching '{}'", args[args.len() - 1]),
            },
        }
    }
}

fn request(server: &Server<&Canned>, method: &str, params: Value) -> Value {
    server
        .handle(&json!({ "jsonrpc": "2.0", "id": 1, "method": method, "params": params }))
        .unwrap()
}

#[test]
fn resource_uris_are_the_apps_deep_links() {
    assert_eq!(
        note_uri("Projects/Q3 plan (draft).md"),
        "kore://note/Projects%2FQ3%20plan%20(draft).md"
    );
    assert_eq!(
        note_uri("notes/caffè.md"),
        "kore://note/notes%2Fcaff%C3%A8.md"
    );
    let decoded = decode_component("Projects%2FQ3%20plan%20(draft).md").unwrap();
    assert_eq!(decoded, "Projects/Q3 plan (draft).md");

    let argv = |uri: &str| match resource_target(uri) {
        Some(ResourceTarget::Note(args)) => Some(args),
        _ => None,
    };
    assert_eq!(
        argv("kore://note/notes%2Fcaff%C3%A8.md").unwrap(),
        ["show", "--", "notes/caffè.md"]
    );
    assert_eq!(
        argv("kore://note/01hzy3v9k2m4n6p8q0r2s4t6vw").unwrap(),
        ["show", "--", "01hzy3v9k2m4n6p8q0r2s4t6vw"]
    );
    assert_eq!(
        argv("kore://daily/2026-10-17").unwrap(),
        ["show", "--", "2026-10-17"]
    );
    assert_eq!(argv("kore://today").unwrap(), ["today"]);
    assert!(matches!(
        resource_target("kore://tasks"),
        Some(ResourceTarget::Tasks)
    ));
    assert!(matches!(
        resource_target("kore://guide"),
        Some(ResourceTarget::Guide)
    ));
    assert!(resource_target("kore://note/").is_none());
    assert!(
        resource_target("kore://note/%E2%28").is_none(),
        "invalid UTF-8"
    );
    assert!(resource_target("kore://search?q=x").is_none());
    assert!(resource_target("file:///etc/passwd").is_none());
}

#[test]
fn resources_list_pages_through_every_note_newest_first() {
    let notes: Vec<Value> = (0..RESOURCE_PAGE + 2)
        .map(|index| json!({ "path": format!("notes/{index}.md"), "title": format!("N{index}") }))
        .collect();
    let canned = Canned::new(vec![("list", json!({ "stale": false, "notes": notes }))]);
    let server = Server::new(&canned, true);

    let first = request(&server, "resources/list", json!({}));
    let resources = first["result"]["resources"].as_array().unwrap();
    assert_eq!(
        resources.len(),
        3 + RESOURCE_PAGE,
        "today, tasks and the guide lead page one"
    );
    assert_eq!(resources[0]["uri"], "kore://today");
    assert_eq!(resources[3]["uri"], "kore://note/notes%2F0.md");
    assert_eq!(resources[3]["title"], "N0");
    assert_eq!(first["result"]["nextCursor"], RESOURCE_PAGE.to_string());

    let second = request(
        &server,
        "resources/list",
        json!({ "cursor": first["result"]["nextCursor"] }),
    );
    let resources = second["result"]["resources"].as_array().unwrap();
    assert_eq!(resources.len(), 2);
    assert_eq!(
        resources[1]["name"],
        format!("notes/{}.md", RESOURCE_PAGE + 1)
    );
    assert!(second["result"].get("nextCursor").is_none());

    let bad = request(&server, "resources/list", json!({ "cursor": "x" }));
    assert_eq!(bad["error"]["code"], -32602);
}

#[test]
fn instructions_carry_the_vaults_own_contract() {
    let without = Canned::new(vec![("guide", json!({ "contract": null, "map": {} }))]);
    let init = request(&Server::new(&without, true), "initialize", json!({}));
    assert_eq!(init["result"]["instructions"], INSTRUCTIONS);

    let with = Canned::new(vec![(
        "guide",
        json!({ "contract": { "path": "AGENTS.md", "text": "Decisions go in _system/memory/decisions/.", "truncated": false }, "map": {} }),
    )]);
    let init = request(&Server::new(&with, true), "initialize", json!({}));
    let instructions = init["result"]["instructions"].as_str().unwrap();
    assert!(instructions.starts_with(INSTRUCTIONS));
    assert!(instructions.contains("own agent contract, AGENTS.md"));
    assert!(instructions.ends_with("Decisions go in _system/memory/decisions/."));
}

#[test]
fn resources_read_answers_with_the_uri_it_was_asked_for() {
    let canned = Canned::new(vec![(
        "show",
        json!({ "date": null, "path": "notes/a.md", "title": "A", "content": "# A\nbody\n" }),
    )]);
    let server = Server::new(&canned, false);
    let uri = "kore://note/01hzy3v9k2m4n6p8q0r2s4t6vw";
    let read = request(&server, "resources/read", json!({ "uri": uri }));
    let contents = &read["result"]["contents"][0];
    assert_eq!(contents["uri"], uri);
    assert_eq!(contents["mimeType"], "text/markdown");
    assert_eq!(contents["text"], "# A\nbody\n");

    let missing = request(&server, "resources/read", json!({ "uri": "kore://today" }));
    assert_eq!(missing["error"]["code"], RESOURCE_NOT_FOUND);
    let unknown = request(
        &server,
        "resources/read",
        json!({ "uri": "https://example.com" }),
    );
    assert_eq!(unknown["error"]["code"], RESOURCE_NOT_FOUND);
}

#[test]
fn prompts_survive_read_only_and_embed_the_notes_they_review() {
    let canned = Canned::new(vec![
        (
            "show",
            json!({ "date": null, "path": "notes/acme.md", "title": "Acme", "content": "# Acme\n" }),
        ),
        (
            "links",
            json!({ "path": "notes/acme.md", "stale": false, "links": [
                { "target": "Bob", "path": "people/bob.md", "title": "Bob" },
                { "target": "Ghost", "path": null, "title": null }
            ] }),
        ),
        (
            "backlinks",
            json!({ "path": "notes/acme.md", "title": "Acme", "stale": false, "backlinks": [] }),
        ),
    ]);
    let server = Server::new(&canned, true);
    let listed = request(&server, "prompts/list", json!({}));
    let names: Vec<&str> = listed["result"]["prompts"]
        .as_array()
        .unwrap()
        .iter()
        .map(|prompt| prompt["name"].as_str().unwrap())
        .collect();
    assert_eq!(names, ["daily_review", "weekly_review", "connect_note"]);

    let prompt = request(
        &server,
        "prompts/get",
        json!({ "name": "connect_note", "arguments": { "note": "Acme" } }),
    );
    let messages = prompt["result"]["messages"].as_array().unwrap();
    assert_eq!(messages[0]["content"]["type"], "resource");
    assert_eq!(
        messages[0]["content"]["resource"]["uri"],
        "kore://note/notes%2Facme.md"
    );
    let neighbours = messages[1]["content"]["text"].as_str().unwrap();
    assert!(neighbours.contains("- Bob (kore://note/people%2Fbob.md)"));
    assert!(
        !neighbours.contains("Ghost"),
        "unresolved links are not notes"
    );
    assert!(neighbours.contains("linked from:\n(none)"));
    assert_eq!(
        canned.calls.borrow()[1],
        ["links", "--", "notes/acme.md"],
        "neighbours are read by the resolved path"
    );

    let no_note = request(
        &server,
        "prompts/get",
        json!({ "name": "connect_note", "arguments": {} }),
    );
    assert_eq!(no_note["error"]["code"], -32602);
    let unknown = request(&server, "prompts/get", json!({ "name": "nope" }));
    assert_eq!(unknown["error"]["code"], -32602);
}

#[test]
fn a_review_without_its_daily_note_still_has_something_to_say() {
    let canned = Canned::new(vec![("tasks", json!({ "stale": false, "tasks": [] }))]);
    let server = Server::new(&canned, false);
    let prompt = request(
        &server,
        "prompts/get",
        json!({ "name": "daily_review", "arguments": { "date": "2026-10-16" } }),
    );
    let messages = prompt["result"]["messages"].as_array().unwrap();
    assert!(messages[0]["content"]["text"]
        .as_str()
        .unwrap()
        .starts_with("There is no daily note to review for 2026-10-16"));
    assert_eq!(messages[1]["content"]["resource"]["uri"], "kore://tasks");
    assert_eq!(messages.len(), 3);

    let weekly = request(&server, "prompts/get", json!({ "name": "weekly_review" }));
    assert!(weekly["result"]["messages"].as_array().unwrap().len() >= 2);
}

#[test]
fn the_weekly_review_says_when_the_changed_list_is_cut_short() {
    let now = jiff::Timestamp::now().to_string();
    let notes: Vec<Value> = (0..=WEEKLY_CHANGED_CAP)
        .map(|index| {
            json!({ "path": format!("notes/{index}.md"), "title": format!("N{index}"),
                              "kind": "note", "updatedAt": now })
        })
        .chain([
            json!({ "path": "notes/old.md", "title": "Old", "kind": "note",
                        "updatedAt": "2020-01-01T00:00:00Z" }),
        ])
        .collect();
    let canned = Canned::new(vec![("list", json!({ "stale": false, "notes": notes }))]);
    let server = Server::new(&canned, true);
    let weekly = request(&server, "prompts/get", json!({ "name": "weekly_review" }));
    let changed = weekly["result"]["messages"][0]["content"]["text"]
        .as_str()
        .unwrap();
    assert_eq!(changed.matches("\n- N").count(), WEEKLY_CHANGED_CAP);
    assert!(changed.contains("more changed this week"));
    assert!(!changed.contains("Old"));
}
