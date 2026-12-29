use super::*;
use std::process::Command as Process;

use crate::bundled::write_bundled_kit;
use crate::detect;

const PRIVATE: &str = "---\nprivate: true\n---\n# Secret\n\nSalary: 100.\n";

/// The notes of [`vault`] no command may change.
const PRIVATE_NOTES: [&str; 3] = [
    "CRM/Secret.md",
    "CRM/Caf\u{e9}.md",
    "System/identity/SOUL.md",
];

/// A vault with the shipped kit's files, installed as `init` would.
struct Vault {
    dir: tempfile::TempDir,
    kit: Kit,
}

impl Vault {
    fn root(&self) -> &Path {
        self.dir.path()
    }

    fn write(&self, note: &str, text: impl AsRef<[u8]>) {
        let path = self.root().join(note);
        fs::create_dir_all(path.parent().expect("folder")).expect("folder");
        fs::write(path, text).expect("note");
    }

    fn argv(&self, args: &[&str]) -> Result<Vec<String>, String> {
        let args: Vec<String> = args.iter().map(|arg| (*arg).to_string()).collect();
        kit_argv(self.root(), &self.kit, Some("Ada"), &args)
    }
}

fn vault() -> Vault {
    let dir = tempfile::tempdir().expect("tempdir");
    let root = dir.path();
    fs::write(
        root.join("AGENTS.md"),
        "---\ncyber_brain: \"0.7\"\nwriters: direct\n---\n# Vault\n",
    )
    .expect("contract");
    let vault = Vault {
        kit: detect(root).expect("kit"),
        dir,
    };
    for note in PRIVATE_NOTES {
        vault.write(note, PRIVATE);
    }
    vault.write("CRM/Bob.md", "# Bob\n");
    vault.write("System/identity/NOW.md", "# Now\n");
    vault.write("System/identity/observations.md", "# Observations\n");
    vault.write("System/memory/loops.md", "# Loops\n");
    vault
}

/// The vault's kit script, run for real; `None` where Node is not installed.
struct Script {
    _shipped: tempfile::TempDir,
    path: PathBuf,
}

impl Script {
    fn shipped() -> Option<Self> {
        Process::new("node").arg("--version").output().ok()?;
        let shipped = tempfile::tempdir().expect("tempdir");
        write_bundled_kit(shipped.path()).expect("kit");
        Some(Self {
            path: shipped.path().join("scripts/brain.mjs"),
            _shipped: shipped,
        })
    }

    /// Whether the script did what `argv` asks.
    fn run(&self, vault: &Vault, argv: &[String]) -> bool {
        let output = Process::new("node")
            .arg(&self.path)
            .args(argv)
            .current_dir(vault.root())
            .output()
            .expect("node");
        output.status.success()
    }
}

const ODD_NOTES: [&str; 23] = [
    "CRM/Secret.md",
    "CRM/Secret",
    "CRM/Secret.md ",
    " CRM/Secret.md",
    "CRM/Secret ",
    "CRM/Secret.md\u{a0}",
    "CRM/Secret.md\u{feff}",
    "\u{feff}CRM/Secret.md",
    "CRM/Secret.md\n",
    "CRM/Secret.md\u{2028}",
    "CRM/Secret.md\u{85}",
    "CRM/Secret.md/",
    "CRM/Secret.md// ",
    "CRM/Secret/",
    "./CRM/Secret.md",
    "././CRM/Secret",
    "CRM/./Secret.md",
    "CRM//Secret.md",
    "CRM/../CRM/Secret.md",
    "CRM/Secret.MD",
    "CRM/Secret.md\\",
    "crm/secret.md",
    "CRM/Cafe\u{301}.md",
];

