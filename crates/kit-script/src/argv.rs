//! What Kore lets a kit command do: [`kit_argv`] reads the arguments once,
//! writes them out again the one way every version of the kit reads the same,
//! and refuses the ones that would write into a private note or outside the
//! vault. The caller runs the arguments it gets back, never the ones it was
//! given, so the note that was checked is the note the script writes.

use std::collections::BTreeSet;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use jiff::{SignedDuration, Timestamp};
use kore_note_policy::{parse_frontmatter, split_frontmatter};

use crate::bundled::script_version;
use crate::{agent_slug, path_in_vault, Kit};

/// How long the script may take to get to its run line.
const MIDNIGHT_MARGIN: SignedDuration = SignedDuration::from_mins(2);

/// Arguments are one memory item each, never documents.
const MAX_ARGS: usize = 64;
const MAX_ARG_BYTES: usize = 16 * 1024;

/// How the value of an option reads.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Reads {
    /// No value: it is there or it is not.
    Flag,
    /// One line. The kit folds most of these itself, not all: a line break in
    /// one of the others would write a second line into its files.
    Line,
    /// Text with its line breaks: the body of a note the command creates.
    Text,
    /// The note the command writes (or, for a block, its name).
    Target,
    /// A note, any number of times.
    Notes,
    /// `<fact> -> <note>`, any number of times.
    Facts,
    /// One line, any number of times.
    Lines,
}

use Reads::{Facts, Flag, Line, Lines, Notes, Target, Text};

/// One kit subcommand Kore may run, with the options it knows.
struct Command {
    words: &'static [&'static str],
    options: &'static [(&'static str, Reads)],
}

/// The options of every command. `--root`, which moves the kit to another
/// vault, is in no list, so it never passes.
const COMMON: &[(&str, Reads)] = &[("agent", Line), ("by", Line), ("no-commit", Flag)];

/// The kit subcommands Kore may run: the writes the kit's skills teach, and
/// `check`. Reads such as `facts` stay out: they print lines from any note,
/// private ones included, and Kore's own read paths already gate privacy.
const COMMANDS: &[Command] = &[
    Command {
        words: &["remember"],
        options: &[
            ("kind", Line),
            ("text", Line),
            ("source", Line),
            ("target", Target),
            ("replaces", Line),
            ("since", Line),
            ("now", Flag),
        ],
    },
    Command {
        words: &["forget"],
        options: &[
            ("text", Line),
            ("target", Target),
            ("reason", Line),
            ("exclude-only", Flag),
            ("no-exclude", Flag),
        ],
    },
    Command {
        words: &["loop", "open"],
        options: &[
            ("title", Line),
            ("owner", Line),
            ("due", Line),
            ("resurface", Line),
            ("state", Line),
            ("context", Text),
            ("status", Line),
        ],
    },
    Command {
        words: &["loop", "update"],
        options: &[
            ("id", Line),
            ("state", Line),
            ("status", Line),
            ("resurface", Line),
            ("owner", Line),
        ],
    },
    Command {
        words: &["loop", "close"],
        options: &[("id", Line), ("outcome", Line)],
    },
    Command {
        words: &["decision", "new"],
        options: &[
            ("title", Line),
            ("description", Line),
            ("decision", Text),
            ("context", Text),
            ("options", Text),
            ("tradeoffs", Text),
        ],
    },
    Command {
        words: &["episode"],
        options: &[
            ("title", Line),
            ("summary", Text),
            ("fact", Facts),
            ("next", Lines),
            ("touched", Notes),
            ("started", Line),
            ("since", Line),
            ("now", Flag),
        ],
    },
    Command {
        words: &["undo"],
        options: &[("episode", Line)],
    },
    Command {
        words: &["check"],
        options: &[("json", Flag), ("strict", Flag)],
    },
    Command {
        words: &["log"],
        options: &[
            ("skill", Line),
            ("outcome", Line),
            ("summary", Line),
            ("write", Lines),
            ("commit", Line),
        ],
    },
];

