use super::*;
use tempfile::{tempdir, TempDir};

/// A vault with the real, fully migrated index, two chats and a photo.
fn vault() -> TempDir {
    let dir = tempdir().unwrap();
    fs::create_dir_all(dir.path().join("notes")).unwrap();
    fs::write(dir.path().join("notes/open.md"), "synced").unwrap();
    fs::write(
        dir.path().join("notes/diary.md"),
        "---\nprivate: true\n---\n",
    )
    .unwrap();
    let conn = kore_index_schema::open_index_at(dir.path()).unwrap();
    conn.execute_batch(
        "INSERT INTO chat_conversations VALUES ('c1', 'First', 1, 2), ('c2', 'Second', 3, 4);
         INSERT INTO chat_messages VALUES
           ('m1', 'c1', 0, 'hi', '[]', '[]', '[]', 1),
           ('m2', 'c1', 1, 'again', '[]', '[]', '[]', 2),
           ('m3', 'c2', 0, 'other', '[]', '[]', '[]', 3);
         INSERT INTO index_meta (key, value) VALUES ('left', 'behind');",
    )
    .unwrap();
    let photos = dir.path().join(CHAT_ATTACHMENTS_DIR).join("c1");
    fs::create_dir_all(&photos).unwrap();
    fs::write(photos.join("a1.png"), "photo").unwrap();
    dir
}

fn hand(vault: &TempDir, leave: Option<&[&str]>) -> HandoffVault {
    HandoffVault {
        root: vault.path().to_string_lossy().into_owned(),
        name: "Notes".into(),
        leave: leave.map(|paths| paths.iter().map(|path| path.to_string()).collect()),
    }
}

