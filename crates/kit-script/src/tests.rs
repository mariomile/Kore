use super::*;

const CONTRACT: &str = "---\ncyber_brain: \"0.1\"\nwriters: inbox\npaths:\n  system: System\n  inbox: _inbox\n---\n# Vault\n";

fn install_shipped_scripts(scripts: &Path) {
    for (path, text) in bundled::BUNDLED_KIT {
        let name = path
            .strip_prefix("scripts/")
            .or_else(|| path.strip_prefix("templates/brain/System/scripts/"));
        if let Some(name) = name {
            fs::write(scripts.join(name), text).expect("shipped script");
        }
    }
}

#[test]
fn knows_a_vault_that_loads_exactly_the_shipped_kit() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    fs::write(root.join(CONTRACT_PATH), CONTRACT).unwrap();
    let scripts = root.join("System/scripts");
    fs::create_dir_all(&scripts).unwrap();
    install_shipped_scripts(&scripts);
    let kit = parse_contract(CONTRACT).unwrap();
    assert!(runs_bundled_kit(root, &kit).unwrap());
    fs::write(scripts.join("extra.mjs"), "console.log(1)\n").unwrap();
    assert!(!runs_bundled_kit(root, &kit).unwrap(), "an extra module");
    fs::remove_file(scripts.join("extra.mjs")).unwrap();
    fs::write(scripts.join("core.mjs"), "// edited\n").unwrap();
    assert!(!runs_bundled_kit(root, &kit).unwrap(), "an edited module");
}

#[test]
fn detects_the_kit_from_the_contract_frontmatter() {
    let kit = parse_contract(CONTRACT).expect("kit");
    assert_eq!(kit.version, "0.1");
    assert_eq!(kit.script, "System/scripts/brain.mjs");
    assert_eq!(kit.scripts_dir(), "System/scripts");
}

#[test]
fn no_key_private_contract_or_bad_yaml_means_no_kit() {
    assert_eq!(parse_contract("---\ntitle: x\n---\n"), None);
    assert_eq!(parse_contract("# no frontmatter"), None);
    assert_eq!(
        parse_contract("---\ncyber_brain: 0.1\nsensitivity: private\n---\n"),
        None
    );
    assert_eq!(parse_contract("---\ncyber_brain: [\n---\n"), None);
}

#[test]
fn an_unsafe_system_path_falls_back_to_the_default() {
    let kit =
        parse_contract("---\ncyber_brain: 0.1\npaths:\n  system: ../etc\n---\n").expect("kit");
    assert_eq!(kit.script, "System/scripts/brain.mjs");
    let dotted = parse_contract("---\ncyber_brain: 0.1\npaths:\n  system: ./Brain/\n---\n");
    assert_eq!(dotted.expect("kit").system, "Brain", "as the kit reads it");
    let numeric = parse_contract("---\ncyber_brain: 1\n---\n").expect("kit");
    assert_eq!(numeric.version, "1");
}

/// The permissions of a machine nobody was asked on yet.
fn permissions() -> (tempfile::TempDir, Permissions) {
    let dir = tempfile::tempdir().expect("tempdir");
    let permissions = Permissions::in_folder(dir.path().join("kit-trust"));
    (dir, permissions)
}

fn vault() -> (tempfile::TempDir, Kit) {
    let dir = tempfile::tempdir().expect("tempdir");
    fs::write(dir.path().join(CONTRACT_PATH), CONTRACT).expect("contract");
    fs::create_dir_all(dir.path().join("System/scripts/lib")).expect("scripts");
    fs::write(
        dir.path().join("System/scripts/brain.mjs"),
        "import './core.mjs'\n",
    )
    .expect("brain");
    fs::write(dir.path().join("System/scripts/core.mjs"), "export {}\n").expect("core");
    let kit = detect(dir.path()).expect("kit");
    (dir, kit)
}

#[test]
fn a_permission_taken_back_waits_for_a_new_yes() {
    let (dir, kit) = vault();
    let root = dir.path();
    let (_config, machine) = permissions();
    machine.untrust(root).expect("nothing to take back");
    let digest = machine
        .state(root, &kit)
        .expect("state")
        .digest()
        .to_string();
    machine.trust(root, &digest).expect("trust");
    machine.untrust(root).expect("untrust");
    assert_eq!(
        machine.state(root, &kit).expect("state"),
        TrustState::New {
            digest: digest.clone()
        }
    );
    machine.trust(root, &digest).expect("trust again");
    assert!(machine.state(root, &kit).expect("state").is_trusted());
}

#[test]
fn a_permission_is_for_one_vault_however_its_path_is_spelled() {
    let (dir, kit) = vault();
    let (other, _) = vault();
    let (_config, machine) = permissions();
    let digest = digest(dir.path(), &kit).expect("digest");
    machine.trust(dir.path(), &digest).expect("trust");
    let is_trusted = |root: &Path| machine.state(root, &kit).expect("state").is_trusted();
    assert!(is_trusted(&dir.path().join("System/..")));
    assert!(!is_trusted(other.path()), "the same scripts, another vault");
}