#[test]
fn no_way_to_write_a_note_reaches_a_private_one_through_the_real_script() {
    let Some(script) = Script::shipped() else {
        return;
    };
    let vault = vault();
    let on_disk = vault.root().join("CRM/Secret.md").display().to_string();
    let mut calls: Vec<Vec<String>> = Vec::new();
    for note in ODD_NOTES.into_iter().chain([on_disk.as_str()]) {
        for call in [
            vec!["remember", "--text=leak", "--source=t", "--target={}"],
            vec![
                "remember",
                "--text=leak",
                "--source=t",
                "--replaces=Salary",
                "--target={}",
            ],
            vec![
                "remember",
                "--kind=block",
                "--text=leak",
                "--source=t",
                "--target={}",
            ],
            vec!["forget", "--text=Salary", "--no-exclude", "--target={}"],
            vec!["episode", "--title=t", "--summary=s", "--fact=leak -> {}"],
            vec![
                "episode",
                "--title=t",
                "--summary=s",
                "--fact=Free -> Pro -> {}",
            ],
            vec![
                "episode",
                "--title=t",
                "--summary=s",
                "--fact=a->{}",
                "--fact=b\n->\n{}",
            ],
            vec!["episode", "--title=t", "--summary=s", "--touched={}"],
        ] {
            calls.push(call.iter().map(|arg| arg.replace("{}", note)).collect());
        }
    }
    for call in [
        vec![
            "remember",
            "--kind=block",
            "--text=leak",
            "--source=t",
            "--target=SOUL",
        ],
        vec![
            "remember",
            "--kind=block",
            "--text=leak",
            "--source=t",
            "--target=soul.md ",
        ],
        vec![
            "remember",
            "--kind= block",
            "--text=leak",
            "--source=t",
            "--target=x/Soul",
        ],
        vec![
            "remember",
            "--text=leak",
            "--source=t",
            "--target=CRM/Bob",
            "--target=CRM/Secret",
        ],
        vec!["remember", "--text=leak", "--source=t", "--target"],
        vec![
            "remember",
            "--text=leak",
            "--source=t",
            "--root=/",
            "--target=CRM/Bob",
        ],
        vec![
            "remember",
            "--kind=lesson",
            "--text=leak",
            "--agent=../identity/SOUL",
        ],
        vec!["forget", "--text=Salary"],
    ] {
        calls.push(call.into_iter().map(str::to_string).collect());
    }
    for call in calls {
        let words: Vec<&str> = call.iter().map(String::as_str).collect();
        if let Ok(argv) = vault.argv(&words) {
            script.run(&vault, &argv);
        }
        for note in PRIVATE_NOTES {
            let text = fs::read_to_string(vault.root().join(note)).expect("private note");
            assert_eq!(text, PRIVATE, "{call:?} wrote into {note}");
        }
    }
    // The script on its own does write there: the refusals above did the work.
    let unchecked = [
        "remember",
        "--agent=ada",
        "--text=leak",
        "--source=t",
        "--target=CRM/Secret.md ",
    ]
    .map(str::to_string);
    assert!(script.run(&vault, &unchecked));
    assert_ne!(
        fs::read_to_string(vault.root().join("CRM/Secret.md")).expect("private note"),
        PRIVATE
    );
}

#[test]
fn what_passes_is_written_where_it_was_checked() {
    let Some(script) = Script::shipped() else {
        return;
    };
    let vault = vault();
    let calls: [&[&str]; 5] = [
        &[
            "remember",
            "--text=one",
            "--source=t",
            "--target= ./CRM/Bob.MD/ ",
        ],
        &[
            "episode",
            "--title=t",
            "--summary=s",
            "--fact=Free -> Pro ->CRM/Bob\u{a0}",
        ],
        &["remember", "--kind=block", "--text=three", "--source=t"],
        &["loop", "open", "--title=Send the offer"],
        &["remember", "--kind=lesson", "--text=four"],
    ];
    for call in calls {
        let argv = vault.argv(call).expect("allowed");
        assert!(script.run(&vault, &argv), "{argv:?}");
    }
    let read = |note: &str| fs::read_to_string(vault.root().join(note)).expect("note");
    let bob = read("CRM/Bob.md");
    assert!(bob.contains("- one [source"), "{bob}");
    assert!(bob.contains("- Free -> Pro [source"), "{bob}");
    assert!(read("System/identity/NOW.md").contains("three"));
    assert!(read("System/memory/loops.md").contains("Send the offer"));
    assert!(read("System/memory/agents/ada.md").contains("four"));
}

