# Kore

**One memory for you and every AI agent you use.**

Kore is a local-first notes app with **native apps for Mac and iPhone**, written
in Swift. Your notes are plain Markdown files in a folder you own, called your
**vault**. You write in it, and Claude, ChatGPT, Codex, Cursor and your other
agents read and write the same notes.

[Download](https://getkore.xyz) · [All releases](https://github.com/mariomile/Kore/releases) · [How privacy works](#sync-and-privacy) · [Build from source](#build-from-source)

![A project note beside its tasks in Kore on the Mac, and the daily note in Kore on the iPhone](docs/images/kore-mac-iphone.webp)

- **Native on Mac and iPhone.** Built with SwiftUI and Apple's own text engine,
  not a web page in a window. The apps feel at home on each device and are made
  to run at 120 Hz.
- **Your files stay yours.** No account, no export step. An Obsidian vault opens
  as it is, and any Markdown editor can open a Kore vault.
- **Agents share one memory.** What one agent learns, the next one can read.
  Each change carries the name of the agent that made it.
- **You bring the AI.** Use the Claude or ChatGPT plan you already pay for, your
  own API key, or no AI at all.

## What you can do

**Write and organize**

- Start each day in the daily note, and connect notes with `[[wiki links]]`,
  backlinks and a graph view.
- Turn a tag into a **type**, such as Project or Person, with its own
  properties, template and table, board, calendar and timeline views.
- Collect tasks from every note on one page, with due dates, priorities,
  repeats and reminders.
- Draw boards on a canvas, and read PDFs, images, diagrams and formulas beside
  your notes.
- On the Mac, split the window to keep notes, tasks and chat side by side.

**Capture**

- Save links, posts, photos and files from the iPhone share sheet.
- Record voice memos and get the transcript as a note.
- Bring in your Readwise highlights and Granola meetings.

**Work with agents**

- Chat with your vault. The Mac app uses Claude Code or Codex signed in with
  your own plan. The iPhone app uses ChatGPT sign-in or an API key.
- Connect Claude, ChatGPT and other tools over
  [MCP](https://modelcontextprotocol.io), so they can search, read and write
  your notes.
- See who wrote what, and undo what an agent changed.

## Get Kore

| | Needs | Status |
| --- | --- | --- |
| **Mac** | macOS 27, Apple Silicon | Beta |
| **iPhone** | iOS 27 | Beta, through TestFlight |

[**getkore.xyz**](https://getkore.xyz) links the newest build of each. The Mac
app is signed and notarized, and updates itself. On the
[releases page](https://github.com/mariomile/Kore/releases) it is under the
`native-mac-v…` tags, named Kore for Mac.

### Older versions

The first Kore was built with [Tauri](https://tauri.app). You can still download
it, but it gets no new features. It opens the same vault, so you can move to the
new app whenever you like.

| | Needs | Notes |
| --- | --- | --- |
| **Mac** | Apple Silicon | For Macs without macOS 27 |
| **Windows** | 64-bit PC (x64) | The only Kore for Windows today, installer not signed |
| **iPhone** | TestFlight | Replaced by the new app |

The Mac and Windows files are under the `v…` tags on the releases page. Not every
release has a Windows installer: take the newest one with a file ending in
`x64-setup.exe`. Windows may warn you because that installer is not signed.

## Your vault

A vault is a normal folder. You can move it, back it up, search it or open it
with another app:

```text
my-vault/
├── daily/2026-12-21.md     # one note per day
├── notes/some-title.md     # everything else, in any folders you like
├── templates/
├── assets/                 # images and attachments
└── .kore/                  # Kore's search index
```

The Markdown files are the source of truth. If the search index is lost, Kore
builds it again from them. Chat history is kept apart from your notes. The older
Tauri app stores it in `.kore/`, so keep that folder when you move a vault.

## Sync and privacy

Notes stay on your device until you turn on something that sends them. Kore runs
no server that sees them.

- **Kore Cloud** keeps your Mac, iPhone and remote agents in sync. It runs in
  your own Cloudflare account, which the Mac app sets up for you. Notes there
  are not end-to-end encrypted: whoever controls that account can read them.
- **GitHub, or [any Git remote](docs/generic-git-remotes.md)**, keeps a backup
  with its history.
- **AI** calls go straight from your device to the provider you chose. API keys
  stay in the system keychain.

Add `private: true` to a note's properties to keep it away from AI and out of
Kore Cloud. A Git backup still includes private notes, because it is your own
copy. [docs/privacy.md](docs/privacy.md) lists what the older Tauri app
sends, and when.

## For agents and scripts

**Remote agents** connect to your Kore Cloud address, which ends in `/mcp`. The
app shows it in **Settings → Connect Agents**, with the steps for each tool.
[What its answers promise](docs/kore-cloud-mcp.md), and what to do after an error.

**On your computer**, the `kore` command works on the vault without opening the
app. It comes inside the Mac app:

```bash
kore search "pricing decision"   # by words and by meaning
kore today                       # today's note
kore capture "Call Ada back"     # add a line to today
kore mcp                         # serve the vault to a local agent
```

See [docs/cli.md](docs/cli.md) for every command. Notes marked private are
invisible to it.

### Rules for your agents

Write your rules in a note called `AGENTS.md` at the top of the vault: where
notes go, what to leave alone, how you like to work.

```markdown
# Agent rules

- Search the vault before you answer about my work.
- Update an existing note before you create a new one.
- Meeting notes go in `Meetings/`. Leave `Journal/` alone.
```

Every agent connected through Kore Cloud or `kore mcp` gets that note, with a map
of your folders, from the `vault_guide` tool, and Kore tells it to call that tool
first. If there is no `AGENTS.md`, it gets `CLAUDE.md`. `kore guide --init` writes
both files for you and leaves any you already have alone.

Rules guide an agent, they don't block it. To keep a note away from agents, mark
it private; to stop one from writing, connect it as read only. Don't mark
`AGENTS.md` itself private, or your agents won't get it.

## Build from source

The Mac and iPhone apps need Xcode 27. They are on their own branch, not on `master`
yet, and each has its own instructions:

- [Kore for Mac](https://github.com/mariomile/Kore/tree/claude/project-thread-8mb9ds/apps/macos-native)
- [Kore for iPhone](https://github.com/mariomile/Kore/tree/claude/project-thread-8mb9ds/apps/ios-native)

`master` holds the older Tauri app, Kore Cloud and the `kore` command. You need
Node 22 or later, pnpm, Rust and CMake. On a Mac, install the Xcode Command Line
Tools too.

```bash
git clone https://github.com/mariomile/Kore.git
cd Kore
pnpm install
pnpm tauri:dev     # run Kore Dev, which sits beside an installed Kore
pnpm tauri build   # build the installer for your system
```

To see its interface without Rust, run `pnpm dev` and open
<http://localhost:1420>. It uses a demo vault.

### Where things are

```text
apps/desktop      the older Tauri app (React and Rust)
apps/cloud        Kore Cloud, a Cloudflare Worker
apps/cli          the kore command and its MCP server
apps/extension    Chrome extension that saves pages to Kore
packages/core     shared logic: Markdown, search, sync, AI
crates            shared Rust code: index, paths, on-device search model
skills            instructions that teach agents Kore's formats
design-system     colors, type, spacing and motion
docs              guides, decisions and plans
```

## Contributing

Bug reports and ideas are welcome in
[Issues](https://github.com/mariomile/Kore/issues). Before you send code, read
[CONTRIBUTING.md](CONTRIBUTING.md). [AGENTS.md](AGENTS.md) holds the full rules
of the repo, for people and coding agents alike.

## Credits and license

Kore began as a fork of
[Reflect](https://github.com/team-reflect/reflect-open), the open-source notes
app by the Reflect team. Both are under the [MIT license](LICENSE).