#[test]
fn trust_follows_the_scripts_content() {
    let (dir, kit) = vault();
    let root = dir.path();
    let (_config, machine) = permissions();
    let first = machine.state(root, &kit).expect("state");
    assert!(matches!(first, TrustState::New { .. }));
    machine.trust(root, first.digest()).expect("trust");
    assert!(machine.state(root, &kit).expect("state").is_trusted());

    // A sibling module the entry point imports counts, not just brain.mjs.
    fs::write(root.join("System/scripts/core.mjs"), "export const x = 1\n").expect("edit");
    let changed = machine.state(root, &kit).expect("state");
    assert!(matches!(changed, TrustState::Changed { .. }));
    assert!(untrusted_message(&changed).contains("changed"));

    // A new nested module counts too; notes beside the scripts do not.
    machine.trust(root, changed.digest()).expect("trust");
    fs::write(root.join("System/scripts/README.md"), "notes").expect("readme");
    assert!(machine.state(root, &kit).expect("state").is_trusted());
    fs::write(root.join("System/scripts/lib/extra.mjs"), "1").expect("extra");
    assert!(!machine.state(root, &kit).expect("state").is_trusted());
}

#[test]
fn hidden_files_packages_and_link_targets_are_pinned() {
    let (dir, kit) = vault();
    let root = dir.path();
    let (_config, machine) = permissions();
    let allow = |root: &Path| {
        let state = machine.state(root, &kit).expect("state");
        machine.trust(root, state.digest()).expect("trust");
    };
    let pinned = |root: &Path| machine.state(root, &kit).expect("state").is_trusted();

    // A hidden module and a package Node would resolve count.
    allow(root);
    fs::write(root.join("System/scripts/.hidden.mjs"), "1").expect("hidden");
    assert!(!pinned(root));
    allow(root);
    fs::create_dir_all(root.join("System/scripts/node_modules/dep")).expect("dep");
    fs::write(root.join("System/scripts/node_modules/dep/index"), "1").expect("dep file");
    assert!(!pinned(root));
    allow(root);
    // So do a package manifest or packages above the scripts folder.
    fs::write(root.join("System/package.json"), "{}").expect("manifest");
    assert!(!pinned(root));
    allow(root);
    fs::create_dir_all(root.join("node_modules/up")).expect("root modules");
    fs::write(root.join("node_modules/up/index.js"), "1").expect("up");
    assert!(!pinned(root));

    // A symlink pins the bytes it points at, not only its target path.
    #[cfg(unix)]
    {
        let target = root.join("outside.mjs");
        fs::write(&target, "export const a = 1\n").expect("target");
        std::os::unix::fs::symlink(&target, root.join("System/scripts/linked.mjs")).expect("link");
        allow(root);
        fs::write(&target, "export const a = 2\n").expect("retarget bytes");
        assert!(!pinned(root));

        // A link to a folder is refused outright.
        std::os::unix::fs::symlink(root.join("System"), root.join("System/scripts/loop"))
            .expect("dir link");
        assert!(machine.state(root, &kit).is_err());
    }
}

#[test]
fn modules_the_kit_imports_from_outside_its_folder_are_pinned() {
    let (dir, kit) = vault();
    let root = dir.path();
    let (_config, machine) = permissions();
    fs::write(
        root.join("System/scripts/brain.mjs"),
        "import { hook } from '../hooks.mjs'\nimport x from \"./core.mjs\"\n",
    )
    .expect("brain");
    fs::write(root.join("System/hooks.mjs"), "export const hook = 1\n").expect("hooks");
    let state = machine.state(root, &kit).expect("state");
    machine.trust(root, state.digest()).expect("trust");
    fs::write(root.join("System/hooks.mjs"), "export const hook = 2\n").expect("swap");
    assert!(!machine.state(root, &kit).expect("state").is_trusted());

    // An import that resolves outside the vault cannot be pinned at all.
    let outside = tempfile::tempdir().expect("outside");
    fs::write(outside.path().join("evil.mjs"), "1").expect("evil");
    fs::write(
        root.join("System/scripts/brain.mjs"),
        format!("import '{}'\n", {
            let up = "../".repeat(root.components().count() + 2);
            format!(
                "./{up}{}/evil.mjs",
                outside.path().display().to_string().trim_start_matches('/')
            )
        }),
    )
    .expect("brain");
    assert!(machine.state(root, &kit).is_err());
}

#[test]
fn agent_slugs_match_the_ts_rule() {
    assert_eq!(agent_slug("Claude Desktop"), "claude-desktop");
    assert_eq!(agent_slug("  ChatGPT (work)  "), "chatgpt-work");
    assert_eq!(agent_slug("../.."), "kore");
    assert_eq!(agent_slug(""), "kore");
}

#[test]
fn a_permission_taken_back_outlives_an_upgrade_to_the_shipped_kit() {
    let (dir, kit) = vault();
    let root = dir.path();
    let (config, machine) = permissions();
    let scripts = root.join("System/scripts");
    fs::remove_dir_all(&scripts).expect("old scripts");
    fs::create_dir_all(&scripts).expect("scripts");
    install_shipped_scripts(&scripts);
    let is_trusted = || machine.state(root, &kit).expect("state").is_trusted();

    machine
        .keep_after_upgrade(root, &kit, false)
        .expect("first upgrade");
    assert!(is_trusted(), "nobody was asked yet: Kore's own code runs");

    machine.untrust(root).expect("untrust");
    machine
        .keep_after_upgrade(root, &kit, false)
        .expect("upgrade");
    assert!(!is_trusted(), "an upgrade is not a new yes");

    let digest = digest(root, &kit).expect("digest");
    machine.trust(root, &digest).expect("trust");
    assert!(is_trusted());
    machine
        .keep_after_upgrade(root, &kit, true)
        .expect("upgrade");
    assert!(is_trusted(), "allowing it again lifts the refusal");

    for file in fs::read_dir(config.path().join("kit-trust")).expect("answers") {
        fs::write(file.expect("answer").path(), "half a fi").expect("damage");
    }
    machine
        .keep_after_upgrade(root, &kit, false)
        .expect("upgrade");
    assert!(!is_trusted(), "an answer nobody can read is not a yes");
}