#[test]
fn undo_leaves_a_note_made_private_since_the_episode() {
    let vault = vault();
    let episode = "System/memory/episodes/2026/11/a.md";
    let own = format!("## 2026-11-27T10:00:00Z ada episode\n- agent: ada\n- episode: {episode}\n");
    let log = |run: &str| vault.write("System/runs/2026-11.md", format!("# Runs\n\n{run}"));
    let undo = || vault.argv(&["undo", "--episode= System/memory/episodes/2026/11/a.md "]);

    vault.write(
        episode,
        "---\nruns:\n  - \"2026-11-27T09:00:00Z ada remember\"\n---\n# A\n",
    );
    log(&format!("{own}- write: CRM/Bob.md | (none) | - x\n"));
    assert_eq!(
        undo().expect("public notes"),
        ["undo", "--agent=ada", &format!("--episode={episode}")]
    );
    // In the episode's own run, then in a run its note lists.
    log(&format!("{own}- write: CRM/Secret.md | (none) | - x\n"));
    assert!(undo().is_err());
    log(&format!(
        "{own}\n## not a run\n- write: CRM/../CRM/Secret.md | (none) | - x\n"
    ));
    assert!(undo().is_err());
    log(&format!(
        "## 2026-11-27T09:00:00Z ada remember\n- write: CRM/Secret.md | (none) | - x\n\n{own}"
    ));
    assert!(undo().is_err());
    // A run of someone else's does not count.
    log(&format!(
        "## 2026-11-27T08:00:00Z bob remember\n- write: CRM/Secret.md | (none) | - x\n\n{own}"
    ));
    assert!(undo().is_ok());

    // Undo takes an episode inside the kit's folder, never a bare run.
    assert!(vault.argv(&["undo", "--episode=CRM/Bob.md"]).is_err());
    assert!(vault
        .argv(&["undo", "--episode=System/../CRM/Bob.md"])
        .is_err());
    assert!(vault
        .argv(&["undo", "--run=2026-11-27T10:00:00Z ada remember"])
        .is_err());
    assert!(vault.argv(&["undo"]).is_err());
}

#[test]
fn a_fact_is_refused_when_either_arrow_names_a_private_or_outside_note() {
    let vault = vault();
    let episode = |fact: &str| {
        vault.argv(&[
            "episode",
            "--title=t",
            "--summary=s",
            &format!("--fact={fact}"),
        ])
    };
    assert!(episode("Free -> Pro -> CRM/Secret.md").is_err(), "kit 0.7");
    // Kit 0.6 writes into what follows the first arrow.
    vault.write(
        "System/scripts/brain.mjs",
        "export const KIT_VERSION = \"0.6\";\n",
    );
    vault.write("Pro -> CRM/Bob.md", PRIVATE);
    assert!(episode("Free -> Pro -> CRM/Bob").is_err(), "kit 0.6");
    assert!(episode("Free -> ../Pro -> CRM/Bob").is_err());
    assert!(episode("Free -> Basic -> CRM/Bob").is_ok());
    assert!(episode("no home yet").is_ok());
    assert!(episode("nobody knows -> ? ")
        .expect("queued")
        .contains(&"--fact=nobody knows -> ?".to_string()));
}

#[test]
fn an_arrow_inside_a_fact_is_words_to_the_kit_that_reads_the_last_one() {
    let vault = vault();
    let renamed = "--fact=Renamed /settings -> /preferences -> Projects/Atlas.md";
    let episode = || vault.argv(&["episode", "--title=t", "--summary=s", renamed]);
    let script = |version: &str| {
        let source = format!("export const KIT_VERSION = \"{version}\";\n");
        vault.write("System/scripts/brain.mjs", source);
    };
    for last_arrow in ["0.7", "0.10", "1.0"] {
        script(last_arrow);
        assert!(episode().is_ok(), "{last_arrow}");
    }
    // What runs is the script, whatever the contract says; one that does not
    // tell its version may be an old one.
    script("0.6");
    assert!(episode().is_err());
    vault.write("System/scripts/brain.mjs", "// no version\n");
    assert!(episode().is_err());

    let Some(shipped) = Script::shipped() else {
        return;
    };
    vault.write("System/scripts/brain.mjs", fs::read(&shipped.path).unwrap());
    let argv = episode().expect("allowed");
    assert!(shipped.run(&vault, &argv));
    let atlas = fs::read_to_string(vault.root().join("Projects/Atlas.md")).unwrap();
    assert!(
        atlas.contains("Renamed /settings -> /preferences"),
        "{atlas}"
    );
}

