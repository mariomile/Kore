//! The `kore` binary: clap surface + exit-code mapping. All behavior lives
//! in the library modules so integration tests exercise the same code paths.

use std::path::PathBuf;
use std::process::ExitCode;

use clap::{Parser, Subcommand};

use kore_cli::error::CliError;
use kore_cli::{agent_keys, commands, graph, mcp, mcp_http, vault_sync};

/// Read, discover, and capture notes in a Kore graph.
///
/// The graph resolves from --graph, then $KORE_GRAPH, then the nearest
/// ancestor of the current directory containing .kore/. Notes marked
/// `private: true` are never returned (and never captured into). Exit codes:
/// 0 ok, 1 error, 2 usage, 3 not found or private, 4 index missing
/// (search/tasks).
#[derive(Parser)]
#[command(name = "kore", version)]
struct Cli {
    /// Graph directory (default: nearest ancestor with .kore/, or $KORE_GRAPH)
    #[arg(long, global = true, value_name = "PATH")]
    graph: Option<PathBuf>,

    /// Emit JSON on stdout instead of human-readable text
    #[arg(long, global = true)]
    json: bool,

    /// The reason an agent gave for this write (set by `kore mcp`), kept in
    /// the agent journal so the app can show it next to the change
    #[arg(long, global = true, hide = true, value_name = "TEXT")]
    why: Option<String>,

    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Print today's daily note
    Today {
        /// Print the daily note's absolute path instead (works before the file exists)
        #[arg(long)]
        path: bool,
    },
    /// Full-text search over the graph's search index
    Search {
        /// Search terms and the app's operators (#tag, "phrase", -word, path:, file:, [key:value], is:daily, links:, updated:)
        query: String,
        /// Maximum number of results
        #[arg(long, default_value_t = 20)]
        limit: usize,
        /// hybrid (words and meaning, the default), lexical (words only), or
        /// semantic (meaning only). Hybrid falls back to lexical when the app
        /// has not built semantic vectors or the model is not on this machine.
        #[arg(long, value_enum, default_value_t = commands::search::SearchMode::Hybrid)]
        mode: commands::search::SearchMode,
    },
    /// Print a note, resolved by date, path, id, title, or alias
    Show {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// Read at most about this many tokens, cut on a line
        #[arg(long)]
        max_tokens: Option<usize>,
        /// Start at this line (1-based), to read on after a cut
        #[arg(long, default_value_t = 1)]
        from_line: usize,
    },
    /// Read several notes at once, whole or only their frontmatter
    Read {
        /// Notes to read (dates, paths, ids, titles, or aliases), at most 50
        #[arg(required = true)]
        notes: Vec<String>,
        /// Only each note's frontmatter
        #[arg(long)]
        frontmatter: bool,
        /// Read at most about this many tokens of each note
        #[arg(long)]
        max_tokens: Option<usize>,
    },
    /// Resolve a note to its absolute path (for piping into editors/tools)
    Path {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
    },
    /// Open a note in the Kore app via its kore:// deep link
    Open {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// Print the URL without launching the app
        #[arg(long, conflicts_with = "show")]
        print: bool,
        /// Ask the running app to show the note as the calling agent
        /// (kore mcp's open_note), instead of a deep link
        #[arg(long)]
        show: bool,
        /// With --show: exact text from the note to highlight (repeatable)
        #[arg(long, requires = "show")]
        highlight: Vec<String>,
    },
    /// List the graph's tasks (open ones by default), from the search index
    Tasks {
        /// Include completed tasks too
        #[arg(long)]
        all: bool,
        /// Maximum number of tasks
        #[arg(long, default_value_t = 200)]
        limit: usize,
    },
    /// Append a list item to today's daily note (or --to any note)
    Capture {
        /// The text of the item (one line; line breaks collapse to spaces)
        #[arg(required_unless_present = "stdin")]
        text: Option<String>,
        /// Read the text from stdin instead of the argument
        #[arg(long, conflicts_with = "text")]
        stdin: bool,
        /// Append an open task (`+ [ ]`) instead of a plain bullet
        #[arg(long)]
        task: bool,
        /// Target note (date, path, id, title, or alias) instead of today's daily
        #[arg(long, value_name = "NOTE")]
        to: Option<String>,
    },
    /// List the notes linking to a note, from the search index
    Backlinks {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// Only notes linking under this frontmatter key (e.g. company, author)
        #[arg(long, value_name = "KEY")]
        relation: Option<String>,
    },
    /// List the most recently updated notes, newest first
    Recent {
        /// Maximum number of notes
        #[arg(long, default_value_t = 20)]
        limit: usize,
    },
    /// List a typed tag's collection (its notes with their property values)
    Collection {
        /// The tag (case-insensitive, without the #)
        tag: String,
        /// Property key to sort by (missing values last)
        #[arg(long, value_name = "KEY")]
        sort: Option<String>,
        /// Sort descending (with --sort)
        #[arg(long, requires = "sort")]
        desc: bool,
        /// Maximum number of rows
        #[arg(long, default_value_t = 100)]
        limit: usize,
    },
    /// The graph and its index at a glance (works without an index)
    Info,
    /// The vault's agent contract (AGENTS.md) and a map of its folders: what
    /// an agent reads first (works without an index)
    Guide {
        /// Write a starter AGENTS.md (and a CLAUDE.md importing it) when the
        /// vault has none; never overwrites
        #[arg(long)]
        init: bool,
    },
    /// List every tag with its note count and whether it is a collection
    Tags,
    /// List notes newest first, with their tags
    List {
        /// Only notes carrying this tag (without the #)
        #[arg(long, value_name = "TAG")]
        tag: Option<String>,
        /// Only this kind of note
        #[arg(long, value_name = "KIND", value_parser = ["daily", "note"])]
        kind: Option<String>,
        /// Maximum number of notes
        #[arg(long, default_value_t = 50)]
        limit: usize,
    },
    /// Print a note's frontmatter properties (typed), aliases, and tags
    Properties {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
    },
    /// List the wiki links a note makes, resolved through the index
    Links {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// Only links made under this frontmatter key (e.g. company, author)
        #[arg(long, value_name = "KEY")]
        relation: Option<String>,
    },
    /// Create a note under notes/ with a title-derived filename
    New {
        /// The note's title (becomes the H1 and the filename slug)
        title: String,
        /// Seed the body from a templates/ file (by name or title),
        /// with {{date}}/{{date:iso}}/{{time}}/{{title}} expanded
        #[arg(long, value_name = "TEMPLATE")]
        template: Option<String>,
        /// Tag the note (repeatable; a typed tag seeds its template and stamps `created`)
        #[arg(long = "tag", value_name = "TAG")]
        tags: Vec<String>,
        /// Set a frontmatter property (repeatable), typed by the tags' schemas
        #[arg(long = "set", value_name = "KEY=VALUE")]
        sets: Vec<String>,
        /// Read the body from stdin (placed under the H1)
        #[arg(long, conflicts_with = "template")]
        stdin: bool,
        /// Vault-relative folder for the note instead of notes/ or a tag
        /// type's home folder (created as needed)
        #[arg(long, value_name = "FOLDER")]
        folder: Option<String>,
    },
    /// Set frontmatter properties, typed by the note's tag schemas
    Set {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// key=value pairs (lists comma-separated; relations by title)
        #[arg(value_name = "KEY=VALUE")]
        assignments: Vec<String>,
        /// Remove a property (repeatable)
        #[arg(long = "unset", value_name = "KEY")]
        unset: Vec<String>,
    },
    /// Add a #tag to a note as a trailing line (typed tags stamp `created`)
    Tag {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// The tag (with or without the #)
        tag: String,
    },
    /// Remove a note's trailing #tag line (inline tags in prose are left alone)
    Untag {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// The tag (with or without the #)
        tag: String,
    },
    /// Tick a task off by its text (or back on with --undo)
    Done {
        /// The task's text (exact, else a unique part of it)
        text: String,
        /// Only tasks in this note
        #[arg(long = "in", value_name = "NOTE")]
        in_note: Option<String>,
        /// Reopen a completed task instead
        #[arg(long)]
        undo: bool,
    },
    /// Run one of the task tools the user's agents share, over the notes
    /// themselves (JSON arguments on stdin, JSON result; `kore tasks` prints
    /// the index's checkboxes instead): list_tasks, read_task, create_task, claim_task,
    /// update_task, complete_task
    Task {
        /// The tool's name
        tool: String,
        /// The id for the task this call names, when it has none: a call run
        /// again on a newer vault names it the same
        #[arg(long, hide = true)]
        new_id: Option<String>,
    },
    /// Append a markdown block to a note (after one blank line)
    Append {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// The markdown to append
        #[arg(required_unless_present = "stdin")]
        text: Option<String>,
        /// Read the markdown from stdin instead of the argument
        #[arg(long, conflicts_with = "text")]
        stdin: bool,
    },
    /// Build or refresh the search index without the app
    Index {
        /// Rebuild every row instead of reconciling what changed
        #[arg(long)]
        rebuild: bool,
        /// Also bring semantic search's vectors up to date, with the model
        /// `kore model --download` fetches (skipped, with a warning, without it)
        #[arg(long)]
        embed: bool,
    },
    /// Show the model semantic search runs on, or download it (~330 MB, once)
    Model {
        /// Download the model unless it is already here
        #[arg(long)]
        download: bool,
    },
    /// Pull Readwise highlights and Granola meetings into the graph without the app
    /// (tokens from KORE_READWISE_TOKEN / KORE_GRANOLA_TOKEN, where notes land from
    /// the vault's .kore.json; needs Node 22+)
    Sources {
        /// Only this source (readwise or granola)
        #[arg(long, value_name = "SOURCE")]
        only: Option<String>,
        /// Also bring items from this date on (YYYY-MM-DD or RFC 3339); the
        /// default is everything since the last run, and nothing older than the
        /// first one
        #[arg(long, value_name = "WHEN")]
        since: Option<String>,
    },
    /// Print every line containing an exact text, across all notes (no index needed)
    Grep {
        /// The text to find, matched literally
        text: String,
        /// Match regardless of case
        #[arg(long, short = 'i')]
        ignore_case: bool,
        /// Maximum number of matching lines
        #[arg(long, default_value_t = 200)]
        limit: usize,
        /// Only notes under this folder or matching this glob (repeatable)
        #[arg(long = "path")]
        paths: Vec<String>,
        /// Leave out notes under this folder or matching this glob (repeatable)
        #[arg(long = "exclude")]
        excludes: Vec<String>,
        /// Resume after this match (`nextCursor` of the previous page)
        #[arg(long)]
        cursor: Option<String>,
    },
    /// The shortest chain of wiki links between two notes, either direction
    Route {
        /// Where the route starts (date, path, id, title, or alias)
        from: String,
        /// Where it ends
        to: String,
        /// Give up beyond this many links
        #[arg(long, default_value_t = 6)]
        max_hops: usize,
    },
    /// What the vault holds on a question before answering it: words found and missing, best notes
    Coverage {
        /// The question or topic, in plain words
        question: String,
        /// Maximum number of notes (1-50)
        #[arg(long, default_value_t = commands::coverage::DEFAULT_LIMIT)]
        limit: usize,
    },
    /// The notes around a note, up to two links away, ranked (named relations first)
    Neighborhood {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// 1 = direct neighbors, 2 = also their neighbors (dailies are not expanded)
        #[arg(long, default_value_t = 1)]
        depth: usize,
        /// Walk only edges under this frontmatter key (e.g. company, author)
        #[arg(long, value_name = "KEY")]
        relation: Option<String>,
        /// Return only notes carrying this tag (or a child tag)
        #[arg(long)]
        tag: Option<String>,
        /// Maximum number of notes (1-200)
        #[arg(long, default_value_t = commands::neighborhood::DEFAULT_LIMIT)]
        limit: usize,
    },
    /// Draw a folder as a canvas board (.canvas, opened by Kore and
    /// Obsidian): its notes as cards, each subfolder a group, wiki links
    /// as arrows
    Canvas {
        /// Graph-relative folder (e.g. Projects/Studio)
        folder: String,
        /// Where to write the board (default: <folder>/<folder name>.canvas)
        #[arg(long, value_name = "PATH")]
        out: Option<String>,
        /// Replace an existing board (by default an existing file is kept)
        #[arg(long)]
        force: bool,
        /// Maximum number of notes on the board
        #[arg(long, default_value_t = commands::canvas::DEFAULT_LIMIT)]
        limit: usize,
    },
    /// Graph health: broken links, orphan notes, unlinked mentions, inconsistent relations
    Lint {
        /// Only these checks, comma-separated: broken, orphans, unlinked, relations
        #[arg(long, value_name = "CHECKS", value_delimiter = ',')]
        check: Vec<String>,
        /// Maximum items per check (1-500)
        #[arg(long, default_value_t = commands::lint::DEFAULT_LIMIT)]
        limit: usize,
    },
    /// A note's place in the graph: properties, tags, outline, links, backlinks
    Explain {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
    },
    /// List the vault's agent skills (agents/skills/), or print one by name
    Skills {
        /// The skill's slug or title
        name: Option<String>,
    },
    /// The note open in the Kore app and the note tabs beside it
    Active,
    /// Replace one exact passage of a note's body (or append, with an empty
    /// --old). Nothing is written unless --old occurs in the body exactly
    /// once, so an edit never lands on a note that changed since it was read
    Edit {
        /// A YYYY-MM-DD date, graph-relative path, note id, title, or alias
        note: String,
        /// The exact current text to replace, unique in the note ("" appends)
        #[arg(long, value_name = "TEXT", allow_hyphen_values = true)]
        old: String,
        /// The replacement text
        #[arg(long, value_name = "TEXT", allow_hyphen_values = true)]
        new: String,
    },
    /// Write memory through the vault's own cyber-brain script
    /// (`kore brain remember --kind=fact --text=…`); `status` reports the
    /// kit, `trust` allows its current script, `upgrade` installs the kit
    /// Kore ships
    Brain {
        /// `status`, `trust`, `upgrade`, or the kit's own command and --option=value
        /// arguments (remember, loop open|update|close, decision new, check)
        #[arg(
            trailing_var_arg = true,
            allow_hyphen_values = true,
            value_name = "ARGS"
        )]
        args: Vec<String>,
    },
    /// Serve the graph to AI agents as an MCP server (stdio, or HTTP with --http)
    Mcp {
        /// Expose only the tools that read; refuse every write
        #[arg(long)]
        read_only: bool,
        /// Expose only vault_guide and the memory tools (a cyber-brain vault)
        #[arg(long)]
        memory_only: bool,
        /// The stdio client's name, signed onto the memory it writes
        #[arg(long, value_name = "NAME", conflicts_with = "http")]
        agent: Option<String>,
        /// Serve over HTTP on this address (e.g. 127.0.0.1:8765) instead of
        /// stdio; requires KORE_MCP_TOKEN
        #[arg(long, value_name = "ADDR")]
        http: Option<String>,
        /// Public HTTPS origin clients use (the tunnel's URL); defaults to the Host header
        #[arg(long, value_name = "URL", requires = "http")]
        public_url: Option<String>,
        /// Extra OAuth redirect URI to allow, besides Claude's and loopback ones
        #[arg(long = "redirect-uri", value_name = "URI", requires = "http")]
        redirect_uris: Vec<String>,
        /// Keep the graph's git clone in step with its remote: pull and
        /// reindex in the background, commit and push every agent write
        /// (for an always-on host)
        #[arg(long)]
        sync: bool,
        /// Seconds between background pulls (with --sync)
        #[arg(long, value_name = "SECS", default_value_t = 60, requires = "sync")]
        sync_every: u64,
    },
    /// Writes agents with a "propose" key asked for, waiting for you
    Proposals {
        #[command(subcommand)]
        action: Option<commands::proposals::ProposalsAction>,
    },
    /// Named agents' own keys for `kore mcp --http` (no app needed)
    Keys {
        #[command(subcommand)]
        action: KeysAction,
    },
    /// Kore Cloud: the vault always on for every agent, in your own
    /// Cloudflare account (free plan)
    Cloud {
        #[command(subcommand)]
        action: commands::cloud::CloudAction,
    },
    /// The read-only Library: agent homes such as ~/.claude and ~/.codex,
    /// served to local agents only (no graph needed)
    Library {
        #[command(subcommand)]
        action: Option<commands::library::LibraryAction>,
    },
    /// Pull the graph's git clone, push what kore wrote, refresh the index:
    /// one pass of what `kore mcp --sync` does in the background
    Sync {
        /// Also run `kore sources` and commit what it pulled, so a host's
        /// timer keeps Readwise and Granola flowing into the vault
        #[arg(long)]
        sources: bool,
        /// Go ahead with a pass that was paused because it would delete
        /// many notes (at least 100, or a quarter of the vault)
        #[arg(long)]
        confirm_deletions: bool,
    },
}