/// The options of one call, each as it goes to the script.
struct Options(Vec<(&'static str, Option<String>)>);

impl Options {
    fn has(&self, name: &str) -> bool {
        self.0.iter().any(|(known, _)| *known == name)
    }

    fn all(&self, name: &'static str) -> impl Iterator<Item = &str> {
        self.0
            .iter()
            .filter(move |(known, _)| *known == name)
            .filter_map(|(_, value)| value.as_deref())
    }

    fn get(&self, name: &'static str) -> Option<&str> {
        self.all(name).next()
    }
}

/// The arguments to run the kit's script with for `args`, or why Kore does not
/// run them: the command is not one of the kit's memory writes, an option is
/// not one that command knows, or a note it would write is private, unreadable
/// or outside the vault.
///
/// The run record is signed `agent`; `None` keeps the `--agent` in `args`.
pub fn kit_argv(
    root: &Path,
    kit: &Kit,
    agent: Option<&str>,
    args: &[String],
) -> Result<Vec<String>, String> {
    check_size(args)?;
    let command = COMMANDS
        .iter()
        .find(|command| {
            args.len() >= command.words.len()
                && command
                    .words
                    .iter()
                    .zip(args)
                    .all(|(word, arg)| word == arg)
        })
        .ok_or_else(|| {
            let names: Vec<String> = COMMANDS.iter().map(|known| known.words.join(" ")).collect();
            format!(
                "not a memory command Kore runs (one of: {})",
                names.join(", ")
            )
        })?;
    let mut options = read_options(command, &args[command.words.len()..])?;
    let signed = agent_slug(agent.or(options.get("agent")).unwrap_or("kore"));
    options.0.retain(|(name, _)| *name != "agent");
    for note in written_notes(root, kit, command, &options, &signed)? {
        check_note(root, &note)?;
    }
    if command.words != ["check"] {
        for daily in daily_notes_of_run(kit) {
            check_note(root, &daily).map_err(|err| {
                format!("{err} (`daily_runs` in AGENTS.md adds a line there at every run)")
            })?;
        }
    }
    let words = command.words.iter().map(|word| (*word).to_string());
    let options = options.0.into_iter().map(|(name, value)| match value {
        Some(value) => format!("--{name}={value}"),
        None => format!("--{name}"),
    });
    Ok(words
        .chain([format!("--agent={signed}")])
        .chain(options)
        .collect())
}

fn check_size(args: &[String]) -> Result<(), String> {
    if args.len() > MAX_ARGS {
        return Err(format!("too many arguments (at most {MAX_ARGS})"));
    }
    for arg in args {
        if arg.len() > MAX_ARG_BYTES {
            return Err(format!(
                "an argument is longer than {} KB",
                MAX_ARG_BYTES / 1024
            ));
        }
        if arg.contains('\0') {
            return Err("an argument contains a NUL byte".to_string());
        }
    }
    Ok(())
}

/// The options in `args`, each value written the one way the kit reads it. An
/// option given empty is left out, which is how the kit takes it.
fn read_options(command: &Command, args: &[String]) -> Result<Options, String> {
    let mut read: Vec<(&'static str, Reads, Option<&str>)> = Vec::new();
    for arg in args {
        let Some(option) = arg.strip_prefix("--").filter(|option| !option.is_empty()) else {
            return Err(format!("unexpected argument {arg:?}: pass --option=value"));
        };
        let (name, value) = match option.split_once('=') {
            Some((name, value)) => (name, Some(value)),
            None => (option, None),
        };
        let known = COMMON.iter().chain(command.options);
        let Some((name, reads)) = known.copied().find(|(known, _)| *known == name) else {
            return Err(format!("`{}` takes no --{name}", command.words.join(" ")));
        };
        if !matches!(reads, Facts | Lines | Notes) && read.iter().any(|(seen, ..)| *seen == name) {
            return Err(format!("--{name} is given twice"));
        }
        match (reads, value) {
            (Flag, Some(_)) => return Err(format!("--{name} takes no value")),
            (Flag, None) => {}
            (_, None) => return Err(format!("--{name} needs a value: pass --{name}=value")),
            (_, Some(_)) => {}
        }
        read.push((name, reads, value));
    }
    let is_block = read.iter().any(|(name, _, value)| {
        *name == "kind" && value.is_some_and(|kind| one_line(kind) == "block")
    });
    let mut options = Vec::with_capacity(read.len());
    for (name, reads, value) in read {
        let Some(value) = value else {
            options.push((name, None));
            continue;
        };
        if one_line(value).is_empty() {
            continue;
        }
        options.push((
            name,
            Some(match reads {
                Text => value.to_string(),
                Target if is_block => block_name(value)?,
                Target | Notes => note_or_unknown(value)?,
                Facts => fact(value)?,
                Flag | Line | Lines => one_line(value),
            }),
        ));
    }
    Ok(Options(options))
}

/// What JavaScript calls white space, and the kit's patterns with it.
fn is_space(ch: char) -> bool {
    matches!(
        ch,
        '\t'..='\r'
            | ' '
            | '\u{a0}'
            | '\u{1680}'
            | '\u{2000}'..='\u{200a}'
            | '\u{2028}'
            | '\u{2029}'
            | '\u{202f}'
            | '\u{205f}'
            | '\u{3000}'
            | '\u{feff}'
    )
}

/// What the kit's `oneLine` makes of `text`: every run of white space is one
/// space, and none is left at the ends.
fn one_line(text: &str) -> String {
    text.split(is_space)
        .filter(|word| !word.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
}

/// `written` without its `.md`, whatever its case.
fn without_extension(written: &str) -> &str {
    match written
        .len()
        .checked_sub(3)
        .and_then(|at| written.split_at_checked(at))
    {
        Some((stem, extension)) if extension.eq_ignore_ascii_case(".md") => stem,
        _ => written,
    }
}

/// The note `written` names, by its path in the vault, or why it names none.
fn note_path(written: &str) -> Result<String, String> {
    let line = one_line(written);
    path_in_vault(&line)
        .map(without_extension)
        .filter(|stem| {
            !stem
                .rsplit('/')
                .next()
                .unwrap_or(stem)
                .chars()
                .all(|ch| ch == '.')
        })
        .map(|stem| format!("{stem}.md"))
        .ok_or_else(|| format!("`{line}` is not a note path inside the vault"))
}

/// The kit's `?` for a memory whose note nobody knows yet, or the note.
fn note_or_unknown(written: &str) -> Result<String, String> {
    match one_line(written) {
        unknown if unknown == "?" => Ok(unknown),
        note => note_path(&note),
    }
}

/// The identity block `written` names: by its name, or as its note.
fn block_name(written: &str) -> Result<String, String> {
    let note = note_path(written)?;
    let name = without_extension(note.rsplit('/').next().unwrap_or(&note)).to_ascii_uppercase();
    if ["NOW", "SOUL", "USER"].contains(&name.as_str()) {
        Ok(name)
    } else {
        Err("a block targets NOW, SOUL or USER".to_string())
    }
}

/// `<fact> -> <note>` with the note by its path. Kit 0.7 splits at the last
/// arrow, so that is the note it is written with.
fn fact(written: &str) -> Result<String, String> {
    let line = one_line(written);
    let Some((text, note)) = line
        .rmatch_indices("->")
        .map(|(at, arrow)| (&line[..at], &line[at + arrow.len()..]))
        .find(|(_, note)| !note.trim().is_empty())
    else {
        return Ok(line);
    };
    Ok(format!("{} -> {}", text.trim(), note_or_unknown(note)?))
}

/// The daily notes a run that starts now adds its line to: the day's, by UTC
/// like the script, and the next one's when midnight is about to pass. The
/// script fills in the first `YYYY`, `MM` and `DD` of the pattern only.
fn daily_notes_of_run(kit: &Kit) -> BTreeSet<String> {
    let now = Timestamp::now();
    let days = [now, now.saturating_add(MIDNIGHT_MARGIN).unwrap_or(now)];
    let pattern = kit.daily_runs.iter();
    pattern
        .flat_map(|pattern| {
            days.map(|day| {
                let named = pattern
                    .replacen("YYYY", &day.strftime("%Y").to_string(), 1)
                    .replacen("MM", &day.strftime("%m").to_string(), 1)
                    .replacen("DD", &day.strftime("%d").to_string(), 1)
                    .replace(['{', '}'], "");
                let segments = named.split('/');
                let kept = segments.filter(|segment| !segment.is_empty() && *segment != ".");
                kept.collect::<Vec<_>>().join("/")
            })
        })
        .collect()
}

/// Whether the vault's script splits a fact at its first arrow, as the kits
/// before 0.7 do. One that does not say its version may be such a kit.
fn splits_at_first_arrow(root: &Path, kit: &Kit) -> bool {
    let script = fs::read_to_string(root.join(&kit.script)).unwrap_or_default();
    let version = script_version(&script).and_then(|version| {
        let mut numbers = version.split('.').map(str::parse::<u32>);
        Some((numbers.next()?.ok()?, numbers.next()?.ok()?))
    });
    version.is_none_or(|version| version < (0, 7))
}

/// The notes the vault's script may write a fact into.
fn fact_notes(fact: &str, at_first_arrow: bool) -> impl Iterator<Item = &str> {
    let first = fact.split_once("->").filter(|_| at_first_arrow);
    [first, fact.rsplit_once("->")]
        .into_iter()
        .flatten()
        .map(|(_, note)| note.trim())
        .filter(|note| !note.is_empty() && *note != "?")
}

/// Every note the command changes beside the ones it creates and its own run
/// log, as the script finds them.
fn written_notes(
    root: &Path,
    kit: &Kit,
    command: &Command,
    options: &Options,
    agent: &str,
) -> Result<BTreeSet<String>, String> {
    let system = &kit.system;
    let target = options.get("target").filter(|target| *target != "?");
    let mut notes = BTreeSet::new();
    match command.words {
        ["remember"] => match options.get("kind") {
            Some("block") => {
                notes.insert(format!("{system}/identity/{}.md", target.unwrap_or("NOW")));
            }
            kind => {
                notes.extend(target.map(str::to_string));
                if kind == Some("observation") {
                    notes.insert(format!("{system}/identity/observations.md"));
                }
                if kind == Some("lesson") {
                    notes.insert(format!("{system}/memory/agents/{agent}.md"));
                }
            }
        },
        ["forget"] => {
            let is_only_excluded = options.has("exclude-only");
            if is_only_excluded && options.has("no-exclude") {
                return Err("forget cannot combine --exclude-only with --no-exclude".to_string());
            }
            if target.is_none() && !is_only_excluded {
                return Err(
                    "forget requires either --target=<note> or --exclude-only so private notes are never scanned"
                        .to_string(),
                );
            }
            if let Some(target) = target {
                notes.insert(target.to_string());
                notes.insert(format!("{system}/archive/{target}"));
            }
            if !options.has("no-exclude") {
                notes.insert(format!("{system}/memory/exclusions.md"));
            }
        }
        ["loop", _] => {
            notes.insert(format!("{system}/memory/loops.md"));
        }
        ["episode"] => {
            let at_first_arrow = splits_at_first_arrow(root, kit);
            let facts = options.all("fact");
            for note in facts.flat_map(|fact| fact_notes(fact, at_first_arrow)) {
                notes.insert(note_path(note)?);
            }
            notes.extend(
                options
                    .all("touched")
                    .filter(|note| *note != "?")
                    .map(str::to_string),
            );
        }
        ["undo"] => notes.extend(undone_notes(root, kit, options.get("episode"))?),
        _ => {}
    }
    Ok(notes)
}

/// Kore undoes whole episodes only, never a bare run, and only an episode
/// inside the kit's own folder. The kit then reverts every write of the
/// episode's run and of the runs its note lists: these are the notes those
/// run records name, today private or not.
fn undone_notes(root: &Path, kit: &Kit, episode: Option<&str>) -> Result<BTreeSet<String>, String> {
    let episode = episode.ok_or("undo needs --episode=<path>")?;
    let is_of_kit = episode.starts_with(&format!("{}/", kit.system))
        && episode.ends_with(".md")
        && path_in_vault(episode) == Some(episode);
    if !is_of_kit {
        return Err(format!("`{episode}` is not an episode of this vault's kit"));
    }
    let unreadable = |err: io::Error| format!("the kit's run log cannot be read: {err}");
    let listed = match fs::read_to_string(root.join(episode)) {
        Ok(text) => text,
        Err(err) if err.kind() == io::ErrorKind::NotFound => String::new(),
        Err(err) => return Err(unreadable(err)),
    };
    let kept = ["runs", "archive"].map(|folder| format!("{}/{folder}/", kit.system));
    let mut notes = BTreeSet::new();
    for log in run_logs(&root.join(&kit.system).join("runs")).map_err(unreadable)? {
        let text = fs::read_to_string(log).map_err(unreadable)?;
        for run in runs(&text) {
            // The episode lists a run by its header. The time that opens it is
            // enough to know it, at worst for another run of that second too.
            let time = run[0].split([' ', '"', '\\']).next().unwrap_or_default();
            let field = |name: &'static str| {
                run[1..]
                    .iter()
                    .filter_map(move |line| line.strip_prefix("- ")?.strip_prefix(name))
                    .map(|value| value.trim_matches(is_space))
            };
            if field("episode:").any(|own| own == episode) || listed.contains(time) {
                notes.extend(
                    field("write:")
                        .filter_map(|write| write.split(" | ").next())
                        .map(|note| note.trim_matches(is_space).to_string())
                        .filter(|note| {
                            !kept.iter().any(|folder| note.starts_with(folder.as_str()))
                        }),
                );
            }
        }
    }
    let archived: Vec<String> = notes
        .iter()
        .map(|note| format!("{}/archive/{note}", kit.system))
        .collect();
    notes.extend(archived);
    Ok(notes)
}

/// The records of a run log, each its lines from the header (`<time> <agent>
/// <skill>`) on. A line ends wherever JavaScript ends one.
fn runs(log: &str) -> Vec<Vec<&str>> {
    let is_dated = |header: &str| {
        let mut shape = "0000-00-00T".chars();
        let mut start = header.chars();
        shape.all(|expected| match start.next() {
            Some(found) if expected == '0' => found.is_ascii_digit(),
            found => found == Some(expected),
        })
    };
    let mut runs: Vec<Vec<&str>> = Vec::new();
    for line in log.split(['\n', '\r', '\u{2028}', '\u{2029}']) {
        match line.strip_prefix("## ").filter(|header| is_dated(header)) {
            Some(header) => runs.push(vec![header]),
            None => {
                if let Some(run) = runs.last_mut() {
                    run.push(line);
                }
            }
        }
    }
    runs
}

/// The Markdown files under `folder`, none when it is not there.
fn run_logs(folder: &Path) -> io::Result<Vec<PathBuf>> {
    let entries = match fs::read_dir(folder) {
        Ok(entries) => entries,
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(err) => return Err(err),
    };
    let mut logs = Vec::new();
    for entry in entries {
        let entry = entry?;
        let path = entry.path();
        if entry.file_type()?.is_dir() {
            logs.extend(run_logs(&path)?);
        } else if path.extension().is_some_and(|extension| extension == "md") {
            logs.push(path);
        }
    }
    Ok(logs)
}

/// Kore's privacy rule for kit writes: a command may not write into a note
/// marked `private: true` or `sensitivity: private`, nor outside the vault,
/// whoever asks. The kit does not know the rule for every command, so the
/// check runs before it. A note that is there and cannot be read may be
/// private, so it is refused too.
fn check_note(root: &Path, note: &str) -> Result<(), String> {
    let outside = || format!("`{note}` is not a note path inside the vault");
    if path_in_vault(note) != Some(note) {
        return Err(outside());
    }
    let path = root.join(note);
    // The nearest part of the path that exists must resolve inside the
    // vault, so neither the note nor a folder link on the way leaves it.
    let existing = path
        .ancestors()
        .find(|ancestor| fs::symlink_metadata(ancestor).is_ok())
        .unwrap_or(root);
    let is_inside = match (fs::canonicalize(existing), fs::canonicalize(root)) {
        (Ok(resolved), Ok(base)) => resolved.starts_with(base),
        _ => false,
    };
    if !is_inside {
        return Err(outside());
    }
    let source = match fs::read_to_string(&path) {
        Ok(source) => source,
        // A note that does not exist yet is new, so it is not private.
        Err(err) if err.kind() == io::ErrorKind::NotFound && !is_in_icloud_only(&path) => {
            return Ok(())
        }
        Err(err) => {
            return Err(format!(
                "`{note}` cannot be read, so Kore cannot tell whether it is private: {err}"
            ))
        }
    };
    if parse_frontmatter(split_frontmatter(&source).raw).private {
        return Err(format!(
            "`{note}` is private: Kore never lets an agent write into a private note"
        ));
    }
    Ok(())
}

/// Whether iCloud Drive holds the note and this disk only its placeholder.
fn is_in_icloud_only(path: &Path) -> bool {
    path.file_name().is_some_and(|name| {
        path.with_file_name(format!(".{}.icloud", name.to_string_lossy()))
            .exists()
    })
}

#[cfg(test)]
mod tests;