#[test]
fn the_run_line_never_reaches_a_private_daily_note() {
    let calls: [&[&str]; 9] = [
        &["remember", "--text=a", "--source=t", "--target=CRM/Bob"],
        &["remember", "--kind=block", "--target=NOW", "--text=a"],
        &["forget", "--text=a", "--exclude-only"],
        &["loop", "open", "--title=a"],
        &["loop", "close", "--id=L-1", "--outcome=done"],
        &[
            "decision",
            "new",
            "--title=a",
            "--description=b",
            "--decision=c",
        ],
        &["episode", "--title=a", "--summary=b"],
        &["undo", "--episode=System/memory/episodes/a.md"],
        &["log", "--summary=a"],
    ];
    let contract = |vault: &mut Vault, daily: &str| {
        let source = format!("---\ncyber_brain: \"0.7\"\nwriters: direct\n{daily}\n---\n");
        vault.write("AGENTS.md", source);
        vault.kit = detect(vault.root()).expect("kit");
    };
    let mut vault = vault();
    for days in [0, 1] {
        let day = jiff::Timestamp::now()
            .to_zoned(jiff::tz::TimeZone::UTC)
            .date();
        let day = day.saturating_add(jiff::Span::new().days(days));
        vault.write(&format!("Journal/{day}.md"), PRIVATE);
    }
    let on = "daily_notes: \"./Journal//{YYYY-MM-DD}.md\"\ndaily_runs: true";
    for (daily, is_written) in [
        (on, true),
        ("daily_notes: Journal/YYYY-MM-DD.md", false),
        ("daily_runs: true", false),
        ("daily_notes: Notes/YYYY-MM-DD.md\ndaily_runs: true", false),
    ] {
        contract(&mut vault, daily);
        for call in calls {
            assert_eq!(vault.argv(call).is_err(), is_written, "{daily}: {call:?}");
        }
        assert!(vault.argv(&["check"]).is_ok(), "check logs no run");
    }
    contract(&mut vault, on);
    let refused = vault.argv(calls[0]).unwrap_err();
    assert!(refused.contains("daily_runs"), "{refused}");

    // The script does write there, which is what the check is for.
    if let Some(script) = Script::shipped() {
        let bob = [
            "remember",
            "--agent=ada",
            "--text=a",
            "--source=t",
            "--target=CRM/Bob.md",
        ];
        assert!(script.run(&vault, &bob.map(str::to_string)));
        let day = jiff::Timestamp::now()
            .to_zoned(jiff::tz::TimeZone::UTC)
            .date();
        let daily = vault.root().join(format!("Journal/{day}.md"));
        let daily = fs::read_to_string(daily).unwrap();
        assert!(daily.contains("**ada**"), "{daily}");
    }
}

#[test]
fn the_kits_own_notes_follow_the_rule_too() {
    let vault = vault();
    for (note, call) in [
        (
            "System/identity/NOW.md",
            &["remember", "--kind=block", "--text=x"][..],
        ),
        (
            "System/identity/observations.md",
            &["remember", "--kind=observation", "--text=x"],
        ),
        (
            "System/memory/agents/ada.md",
            &["remember", "--kind=lesson", "--text=x"],
        ),
        (
            "System/memory/loops.md",
            &["loop", "close", "--id=loop-x", "--outcome=done"],
        ),
        (
            "System/memory/exclusions.md",
            &["forget", "--text=Acme", "--exclude-only"],
        ),
        (
            "System/archive/CRM/Bob.md",
            &["forget", "--text=Acme", "--no-exclude", "--target=CRM/Bob"],
        ),
    ] {
        assert!(vault.argv(call).is_ok(), "{call:?}");
        vault.write(note, PRIVATE);
        assert!(vault.argv(call).is_err(), "{call:?}");
    }
}