#[derive(Subcommand)]
enum KeysAction {
    /// Give an agent its own key, printed once; read-only unless --write
    /// or --propose
    Add {
        /// The name its writes are signed with (e.g. "Grok bot")
        name: String,
        /// Let this agent use the tools that write
        #[arg(long, conflicts_with = "propose")]
        write: bool,
        /// Offer this agent the tools that write, but keep each write as a
        /// proposal you accept or reject (`kore proposals`)
        #[arg(long)]
        propose: bool,
    },
    /// List the agents that have a key (never the keys)
    List,
    /// Remove an agent's key; it is disconnected at its next request
    Remove {
        /// The agent's name
        name: String,
    },
}

/// `kore keys`: edits the keys file, so it needs no graph.
fn run_keys(action: &KeysAction, json: bool) -> Result<(), CliError> {
    let path = agent_keys::default_path().ok_or_else(|| {
        CliError::Usage("set KORE_MCP_KEYS_FILE or HOME to say where agent keys live".into())
    })?;
    match action {
        KeysAction::Add {
            name,
            write,
            propose,
        } => {
            let access = agent_keys::Access::from_flags(*write, *propose);
            let agent = agent_keys::add(&path, name, access)?;
            if json {
                println!(
                    "{}",
                    serde_json::json!({ "name": agent.name, "key": agent.key, "access": access })
                );
            } else {
                println!("{}", agent.key);
                eprintln!(
                    "kore: key for {:?} ({}), shown once. Give it to the agent with the server's /setup.md.",
                    agent.name,
                    match access {
                        agent_keys::Access::Read => "read-only",
                        agent_keys::Access::Propose => "writes wait for you in `kore proposals`",
                        agent_keys::Access::Write => "read and write",
                    }
                );
            }
        }
        KeysAction::List => {
            let agents = agent_keys::load(&path);
            if json {
                let listed: Vec<_> = agents
                    .iter()
                    .map(|agent| serde_json::json!({ "name": agent.name, "access": agent.access }))
                    .collect();
                println!("{}", serde_json::json!({ "file": path, "agents": listed }));
            } else {
                for agent in &agents {
                    println!("{}\t{}", agent.name, agent.access.label());
                }
            }
        }
        KeysAction::Remove { name } => {
            if !agent_keys::remove(&path, name)? {
                return Err(CliError::Usage(format!(
                    "no agent called {name:?} has a key"
                )));
            }
            if json {
                println!("{}", serde_json::json!({ "removed": name }));
            }
        }
    }
    Ok(())
}

