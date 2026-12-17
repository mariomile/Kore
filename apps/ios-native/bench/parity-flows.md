# Kore Native vs Tauri: parity flow by flow

Mario, 2026-12-17: "la parità deve essere totale su tutta la piattaforma".
Tauri is the spec. Every row is a flow a person runs in Tauri, start to end,
not a screen. A Native DMG or TestFlight build ships only when no row it
covers is ✗, and "Tested" says how the row was checked on the real flow
(CI shot, unit test, a real Kore Cloud, by hand). One list for both Native
apps: the Mac thread keeps the Mac column, the iPhone thread the iPhone one.

Marks: ✓ same as Tauri · ½ partly (the note says what is missing) ·
✗ missing · ? not checked yet · n/a not on that platform in Tauri either.

Source of the Tauri rows: `apps/desktop/src/components/settings/sections.ts`
and each section's controls (legends and labels), `routing/route.ts`, and
the editor audit `bench/spec/editor-audit-2026-12-16/`.

## Sync

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Status at a glance | Sync overview: state, last sync, notes in sync, method tiles | ✓ | ? | CI shot |
| Set up Kore Cloud from zero | Set up Kore Cloud opens Cloudflare's token page (permissions filled), paste token, Kore deploys the Worker, creates the database, uploads notes with a progress bar, keeps the token in the keychain | ✗ | n/a (iPhone pairs) | |
| Join the Kore Cloud this Mac already has | (Tauri is the owner) | ½ one click via Kore's keychain entry, 86972622; needs a real Kore Cloud test | n/a | |
| Join with a pairing link | Paste or scan `kore://pair` | ✓ | ? | |
| Add a device (QR) | Add iPhone: a QR code and Copy link, code valid ten minutes | ✗ | ? | |
| Devices list | Every device with kind and last seen; remove one | ½ no remove | ? | |
| Space used | Meter of database and PDFs and images | ½ database only | ? | |
| Update the Worker | "A newer Kore Cloud is ready": paste the token again, then it updates itself | ✗ | n/a | |
| Forget on this device | Forget on this Mac, notes stay | ✓ (Disconnect) | ? | |
| Paused deletions | Notes that would be deleted, listed, Delete them anyway | ½ no list of notes | ? | |
| Notes that need review | Conflicted notes listed with links | ? | ? | |
| Versions of a note | Kore Cloud versions in the rail, preview, restore | ✓ | ? | CI shot |
| Recently deleted | List, restore | ✓ | ? | CI shot |
| GitHub sync | Connect GitHub (token, existing or new repository), sync, conflicts | ½ Mac has git backup, no GitHub connect dialog | ? | |
| iCloud Drive | Off with Kore Cloud (Mario 2026-12-13) | ✓ | ? | |
| Backup | Export and restore zip | ✓ | ? | |

## AI in Kore

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Who answers | Pick a provider, add one (provider, model id, key) | ? model id field | ? | |
| How it works | Changes notes for you, instructions | ✓ | ? | |
| Prompts | Saved prompts | ✓ | ? | |
| Tools (MCP) | Let Kore chat use your MCP servers; add by server name, command or URL, transport | ½ no add form | ? | |
| Personalities | List, edit | ✓ | ? | |
| Automations | List, edit, frequency, last run | ✓ | ? | |
| Voice memos | Transcription model, auto-format | ? auto-format | ? | |

## Connect Agents

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Add Kore to an agent | Claude, ChatGPT, Grok steps; copy JSON, instructions, key, Claude Code command | ? copy buttons | ? | |
| Remote access | Token, URL, setup prompt; block writes from remote agents | ✗ | ? | |
| What the new agent may do | Read only or write, per agent | ✗ | ? | |
| Repository access | GitHub repository URL for agents | ✗ | ? | |
| Agent skills | Install Kore's skills | ✗ | ? | |
| Memory (cyber-brain) | Memory kit field | ? | ? | |
| What they know about you | Agent knowledge page | ✓ | ? | |

## Connected apps

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Granola | Connect, folder, frequency, heading, link in daily note | ½ no frequency, heading, link options | ? | |
| Readwise | Connect, same options | ½ same | ? | |
| Calendar events | Today's meetings in Daily | ✓ | ? | |
| Contacts | People from Contacts | ✗ | ? | |

## Appearance

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Theme, color scheme, accent | Presets | ✓ | ? | |
| Custom accent color | Picker | ✗ | ? | |
| Corners, density, text size, font | | ✓ | ? | |
| Glass intensity | Slider | ✗ | ? | |
| Tabs in sidebar | | ? | ? | |

## Writing

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Editor | Markdown syntax, font, line spacing, full-width notes, spell check, smooth caret, start with a bullet, bullet after a heading, show who wrote each line | ½ smooth caret missing; others ? | ? | |
| Date & time | Date format, start week on, time format | ✓ | ? | |
| Daily notes | Folder, file name, heading | ✓ | ? | |
| Note templates | Templates folder, list, template name | ✓ | ? | |
| Tasks | Due-task reminders | ? | ? | |
| Links | Link looks | ✓ | ? | |
| Pasted links & files | Save pasted links, images, PDFs, other files; keep the page text | ✗ | ? | |
| Browser | Open links in the in-app browser, search engine | ✗ | ? | |
| Quick Entry | Shortcut | ✓ | n/a | |

## Vault

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Search | Rebuild index | ✓ | ? | |
| Semantic search | On or off, model download with progress, excluded folders | ✗ | ? | |
| OCR assets | Describe PDFs and images, automatically for new ones | ✗ | ? | |
| Obsidian compatibility | | ? | ? | |
| Convert to Kore layout | Folder mapping (daily, templates, attachments), leave out a folder, continue the vault's Git history | ½ ConvertSettings; mapping fields ? | ? | |
| Danger zone | Forget, delete vault (type its name) | ✓ | ? | |

## About

| Flow | Tauri behaviour | Mac | iPhone | Tested |
|---|---|---|---|---|
| Updates | Install updates automatically, new version | ✓ | n/a (TestFlight) | |
| What's new | Changelog | ✓ | ? | |

## Pages

Tauri routes: activity, allNotes, base, browser, canvas, chat, daily, file,
graphMap, insights, library, localGraph, memory, note, notes, search,
settings, tasks, today, trash. Each needs its own rows (every action on the
page), filled in the next pass.

## Editor

Row by row in `bench/spec/editor-audit-2026-12-16/` (Mac was 39% on
2026-12-16). Since then on Mac: tables, block keys, typing rules, code
cards, paste and copy, `#` and `@`, note embeds, IME. Left: multi-block
selection, math, mermaid, find bar over hidden syntax.