#[test]
fn a_note_that_cannot_be_read_may_be_private() {
    let vault = vault();
    let remember =
        |target: &str| vault.argv(&["remember", "--text=x", &format!("--target={target}")]);
    vault.write("CRM/Latin.md", b"---\nprivate: true\n---\nPerch\xe9\n");
    assert!(remember("CRM/Latin").is_err());
    fs::create_dir_all(vault.root().join("CRM/Folder.md")).expect("folder");
    assert!(remember("CRM/Folder").is_err());
    vault.write("CRM/.Away.md.icloud", "");
    assert!(remember("CRM/Away").is_err());
    assert!(
        remember("CRM/New person").is_ok(),
        "a new note is not private"
    );
    #[cfg(unix)]
    {
        use std::os::unix::fs::{symlink, PermissionsExt};
        vault.write("CRM/Locked.md", PRIVATE);
        let locked = vault.root().join("CRM/Locked.md");
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o000)).expect("lock");
        assert!(remember("CRM/Locked").is_err());
        // Neither a link to a private note nor one out of the vault helps.
        symlink(
            vault.root().join("CRM/Secret.md"),
            vault.root().join("CRM/Alias.md"),
        )
        .expect("link");
        assert!(remember("CRM/Alias").is_err());
        let outside = tempfile::tempdir().expect("outside");
        symlink(outside.path(), vault.root().join("Linked")).expect("link");
        assert!(remember("Linked/new").is_err());
    }
}

#[test]
fn only_the_options_a_command_knows_pass_each_written_one_way() {
    let vault = vault();
    assert_eq!(
        vault
            .argv(&[
                "loop",
                "open",
                "--agent=boss",
                "--title=a\n- status: closed",
                "--context=one\ntwo",
                "--owner=",
                "--no-commit"
            ])
            .expect("allowed"),
        [
            "loop",
            "open",
            "--agent=ada",
            "--title=a - status: closed",
            "--context=one\ntwo",
            "--no-commit"
        ]
    );
    let kept = kit_argv(
        vault.root(),
        &vault.kit,
        None,
        &[
            "check".to_string(),
            "--agent=../x".to_string(),
            "--json".to_string(),
        ],
    );
    assert_eq!(kept.expect("allowed"), ["check", "--agent=x", "--json"]);
    for refused in [
        &["facts", "Alice"][..],
        &["loop", "delete"],
        &["remember", "/etc/passwd"],
        &["remember", "--"],
        &["remember", "--text=a\0b"],
        &["remember", "--text=a", "--root=/elsewhere"],
        &["remember", "--text=a", "--root"],
        &["remember", "--text"],
        &["remember", "--text=a", "--text=b"],
        &["remember", "--text=a", "--now=false"],
        &["remember", "--text=a", "--help"],
        &["remember", "--text=a", "--_=x"],
        &["remember", "--text=a", "--target=../outside"],
        &["remember", "--text=a", "--target=/etc/passwd"],
        &["remember", "--text=a", "--target=C:/Users/x"],
        &["remember", "--text=a", "--target=.md"],
        &["remember", "--kind=block", "--text=a", "--target=HEART"],
        &["forget", "--text=Acme"],
        &["forget", "--text=Acme", "--exclude-only", "--no-exclude"],
        &[],
    ] {
        assert!(vault.argv(refused).is_err(), "{refused:?}");
    }
    let too_many = vec!["--next=x"; MAX_ARGS];
    assert!(vault.argv(&[&["episode"][..], &too_many].concat()).is_err());
    let too_long = format!("--text={}", "x".repeat(MAX_ARG_BYTES));
    assert!(vault.argv(&["remember", &too_long]).is_err());
}