fn settings() -> SettingsDoc {
    serde_json::from_str(r#"{"chatSystemPrompt":"Be brief"}"#).unwrap()
}

/// Every name in the container, so a leftover staging folder shows.
fn names(container: &TempDir) -> Vec<String> {
    let mut names: Vec<_> = fs::read_dir(container.path())
        .unwrap()
        .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

#[test]
fn hands_over_settings_chats_and_every_file_not_left_out() {
    let (container, vault) = (tempdir().unwrap(), vault());

    let handoff = write_handoff(
        container.path(),
        &settings(),
        &[hand(&vault, Some(&["notes/open.md"]))],
    )
    .unwrap();

    assert_eq!(
        handoff.vaults,
        [HandedVault {
            name: "Notes".into(),
            folder: "vaults/0".into(),
            conversations: 2,
            messages: 3,
            chat_attachments: 1,
            files: 1,
            left: 1,
            symlinks: 0,
        }]
    );
    let folder = container.path().join(HANDOFF_DIR);
    let stored: SettingsDoc =
        serde_json::from_slice(&fs::read(folder.join("settings.json")).unwrap()).unwrap();
    assert_eq!(stored, settings());
    let handed = folder.join("vaults/0");
    assert!(handed.join("notes/diary.md").is_file());
    assert!(!handed.join("notes/open.md").exists());
    assert_eq!(
        fs::read_to_string(handed.join(".kore/chat-attachments/c1/a1.png")).unwrap(),
        "photo"
    );
    assert_eq!(names(&container), [HANDOFF_DIR]);
}

#[test]
fn the_handed_database_holds_only_the_chats() {
    let (container, vault) = (tempdir().unwrap(), vault());
    write_handoff(container.path(), &settings(), &[hand(&vault, None)]).unwrap();

    let conn = Connection::open(
        container
            .path()
            .join(HANDOFF_DIR)
            .join("vaults/0")
            .join(INDEX),
    )
    .unwrap();
    let tables: Vec<String> = conn
        .prepare("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
        .unwrap()
        .query_map([], |row| row.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert_eq!(tables, ["chat_conversations", "chat_messages"]);
    let words: String = conn
        .query_row(
            "SELECT user_text FROM chat_messages WHERE id = 'm2'",
            [],
            |row| row.get(0),
        )
        .unwrap();
    assert_eq!(words, "again");
}

#[test]
fn chats_go_over_while_the_app_has_the_index_open() {
    let (container, vault) = (tempdir().unwrap(), vault());
    let writer = kore_index_schema::open_index_at(vault.path()).unwrap();
    writer
        .execute(
            "INSERT INTO chat_conversations VALUES ('c3', 'Now', 5, 6)",
            [],
        )
        .unwrap();

    let handoff = write_handoff(container.path(), &settings(), &[hand(&vault, None)]).unwrap();

    assert_eq!(handoff.vaults[0].conversations, 3);
}

#[test]
fn a_vault_that_lives_nowhere_else_goes_whole() {
    let (container, vault) = (tempdir().unwrap(), vault());
    fs::create_dir_all(vault.path().join(".obsidian")).unwrap();
    fs::write(vault.path().join(".obsidian/app.json"), "{}").unwrap();

    let handoff = write_handoff(container.path(), &settings(), &[hand(&vault, Some(&[]))]).unwrap();

    assert_eq!(handoff.vaults[0].files, 3);
    let handed = container.path().join(HANDOFF_DIR).join("vaults/0");
    assert!(handed.join("notes/open.md").is_file());
    assert!(handed.join(".obsidian/app.json").is_file());
}

#[test]
fn a_vault_without_an_index_or_from_before_chats_hands_over_no_chats() {
    let (container, bare, old) = (tempdir().unwrap(), tempdir().unwrap(), tempdir().unwrap());
    fs::create_dir_all(old.path().join(".kore")).unwrap();
    Connection::open(old.path().join(INDEX))
        .unwrap()
        .execute_batch("CREATE TABLE notes (id TEXT)")
        .unwrap();

    let handoff = write_handoff(
        container.path(),
        &settings(),
        &[hand(&bare, None), hand(&old, None)],
    )
    .unwrap();

    assert_eq!(handoff.vaults.len(), 2);
    assert!(handoff.vaults.iter().all(|vault| vault.conversations == 0));
}

#[test]
fn a_failed_handoff_keeps_the_one_already_waiting() {
    let (container, vault) = (tempdir().unwrap(), vault());
    let first = write_handoff(container.path(), &settings(), &[hand(&vault, None)]).unwrap();

    let gone = HandoffVault {
        root: "/no/such/vault".into(),
        ..hand(&vault, Some(&[]))
    };
    assert!(write_handoff(container.path(), &settings(), &[gone]).is_err());

    let manifest = fs::read(container.path().join(HANDOFF_DIR).join(MANIFEST)).unwrap();
    let waiting: Handoff = serde_json::from_slice(&manifest).unwrap();
    assert_eq!(waiting, first);
    assert_eq!(names(&container), [HANDOFF_DIR]);
}

#[test]
fn writing_again_replaces_the_folder() {
    let (container, vault) = (tempdir().unwrap(), vault());
    let everything = [hand(&vault, Some(&[]))];
    // What a crash halfway through an earlier write leaves behind.
    fs::create_dir_all(container.path().join(".tauri-handoff-dead/vaults")).unwrap();
    write_handoff(container.path(), &settings(), &everything).unwrap();
    write_handoff(container.path(), &settings(), &[hand(&vault, None)]).unwrap();

    assert!(!container
        .path()
        .join(HANDOFF_DIR)
        .join("vaults/0/notes")
        .exists());
    assert_eq!(names(&container), [HANDOFF_DIR]);
}

#[test]
fn status_says_what_native_took_even_beside_a_damaged_folder() {
    let container = tempdir().unwrap();
    assert!(!handoff_status(None).available);
    assert!(!handoff_status(Some(container.path())).imported);

    fs::create_dir(container.path().join(HANDOFF_DIR)).unwrap();
    fs::write(container.path().join(HANDOFF_DIR).join(MANIFEST), "{").unwrap();
    fs::write(container.path().join(IMPORTED_MARKER), "{}").unwrap();
    assert!(handoff_status(Some(container.path())).imported);
}

#[test]
fn what_only_the_runtime_folder_holds_goes_too() {
    let (container, vault) = (tempdir().unwrap(), vault());
    let kore = vault.path().join(".kore");
    for path in ["trash/deleted.md", "conflict-archive/notes/a.md", "tmp/x"] {
        fs::create_dir_all(kore.join(path).parent().unwrap()).unwrap();
        fs::write(kore.join(path), "kept").unwrap();
    }

    let handoff = write_handoff(container.path(), &settings(), &[hand(&vault, Some(&[]))]).unwrap();

    assert_eq!(handoff.vaults[0].files, 4);
    let handed = container.path().join(HANDOFF_DIR).join("vaults/0/.kore");
    assert!(handed.join("trash/deleted.md").is_file());
    assert!(handed.join("conflict-archive/notes/a.md").is_file());
    assert!(!handed.join("tmp").exists());
}

#[test]
fn a_vault_not_opened_since_the_rename_hands_over_its_chats() {
    let (container, vault) = (tempdir().unwrap(), vault());
    fs::rename(
        vault.path().join(".kore"),
        vault.path().join(kore_index_schema::LEGACY_DIR),
    )
    .unwrap();

    let handoff = write_handoff(container.path(), &settings(), &[hand(&vault, None)]).unwrap();

    assert_eq!(handoff.vaults[0].conversations, 2);
    assert_eq!(handoff.vaults[0].chat_attachments, 1);
}

#[test]
fn taking_the_handoff_back_leaves_nothing_to_import() {
    let (container, vault) = (tempdir().unwrap(), vault());
    withdraw_handoff(container.path()).unwrap();
    write_handoff(container.path(), &settings(), &[hand(&vault, Some(&[]))]).unwrap();

    withdraw_handoff(container.path()).unwrap();

    assert!(names(&container).is_empty());
}