fn run(cli: &Cli) -> Result<(), CliError> {
    if let Command::Keys { action } = &cli.command {
        return run_keys(action, cli.json);
    }
    if let Command::Library { action } = &cli.command {
        return commands::library::run(action.as_ref(), cli.json);
    }
    if let Command::Model { download } = &cli.command {
        return commands::model::run(cli.json, *download);
    }
    if let Command::Cloud { action } = &cli.command {
        if !commands::cloud::needs_vault(action) {
            return commands::cloud::run(action, None);
        }
    }
    let graph = match &cli.command {
        Command::Index { .. } | Command::Sources { .. } | Command::Cloud { .. } => {
            graph::resolve_for_index(cli.graph.as_deref())?
        }
        Command::Mcp { .. } => graph::resolve_for_mcp(cli.graph.as_deref())?,
        _ => graph::resolve(cli.graph.as_deref())?,
    };
    match &cli.command {
        Command::Keys { action } => run_keys(action, cli.json),
        Command::Library { action } => commands::library::run(action.as_ref(), cli.json),
        Command::Model { download } => commands::model::run(cli.json, *download),
        Command::Cloud { action } => commands::cloud::run(action, Some(&graph.root)),
        Command::Today { path } => commands::today::run(&graph, cli.json, *path),
        Command::Search { query, limit, mode } => {
            commands::search::run(&graph, cli.json, query, *limit, *mode)
        }
        Command::Show {
            note,
            max_tokens,
            from_line,
        } => commands::show::run(
            &graph,
            cli.json,
            note,
            commands::show::Window {
                max_tokens: *max_tokens,
                from_line: *from_line,
            },
        ),
        Command::Read {
            notes,
            frontmatter,
            max_tokens,
        } => commands::read::run(&graph, cli.json, notes, *frontmatter, *max_tokens),
        Command::Path { note } => commands::path::run(&graph, cli.json, note),
        Command::Open {
            note,
            print,
            show,
            highlight,
        } => {
            let mode = if *show {
                commands::open::OpenMode::Show {
                    highlights: highlight.clone(),
                }
            } else {
                commands::open::OpenMode::DeepLink { print: *print }
            };
            commands::open::run(&graph, cli.json, note, mode)
        }
        Command::Tasks { all, limit } => commands::tasks::run(&graph, cli.json, *all, *limit),
        Command::Capture {
            text,
            stdin,
            task,
            to,
        } => commands::capture::run(
            &graph,
            cli.json,
            text.as_deref(),
            *stdin,
            *task,
            to.as_deref(),
        ),
        Command::Backlinks { note, relation } => {
            commands::backlinks::run(&graph, cli.json, note, relation.as_deref())
        }
        Command::Recent { limit } => commands::recent::run(&graph, cli.json, *limit),
        Command::Collection {
            tag,
            sort,
            desc,
            limit,
        } => commands::collection::run(&graph, cli.json, tag, sort.as_deref(), *desc, *limit),
        Command::Info => commands::info::run(&graph, cli.json),
        Command::Proposals { action } => {
            commands::proposals::run(&graph, cli.json, action.as_ref())
        }
        Command::Guide { init } => commands::guide::run(&graph, cli.json, *init),
        Command::Tags => commands::tags::run(&graph, cli.json),
        Command::List { tag, kind, limit } => {
            commands::list::run(&graph, cli.json, tag.as_deref(), kind.as_deref(), *limit)
        }
        Command::Properties { note } => commands::properties::run(&graph, cli.json, note),
        Command::Links { note, relation } => {
            commands::links::run(&graph, cli.json, note, relation.as_deref())
        }
        Command::Grep {
            text,
            ignore_case,
            limit,
            paths,
            excludes,
            cursor,
        } => commands::grep::run(
            &graph,
            cli.json,
            &commands::grep::Query {
                text,
                ignore_case: *ignore_case,
                limit: *limit,
                paths,
                excludes,
                cursor: cursor.as_deref(),
            },
        ),
        Command::Route { from, to, max_hops } => {
            commands::route::run(&graph, cli.json, from, to, *max_hops)
        }
        Command::Coverage { question, limit } => {
            commands::coverage::run(&graph, cli.json, question, *limit)
        }
        Command::Neighborhood {
            note,
            depth,
            relation,
            tag,
            limit,
        } => commands::neighborhood::run(
            &graph,
            cli.json,
            note,
            commands::neighborhood::Filters {
                depth: *depth,
                relation: relation.as_deref(),
                tag: tag.as_deref(),
                limit: *limit,
            },
        ),
        Command::Canvas {
            folder,
            out,
            force,
            limit,
        } => commands::canvas::run(
            &graph,
            cli.json,
            folder,
            commands::canvas::Options {
                out: out.as_deref(),
                force: *force,
                limit: *limit,
            },
        ),
        Command::Lint { check, limit } => {
            let checks = if check.is_empty() {
                commands::lint::Check::ALL.to_vec()
            } else {
                check
                    .iter()
                    .map(|name| commands::lint::Check::parse(name))
                    .collect::<Result<Vec<_>, _>>()?
            };
            commands::lint::run(&graph, cli.json, &checks, *limit)
        }
        Command::Explain { note } => commands::explain::run(&graph, cli.json, note),
        Command::Skills { name } => commands::skills::run(&graph, cli.json, name.as_deref()),
        Command::Active => commands::active::run(&graph, cli.json),
        Command::New {
            title,
            template,
            tags,
            sets,
            stdin,
            folder,
        } => commands::new::run(
            &graph,
            cli.json,
            title,
            template.as_deref(),
            tags,
            sets,
            *stdin,
            folder.as_deref(),
        ),
        Command::Set {
            note,
            assignments,
            unset,
        } => commands::set::run(&graph, cli.json, note, assignments, unset),
        Command::Tag { note, tag } => commands::tag::run_tag(&graph, cli.json, note, tag),
        Command::Untag { note, tag } => commands::tag::run_untag(&graph, cli.json, note, tag),
        Command::Done {
            text,
            in_note,
            undo,
        } => commands::done::run(&graph, cli.json, text, in_note.as_deref(), *undo),
        Command::Task { tool, new_id } => commands::task::run(&graph, tool, new_id.as_deref()),
        Command::Append { note, text, stdin } => {
            commands::append::run(&graph, cli.json, note, text.as_deref(), *stdin)
        }
        Command::Index { rebuild, embed } => {
            commands::index::run(&graph.root, cli.json, *rebuild, *embed)
        }
        Command::Sources { only, since } => {
            commands::sources::run(&graph.root, cli.json, only.as_deref(), since.as_deref())
        }
        Command::Edit { note, old, new } => commands::edit::run(&graph, cli.json, note, old, new),
        Command::Brain { args } => commands::brain::run(&graph, cli.json, args),
        Command::Mcp {
            read_only,
            memory_only,
            agent,
            http,
            public_url,
            redirect_uris,
            sync,
            sync_every,
        } => {
            let runner = mcp::ProcessRunner {
                exe: std::env::current_exe()?,
                graph: graph.root.clone(),
                records: !*sync,
            };
            let runner: vault_sync::AnyRunner = if *sync {
                Box::new(start_sync(&graph.root, runner, *sync_every)?)
            } else {
                Box::new(runner)
            };
            let mut server = mcp::Server::new(runner, *read_only)
                .with_memory_kit(kore_kit_script::detect(&graph.root).map(|kit| kit.system))
                .owner_named(agent.clone());
            if *memory_only {
                server = server.memory_only();
            }
            let Some(address) = http else {
                let mut server = server.for_this_machine();
                if !*sync && !*read_only {
                    server = server.commit_in_batches(&graph.root);
                }
                mcp::serve_session(&server, std::io::stdin().lock(), std::io::stdout().lock())?;
                return Ok(());
            };
            let secret = std::env::var("KORE_MCP_TOKEN").unwrap_or_default();
            if secret.trim().len() < mcp_http::MIN_SECRET_LEN {
                return Err(CliError::Usage(format!(
                    "set KORE_MCP_TOKEN to a secret of at least {} characters (e.g. `openssl rand -hex 32`)",
                    mcp_http::MIN_SECRET_LEN
                )));
            }
            let agents =
                agent_keys::parse_env(&std::env::var("KORE_MCP_AGENTS").unwrap_or_default())?;
            let options = mcp_http::HttpOptions {
                secret: secret.trim().to_string(),
                public_url: public_url.clone(),
                extra_redirects: redirect_uris.clone(),
                agents,
                keys_file: agent_keys::default_path(),
            };
            mcp_http::serve(mcp_http::HttpServer::new(server, options), address)?;
            Ok(())
        }
        Command::Sync {
            sources,
            confirm_deletions,
        } => {
            let runner = mcp::ProcessRunner {
                exe: std::env::current_exe()?,
                graph: graph.root.clone(),
                records: false,
            };
            let sync = vault_sync::VaultSync::open(&graph.root, runner, Default::default())?;
            let mut report = if *confirm_deletions {
                sync.sync_confirming_deletions()?
            } else {
                sync.sync()?
            };
            if *sources {
                // A journaled write like an agent's: committed, pushed, and
                // re-run over the same window if the Mac's push wins the race.
                let args = commands::sources::replay_args(&graph.root);
                let output = mcp::Runner::run(&sync, &args, None);
                eprint!("{}", output.text);
                if !output.success {
                    return Err(CliError::runtime(
                        "kore sources failed; nothing was committed",
                    ));
                }
                report = sync.sync()?;
            }
            if cli.json {
                let json = serde_json::to_string_pretty(&report)
                    .map_err(|err| CliError::runtime(err.to_string()))?;
                println!("{json}");
                return Ok(());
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
            for dropped in &report.dropped {
                eprintln!("kore: dropped a write that no longer applies: {dropped}");
            }
            Ok(())
        }
    }
}

/// Open the clone for syncing, run a first pass, and keep pulling every
/// `every` seconds on a background thread.
fn start_sync(
    root: &std::path::Path,
    runner: mcp::ProcessRunner,
    every: u64,
) -> Result<std::sync::Arc<vault_sync::VaultSync<mcp::ProcessRunner>>, CliError> {
    let mut sync = vault_sync::VaultSync::open(root, runner, Default::default())?;
    sync.log = true;
    let sync = std::sync::Arc::new(sync);
    if let Err(err) = sync.sync() {
        eprintln!("kore sync: {err}");
    }
    let background = std::sync::Arc::clone(&sync);
    std::thread::spawn(move || loop {
        std::thread::sleep(std::time::Duration::from_secs(every.max(5)));
        if let Err(err) = background.sync() {
            eprintln!("kore sync: {err}");
        }
    });
    Ok(sync)
}

fn main() -> ExitCode {
    kore_embed::prepare_process();
    let cli = Cli::parse();
    kore_cli::write::set_agent_why(cli.why.as_deref());
    match run(&cli) {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("kore: {err}");
            ExitCode::from(err.exit_code())
        }
    }
}
