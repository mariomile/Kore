# Kore Native vs Tauri iPhone app: feature parity audit

Audited 2026-12-07 on branch `claude/project-thread-kx32n2`. The Tauri iPhone app is the reference. Kore Native is the experimental SwiftUI app.

Path shorthand used in the tables:

- `M/` = `apps/desktop/src/mobile/`
- `D/` = `apps/desktop/src/`
- `C/` = `packages/core/src/`
- `N/` = `apps/ios-native/KoreNative/`
- `NW/` = `apps/ios-native/KoreWidgets/`, `NS/` = `apps/ios-native/KoreShare/`
- `TA/` = `apps/desktop/src-tauri/gen/apple/`

Status legend: ✅ same, 🟡 partial or different, ❌ missing in Native, ➕ Native only.


## Full re-audit against Tauri iPhone on master (2026-12-14)

Redone from scratch for the goal of retiring the Tauri iPhone app: 416 rows over two audits, below in full (A: screens, navigation, Settings, sync, widgets, share, deep links, Tasks, Daily, Notes, search; B: editor, note page, chat, agents, memory). Rows done in 0.3.17 read "present (0.3.17)" (15 rows): double tap on the three tabs, Daily wakes and rolls over to today, `kore://` links (today, daily, search, note by title, id or alias, append, checkbox, task), a visible message when a save fails, the chat menu (recent chats, New, Rename, Copy chat, Save as note, Delete), Copy reply and Save reply as note, and no link previews in private notes. Also carried in 0.3.17 and not rows of their own: personalities in Settings, AI in Kore, Handoff with the Mac, and the Connect Agents steps word for word as Tauri's.

## Progress after 0.3.12: views, collections, canvas and bases (2026-12-11)

Checked on a synthetic vault in the simulator, screenshots `screenshots/v312-base-*` (light and dark).

- **Saved views and view options on a type page:** views sheet (switch, new with a layout, rename, delete) written to the type note, View options (filter with conditions, multi-field sort, group, shown fields, frozen columns). `N/UI/TypeViewSheets.swift`, `N/UI/TypeViewState.swift`, `TypeViewStateTests`.
- **Collections in a note:** a collection fence draws as a live table, board, calendar or grid with its own view options; `/Type` inserts one. `N/UI/CollectionEmbed.swift`, `N/Vault/CollectionFence.swift`, `CollectionFenceTests`.
- **Canvas boards (read only):** `.canvas` files open from links, embeds and the file list. `N/UI/CanvasScreen.swift`, `N/Vault/CanvasFile.swift`, `CanvasFileTests`.
- **Bases as database pages:** a `.base` file opens as its page (`[[X.base]]`, `[[X.base#View]]`, the file list) with the base's views as table, board or gallery. Rows come from a Swift port of the core base engine (filters, sorts, formulas, groups, columns: `N/Vault/BaseFile.swift`, `BaseExpression.swift`, `BaseRun.swift`, `BaseFileEdit.swift`, `BaseEngineTests` 24). View edits (rename, add, delete, sort, group, filters, columns) are written back to the `.base` file line by line; cells edit the notes; "+ New" creates the note where the base's filters put it. `N/UI/BaseScreen.swift`.
- **Embedded bases:** `![[X.base#View]]` draws a card with the view's first rows and an open button. `N/UI/BaseEmbed.swift`.
- Same as core: `this` in a formula reads as null (core's `evaluate.ts` on master does the same), and YAML block scalars (`|`, `>`, chomping and indent indicators) and double-quoted escapes read as the `yaml` package reads them (0.3.13). One difference: a field whose every value is one `[[link]]` shows as a relation (Tauri types it text but draws the same linked chips).

Rows flipped: embedded collections and bases in a note, collection views on iPhone (table, board, calendar, gallery; timeline on type pages), `Type: #tag` slash item.

## Progress after the 2026-12-07 parity pass

Rows flipped from ❌ by this pass (verified in the simulator on a synthetic vault, screenshots `screenshots/v18-*`): pull-down global search, backlinks under each day, tag tap, callouts, tables, inline images and lightbox, link and X post cards (YouTube embeds still missing), outline rail, callout and page slash items, divider and table slash items, paste of pictures and links (file attachments still missing), tag chips in the note header, task filters, archive completed tasks, recurring `@repeat` tasks. Also done but outside these rows: keyboard toolbar with every Tauri tool, native swipe back, no black band on keyboard close, week strip follows the pager, date chips, wiki link create and aliases, `+ [ ]` tasks.

Still ❌: onboarding and vault switcher, iCloud/GitHub vaults, sync and operation pills, weekly note, daily template, embedded notes and collections, iframe and Mermaid, block action bar, swipe and zoom, Ask AI, templates, property editors by type, unlinked mentions, note history, folder actions, the advanced search operators, chat providers, memory, agents, audio.

## Progress after mirroring Tauri #888, #882, #868 (2026-12-09, build 10)

- **#888 Show pill.** All notes has one Show pill (Notes, Notes and files, No type with its count, each type with its count, Files) instead of Inbox, the tag chips and the File type chip; folder pages keep Show inside Filter. Beside the pill, Filter is a round button like Sort, so both fit an iPhone row. `N/UI/NoteList.swift` (`Show`, `showPill`), `N/UI/NotesHome.swift` (`NotesFilterSheet`). `ShowPillTests` (1), screenshots `screenshots/v29-show-{menu,type}-{light,dark}.png`.
- **#868 Attachments through Kore Cloud.** Ported `file-sync-engine.ts` to Swift: content-addressed blobs (SHA-256, uploaded only when Kore Cloud lacks them), compare-and-swap pointer writes, the Mac's settle rules (this device's unsynced bytes win; joining takes Kore Cloud's; deleted here and changed there comes back), mass-deletion pause, 95 MB cap, nothing while the Worker has no files (503/404). Files replaced or deleted by sync go to `.trash/`. Runs after the notes on every sync, even when the notes failed. `N/Sync/CloudFiles.swift`, `N/Sync/CloudFileSyncEngine.swift`, wired in `N/Sync/KoreCloudSync.swift`. A failing download no longer stops this iPhone's uploads; a "yes" to a held deletion confirms only the one shown (notes or files); an iCloud-offloaded file is not a deletion. `CloudFileSyncTests` (9, fake Kore Cloud). Not ported: the Mac's 5-minute recheck while files are off (the iPhone just asks again on its next sync) and the storage meter for R2.
- **#882 Agent names everywhere.** Not applicable: Kore Native has no agent souls or personalities to rename.
- **#887, #891.** Not on master at build time, skipped.

## Progress after mirroring Tauri #881 (2026-12-08, build 9)

Tauri #881 (flat types, table search, folder pages with direct children) on the iPhone. Checked on `bench/make-types-vault.py`'s vault, screenshots `screenshots/v28-*` (light and dark). `TypePageTests` (2).

- **Flat types:** already the case on Native. The Types list has no children, and tags are listed by their full path (`project/job-search-2026` is its own tag row), so a type's sub-tag shows once.
- **Type search:** the type page (and a type's home folder) gets a round search button first in the toolbar. It opens a field under the title that narrows the rows as you type: every word must appear, ignoring case and accents, in the title or in a field as the row shows it. Closing it keeps every row. `TypeSearch`, `TypeSearchTests` (4) (`v28-type-search-*`).
- **Folder pages:** a folder shows its subfolders as cards and only its own notes; a subfolder's notes appear once you open it. Include subfolders is opt-in per folder (`kore.folder.withSubfolders`); the old opt-out key is ignored (`v28-folder-direct-*`).
- **Sticky table header:** not applicable. The iPhone type page is a list of rows with no sticky header, so nothing shows through.

## Progress after mirroring Tauri #876 (2026-12-08, build 8)

Pinned folders and types follow the `.kore.json` contract of Tauri #876 (3b0c3e4). Checked on a copy of `bench/make-types-vault.py`'s vault, screenshots `screenshots/v27-*` (light and dark).

- **Contract:** `pinned` is an ordered list of `{folder, label?}` and `{type}`. Every other key in `.kore.json` is kept, and the file is read again right before each write, so a pin made on the Mac in the meantime survives. A folder pin whose folder is gone is skipped; a type with no notes shows at 0. `VaultPin.update`, `VaultPinsTests` (6).
- **Notes home:** a search field (a tap opens All notes with the search focused), the Pinned card with Edit (unpin button and drag handle per row, then Add folder or type), and All notes with its count (`v27-notes-home-*`, `v27-pinned-edit-*`).
- **Add folder or type:** a sheet with the types and the folder tree; a tap pins or unpins and the sheet stays open (`v27-pin-picker-*`).
- **Folder actions:** Pin to Notes or Unpin from Notes (`v27-folder-pin-*`).
- **Pushed pages:** All notes, search, folder and type pages open as cards with a round Back and swipe back (`v27-all-notes-search-*`). `PinsTests` (3) covers Edit, the picker, the search handoff with swipe back, and Unpin from the folder sheet.

## Progress after the build 7 pass (2026-12-08)

Leftovers from earlier passes, checked on the synthetic vaults, screenshots `screenshots/v26-*` (light and dark).

- **Settings, Sync row:** names what syncs the vault as the Sync page hero chooses it (`choosePrimary`, `syncSummary`): Kore Cloud, then GitHub, then iCloud Drive. It says Offline, Paused or Needs a look when sync needs you, and Off only when nothing syncs. Before, a device on Kore Cloud could read Off. `SyncRow` in `N/Sync/SyncStatus.swift`, `SyncRowTests` (4).
- **No title line:** a note with no `#` line draws its file name (or `title:`) as its title, in any vault. A `#` still being typed, daily notes and placeholder names draw none. `NoteNaming.inlineTitle`, `NoteNamingTests` (9), `NamingTests/test4` (`v26-no-title-line-*`).
- **Title first:** on a note page the type, tags and fields sit under the title, as in the vault v2 mock. When the title is the text's own `#` line they are laid under that line, and the text continues below them. `NoteTextView.belowTitle`, `NoteHeader(part: .fields)` (`v26-typed-note-title-first-*`).
- **Widget and share accent:** the appearance choices are copied to the App Group, so the widgets and the share sheet paint with the accent picked in the app, not the default indigo (`v26-share-accent-*`).
- **Updated filter:** the custom range rows have no separators (`v26-updated-sheet-*`).

## Progress after mirroring Tauri #872 (2026-12-08)

Notes in an Obsidian vault are named as Obsidian names them, as Tauri #872 (a4de718) does. Checked on the synthetic vault from `bench/make-naming-vault.py`, screenshots `screenshots/v25-naming-*` (light and dark).

- **Name:** in a vault that names files after titles (its `.obsidian/app.json` reads as JSON), a note's name is its frontmatter `title:` or else its file name, never a first `#` heading that says something else. Daily notes and notes still on a ULID placeholder file name keep their heading. `N/Vault/NoteNaming.swift` (ports `fileNameNamesNote`), used by `NoteText.summarize` for the list, search fallback, links, tasks and saves.
- **Inline title:** the open note draws its name above a leading `#` line that differs, and that line drops to Kore's `text-2xl` step (24 pt at the default text size). Decided on load, never per keystroke. `N/UI/NoteChrome.swift` (`note-inline-title`), `N/UI/MarkdownStyler.swift` (`demotesTitleLine`).
- **Folder hint:** All notes and search show the last folder in muted 12 pt text beside notes whose names collide (`sameNameFolderHints`). `NoteNaming.folderHints`, `NoteRow.folderHint`.
- Tests: `KoreNativeTests/NoteNamingTests` (8), `KoreNativeUITests/NamingTests` (3, light and dark).
- A note with no `#` line at all now draws its name too, as Tauri's inline title does (see the next section).

## Progress after the 2026-12-08 pass

Branch `claude/project-thread-8mb9ds`, checked on a synthetic vault in the simulator, screenshots `screenshots/v24-*` (light and dark).

- **Vault v2:** typed notes (type header, properties by type, Types shelf, saved views), screenshots `v24-type*`, `v24-types-*`, `v24-filter-*`, `v24-pins-*`.
- **Merged streams:** search operators, folder actions and the Updated filter; embedded notes, diagrams and pages; share sheet with daily, existing or new note, record widget, Live Activity and quick actions; note templates, daily seed, weekly note and the month picker; AI in Kore, Other AIs, agents, memory screen, connectors and sync tiles.
- **Settings mirror current Tauri master:** pages Status/Backup (Sync), Vault, Agents, Memory, Appearance, Calendar, Writing, AI in Kore, Prompts, Audio, Connected apps, About (`N/UI/Settings.swift`). AI in Kore and Other AIs (#862): `N/UI/AIPage.swift`, shots `v24-settings-ai-*`, `v24-settings-agents-*`, `v24-ai-*`. Kore Cloud space meter: `SpaceMeter` in the Sync page, `v24-settings-sync-*`.
- **Chat edits with Undo (#857/#860):** every note a chat tool changes keeps its text before and after; the line under the reply offers Undo, which writes the old text back (or trashes a note the chat created) only while the note still reads as the chat left it. `N/Chat/ChatUndo.swift`, `N/UI/ChatScreen.swift` (`activityRow`), test `KoreNativeUITests/ChatUndoTests`, shots `v24-chat-undo-*`, `v24-chat-undone-*`.
- **Connector named "Kore" (#869):** the change is in the desktop install link; the iPhone agent rows are static in both apps, so nothing to mirror.
- **Tauri #874 (sidebar, type/view wording, Chat as a nav row):** no iPhone equivalent. Native has no sidebar and no "collection" labels, Chat is already in the bottom bar.
- **Fixed in passing:** the weekly note's date range printed "7 Dec – 2026 (day: 13)" in British English; it now uses an interval format (`7–13 Dec 2026`).

Rows flipped from ❌ or 🟡 by these passes: weekly note, daily template, templates in `/`, embedded notes, iframe and Mermaid, folder actions, advanced search operators, Ask AI, property editors by type, custom AI prompts, audio memos with transcription, providers and keys, Memory screen, Agents card, Connected apps, devices and space meter, record widget and Live Activity, share destination. Already flipped before this pass (screenshots `v20-vault-*`, `v20-sync-*`, `v20-blocks-*`): onboarding and vault switcher, iCloud Drive and GitHub vaults, GitHub sync, block action bar. Still ❌: unlinked mentions, note history, collection views beyond the typed list.

How to build and test it now:

- Build signed ad hoc (`CODE_SIGN_IDENTITY=- AD_HOC_CODE_SIGNING_ALLOWED=YES`), never with `CODE_SIGNING_ALLOWED=NO`. An unsigned build has no entitlements: KoreWidgets' control widgets crash ("Can't create CHSIntentReference from OpenURLIntent") and keychain keys do not survive a relaunch, which broke the AI tests.
- Typed notes replace the old tag chips: Add tag and Remove tag live in the type header (menu "Add a type or a tag", context menu "Remove tag"), so tests and docs that looked for the chips moved there.

Method and caveats:

- Native rows were checked by reading the Swift, not file names. Line numbers are from the working tree at audit time.
- The working tree had uncommitted edits to Native (`NoteEditor.swift`, `NoteList.swift`, `NoteText.swift`, `VaultStore.swift`, `FormatBar.swift`, `MarkdownStyler.swift`, `NoteChrome.swift`) adding Add tag, `#tag` suggestions and list indent rules. They are counted as present and marked "(uncommitted)". Line numbers in those files can drift while that work continues.
- The base slash menu and editor rendering of the Tauri app come from Meowdown (`@meowdown/core`, not installed in this checkout, so its built-in item list could not be read). Kore's own slash additions were read from `D/editor/use-*-slash-items.ts`.
- Where the Tauri iPhone app itself does not expose a desktop feature (MCP chat tools, GitHub-free local sync, tabs, canvas, terminal), the row says so and is not counted as a Native gap.

---

## 1. Navigation, shell and tabs

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Floating tab bar: capsule with Daily, All, Tasks; second capsule with Chat and solid New | `M/mobile-tab-bar.tsx:93-137` | `N/UI/Shell.swift:48-140` (Liquid Glass capsules) | ✅ |
| Selected tab on a sliding tone step | `M/mobile-tab-bar.tsx:86-91` (`useSlidingIndicator`) | `N/UI/Shell.swift:152-164` (`matchedGeometryEffect`) | ✅ |
| Selection haptic on tab press | `M/mobile-tab-bar.tsx:164-167` | `N/UI/Shell.swift:144` | ✅ |
| Tab bar hides while typing | `M/mobile-tab-bar.tsx:40` (shell hides it), `M/chrome-visibility.ts` | `N/UI/Shell.swift:426-440` (`KeyboardWatch`), `N/App/KoreNativeApp.swift:64-66` | ✅ |
| Tab bar slides away when scrolling down a note, returns on scroll up | `M/screens/note.tsx:106-108`, `M/chrome-visibility.ts` | only the nav bar minimises: `N/UI/NoteEditor.swift:63` | 🟡 |
| Tapping the active tab pops to its root | `M/mobile-tab-bar.tsx:12-27` (`tabRootFor`) | `N/UI/Shell.swift:147-150`, `N/App/KoreNativeApp.swift:225` (`popToRoot`) | ✅ |
| Double-tap Daily goes to today and focuses the editor (capture) | `M/mobile-tab-bar.tsx:162-163`, `M/use-daily-arrivals.ts` | reselect brings Daily to today (`N/App/KoreNativeApp.swift:23`), no editor focus | 🟡 |
| Chat as a root tab | `M/mobile-tab-bar.tsx:117-123`, `M/screens/chat.tsx` | Chat is a zoom-in full-screen cover, not a tab: `N/App/KoreNativeApp.swift:168`, `N/UI/Shell.swift:112-127` | 🟡 |
| New button opens capture drawer: Daily, Task, Note, Record, plus a capture field | `M/capture-drawer.tsx:132-210` | `N/UI/Shell.swift:184-313` (Daily, Task, Note, Voice tiles; task field) | 🟡 |
| Pushed screens with edge swipe back | `M/mobile-stack.tsx`, `M/use-back-swipe.ts:99` | system `NavigationStack` back swipe, zoom transition `N/UI/NoteList.swift:92-96` | ✅ |
| Pull down from the top opens global search sheet | `M/pull-to-search.tsx:132`, `M/global-search-sheet.tsx` | none (search only in All notes pill `N/UI/NoteList.swift:510`) | ✅ |
| Settings entry: gear in Daily header, pushed card | `M/calendar-strip.tsx:125-128`, `M/screens/settings.tsx:195-246` | gear opens a modal sheet: `N/UI/TodayScreen.swift:128`, `N/UI/Shell.swift:316` | ✅ |
| First-run onboarding: pick iCloud Drive vault or this device | `M/onboarding-screen.tsx`, `M/onboarding-icloud-section.tsx` | none; fixed `Documents/Vault` or launch arg (`N/README` note, `N/Vault/Vault.swift:298-341` seeds starter notes) | ❌ |
| Vault switcher, new vault, iCloud or local storage | `M/screens/graphs.tsx:109-137`, `M/new-graph-drawer.tsx` | none | ❌ |
| iCloud Drive vault with pull-to-refresh sync | `M/use-icloud-refresh.ts:54` | none (no ubiquity container) | ❌ |
| Open vault from GitHub | `M/open-from-github-drawer.tsx`, `M/connect-github-drawer.tsx` | none | ❌ |
| Floating sync status pill (hidden when OK) | `M/sync-status-pill.tsx:36`, `M/sync-status.ts` | none; only a badge in Settings: `N/UI/Shell.swift:351-354` | ❌ |
| Operations pill and index progress pill | `M/operations-pill.tsx`, `M/index-progress-pill.tsx` | none (only `GlassToast`, `N/UI/Components.swift:33`) | ❌ |
| Deep links | `kore://pair` in `M/kore-cloud-pairing.tsx:95` | own scheme `korenative://pair, open, today, all, tasks, chat`: `N/App/KoreNativeApp.swift:112,250-276` | 🟡 |
| Hold a tab for recent days, notes, chats | none | `N/UI/Shell.swift:88-101,113-127`, `N/App/KoreNativeApp.swift:175-195` | ➕ |
| iPad: tab bar becomes a vertical rail | none | `N/UI/Shell.swift:62-63,74-76` | ➕ |
| "Open on folders" makes the second tab start on folders | none (Folders is a chip: `M/search-filters/filter-bar.tsx:68-74`) | `N/UI/Shell.swift:7-26`, `N/UI/NoteList.swift:123-126` | ➕ |
| Note-to-note zoom transition from rows and cards | none | `N/UI/NoteList.swift:92-96`, `N/UI/Components.swift:107-110,177` | ➕ |
| Timings sheet and harness URLs | none | `N/UI/PerfSheet.swift`, `N/UI/Shell.swift:401` | ➕ |

## 2. Daily

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Month title opens a month picker | `M/month-title.tsx`, `M/month-picker-drawer.tsx:58` (year arrows, month grid) | `N/UI/TodayScreen.swift:112-125`, picker `:200` (graphical day `DatePicker`) | 🟡 |
| Week strip, swipe week by week, tap a day | `M/calendar-strip.tsx`, `M/use-week-strip.ts` | `N/UI/TodayScreen.swift:221-263` | ✅ |
| Day pager: swipe between daily notes | `M/day-carousel.tsx`, `M/use-day-carousel.ts` | `N/UI/TodayScreen.swift:44` (three pages) | ✅ |
| Back-to-today button when away | `M/calendar-strip.tsx:72-79,147-160` | `N/UI/TodayScreen.swift:138-151` | ✅ |
| Week pill opens the weekly note | `M/calendar-strip.tsx:162-164`, `D/components/weekly/week-header` | pill shows `W<n>`, no weekly note: `N/UI/TodayScreen.swift:138-151` | ❌ |
| Day heading in accent, daily note edited inline | `M/day-slide.tsx:120-125` | `N/UI/TodayScreen.swift:159-196` | ✅ |
| Today's meetings strip, tap adds meeting to daily note and opens its note | `M/mobile-day-events.tsx:72` | `N/UI/DayEvents.swift:51-134`, `N/Vault/Meetings.swift:13` | ✅ |
| Calendar setting: Show today's meetings toggle, Open Settings row | `M/mobile-calendar-settings.tsx:46-64` | in-strip prompt "Show today's events" and Hide: `N/UI/DayEvents.swift:76-96`; no setting row | 🟡 |
| Incoming backlinks under each day | `M/day-slide.tsx:144` (`IncomingBacklinks`) | `DayPage` has no footer: `N/UI/TodayScreen.swift:159-196` | ✅ |
| Daily notes folder and format from Obsidian config | `C/graph` daily codec | `N/Vault/DailyLayout.swift:7-64` | ✅ |
| Daily note template seeded for a new day | `D/hooks/use-periodic-note-seed.ts` | none | ❌ |
| Daily widget digest kept current | `M/daily-widget-sync.tsx` | widget reads the vault itself: `NW/KoreWidgets.swift:18-26` | ✅ |

## 3. Editor

### 3a. Inline markdown and blocks

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Headings, bold, italic, strike, inline code | Meowdown (`D/editor/note-editor.tsx`) | `N/UI/MarkdownStyler.swift:143,158-160,274-277` | ✅ |
| Syntax hidden away from the caret, shown muted on the caret line | Meowdown mark mode (`D/editor/mark-mode.ts`) | `N/UI/MarkdownStyler.swift:3-8,236` | ✅ |
| Wiki links `[[a\|alias]]` styled, tap opens note | `D/editor/use-wiki-link-navigation.ts` | `N/UI/MarkdownStyler.swift:278,309`, `N/UI/NoteEditor.swift:1008-1034,1049-1056` | ✅ |
| Tapping an unresolved wiki link creates and opens the note (lazy create) | `M/screens/note.tsx:19-28`, `D/editor/resolve-wikilink.ts` | warning haptic only: `N/UI/OpenNote.swift:11-14` | 🟡 |
| Markdown links, tap opens | `D/editor/open-external-link.ts` | styled `N/UI/MarkdownStyler.swift:279`; tap handles only `.koreLink` (wiki): `N/UI/NoteEditor.swift:1015` | 🟡 |
| `#tag` styled | Meowdown | `N/UI/MarkdownStyler.swift:280` | ✅ |
| Tap a tag opens tag page or actions menu | `D/editor/use-tag-navigation.ts`, `D/editor/tag-actions-menu.tsx` | none | ✅ |
| Task checkbox tap with haptic | `M/use-task-haptics.ts` | `N/UI/NoteEditor.swift:1035-1067` (tick spring and strike sweep, `N/UI/MarkdownStyler.swift:433-490`) | ✅ |
| Bullets and numbered lists drawn as real markers, nesting as indent | Meowdown | `N/UI/MarkdownStyler.swift:251-270,390-480` | ✅ |
| Enter continues lists, numbered list continues the next number | Meowdown | `N/UI/NoteEditor.swift:346,698` | ✅ |
| Blockquote | Meowdown | `N/UI/MarkdownStyler.swift:148,215` | ✅ |
| Callouts `> [!NOTE]` | `D/editor/callout-plugin.ts`, `use-callout-slash-items.ts` | drawn as plain quote | ✅ |
| Code fences | Meowdown | `N/UI/MarkdownStyler.swift:332-390`, `N/UI/NoteEditor.swift:624` | ✅ |
| GFM tables | `D/editor/gfm-table.test.tsx` (Meowdown tables) | raw pipes | ✅ |
| Images `![[x]]` and `![](x)` drawn inline | `D/editor/vault-media-plugin.ts`, `D/components/notes/embedded-media.tsx` | not drawn, syntax shown small: `N/UI/MarkdownStyler.swift:323-330` | ✅ |
| Image lightbox with dismiss drag | `D/editor/image-lightbox.tsx`, `use-image-dismiss-drag.ts` | none | ✅ |
| Date chips for `[[YYYY-MM-DD]]` | `D/editor/date-chip-plugin.ts`, `date-chips.tsx` | shown as a wiki link to the daily note | 🟡 |
| Embedded notes `![[note]]` and collections or bases in a note | `D/components/notes/embedded-note.tsx`, `M/collection/mobile-collection-embed.tsx` | `N/UI/EmbedBlocks.swift`, `N/UI/CollectionEmbed.swift`, `N/UI/BaseEmbed.swift` | ✅ |
| Collection views on iPhone: table, board, calendar, gallery, timeline, cell editor, view options | `M/collection/*` (about 5000 lines) | `N/UI/TypeTable.swift`, `TypeLayoutViews.swift`, `TypeViewSheets.swift`, `BaseScreen.swift` | ✅ |
| Link cards, link previews, X and YouTube post embeds | `D/editor/link-card-plugin.ts`, `link-preview-cards.tsx`, `use-post-embed-resolvers.ts` | none (STATE.md: "no long-press link preview") | 🟡 |
| Embedded HTML iframe card, Mermaid diagram | `D/editor/iframe-card-plugin.ts`, `mermaid-diagram.tsx` | none | ❌ |
| Sub-page blocks | `D/editor/page-block-plugin.ts`, `use-page-slash-items.ts` | none | ❌ |
| Frontmatter: collapsed block, shown in full when caret is in it | properties header instead (see section 4) | `N/UI/MarkdownStyler.swift:46` | 🟡 |
| Hold and drag a block to reorder | `D/editor/block-drag.ts`, `block-drag-haptics.tsx` | `N/UI/BlockDrag.swift:12-348` (lift, follow, drop haptics at `:240,270,312`) | ✅ |
| Block action bar: Turn into, Date, Move, Ask AI, Delete, Duplicate, Copy | `M/block-action-bar.tsx:110-261` | none | ❌ |
| Block swipe gestures | `D/editor/block-swipe.tsx`, `block-swipe-gestures.ts` | none | ❌ |
| Block zoom | `D/editor/block-zoom.tsx` | none | ❌ |
| Outline rail with jump list | `M/screens/note.tsx:170`, `D/components/notes/note-outline-rail.tsx` | none | ✅ |
| Ask AI on selected text, custom AI prompts | `D/editor/ai-menu/`, `M/ai-prompt-drawer.tsx` | none | ❌ |
| Autosave after typing pause, reload on outside change, three-way merge on conflict | `D/editor/note-session.ts`, `D/components/note-conflict-banner.tsx`, `conflict-note-view.tsx` | autosave 400 ms `N/UI/NoteEditor.swift:1071`, disk watcher `:298`, conflict copy `N/Vault/Vault.swift:202-216` and toast `N/UI/NoteEditor.swift:44` | 🟡 |
| Editor options: smooth caret, start with bullet, bullet after heading | `M/screens/settings.tsx:273-292` | none; Native has Autocorrect and Check spelling instead: `N/UI/Shell.swift:374-379` | 🟡 |
| Pinned note and private note flags kept in frontmatter | `D/lib/note-pin`, `M/note-actions-menu.tsx:155-185` | pin: `N/Vault/Graph.swift:294`; `private` pill only: `N/UI/NoteChrome.swift:54-72` | 🟡 |

### 3b. Slash menu

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Opens on `/` at line start or after a space, narrows as you type, Esc closes | Meowdown slash menu (`D/editor/note-editor.tsx:357,709`) | `N/UI/SlashMenu.swift:7-204`, `N/UI/NoteEditor.swift:396-492` | ✅ |
| Heading 1, 2, 3 | Meowdown | `N/UI/SlashMenu.swift:9,13-15` | ✅ |
| To-do, Bullet list, Numbered list, Quote, Code block | Meowdown | `N/UI/SlashMenu.swift:16-20` | ✅ |
| Link to note | Meowdown wiki link | `N/UI/SlashMenu.swift:21` | ✅ |
| Date (Tauri `/now` time, date) | `D/editor/note-editor.tsx:256` | "Today's date" only: `N/UI/SlashMenu.swift:22`, `N/UI/NoteEditor.swift:575` | 🟡 |
| Image from Photos | Meowdown, `D/editor/use-asset-persistence.ts` | picks and saves to `attachments/` but is not drawn; STATE.md says it did nothing on simulator: `N/UI/NoteEditor.swift:647-690` | 🟡 |
| Divider, table and other Meowdown base items | Meowdown (not verifiable here) | none | 🟡 |
| Callout: Note, Tip, Warning and the other kinds | `D/editor/use-callout-slash-items.ts:29` | none | ✅ |
| Insert a note template | `D/editor/use-template-slash-items.ts:38` | none (no templates) | ❌ |
| Embed a link, Embed HTML | `D/editor/use-embed-slash-items.ts:30,41` | none | ❌ |
| Page (sub-page) | `D/editor/use-page-slash-items.ts:18` | none | ✅ |
| Type collection `Type: #tag` | `D/editor/use-collection-slash-items.ts:42` | `N/UI/SlashMenu.swift` (`.collection`) | ✅ |
| Keyword search ("task", "h1", "photo") | Meowdown | `N/UI/SlashMenu.swift:58-85` | ✅ |

### 3c. Keyboard toolbar

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Slash command button | `M/formatting-toolbar.tsx:48` | `N/UI/FormatBar.swift:11,15` | ✅ |
| Cycle list style | `M/formatting-toolbar.tsx:52` | `N/UI/FormatBar.swift:16`, `N/UI/NoteEditor.swift:806` | ✅ |
| Cycle checklist and task | `M/formatting-toolbar.tsx:57` | `N/UI/FormatBar.swift:17`, `N/UI/NoteEditor.swift:818` | ✅ |
| Link note | `M/formatting-toolbar.tsx:62` | `N/UI/FormatBar.swift:18` | ✅ |
| Add tag (opens tag picker on note page, types `#` on daily) | `M/formatting-toolbar.tsx:67`, `M/screens/note.tsx:74-78` | `N/UI/FormatBar.swift:19`, `N/UI/NoteEditor.swift` case `.tag` (uncommitted) | ✅ |
| Outdent, Indent (disabled when they cannot act), Move up, Move down | `M/formatting-toolbar.tsx:79-99` | `N/UI/FormatBar.swift:20-23,50-72`, `N/UI/NoteEditor.swift:854,882` | ✅ |
| Insert image (iPhone only) | `M/formatting-toolbar.tsx:104` | `N/UI/FormatBar.swift:24` | ✅ |
| Hide keyboard | `M/formatting-toolbar.tsx:117` | `N/UI/FormatBar.swift:25` | ✅ |
| Hold to repeat on indent and move | none seen | `N/UI/FormatBar.swift:46,74-89` | ➕ |
| Liquid Glass capsule above keyboard, turns into suggestions | none | `N/UI/FormatBar.swift:1-6,98-100` | ➕ |

### 3d. Link and tag suggestions, paste, drop

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| `[[` suggestions as you type | `D/editor/use-editor-autocomplete.ts:40`, `wiki-autocomplete-entries.ts` | `N/UI/NoteEditor.swift:388-402`, `N/Vault/VaultStore.swift:243-256` (title or path only, no aliases) | 🟡 |
| `#tag` suggestions as you type | Meowdown tag autocomplete | `N/UI/NoteEditor.swift:404-440`, `N/Vault/VaultStore.swift:159` (uncommitted) | ✅ |
| Paste: URL becomes link card, files become attachments (Pasted links and files setting) | `D/components/settings` "Pasted links & files" section, `D/editor/use-asset-persistence.ts` | default `UITextView` paste only | 🟡 |
| Drop images and files into the note | `D/editor/vault-media-plugin.ts` | none | ❌ |
| Wiki link hover or long-press preview | `D/editor/use-wiki-link-hover-preview.tsx` | none (list rows have a long-press preview, editor does not) | ❌ |

## 4. Note page chrome

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Header bar with back and Note actions menu; title appears in bar after scrolling | `M/screens/note.tsx:122-134,84-118` | `N/UI/NoteEditor.swift:63,69-100` (system nav bar) | ✅ |
| Folder breadcrumb above the title | `D/components/note-folder-breadcrumb.tsx` | `N/UI/NoteChrome.swift:17-40` | ✅ |
| Properties header: typed fields, tap to edit each | `D/components/notes/note-properties-header.tsx`, `note-field-list.tsx`, `D/editor/editor-note-properties.tsx` | read-only pills; tap opens raw frontmatter for typing: `N/UI/NoteChrome.swift:54-72`, `N/UI/NoteEditor.swift:741` | 🟡 |
| Property editors by type (select, multi-select, checkbox, date, relation, number) | `D/components/tags/property-editors.tsx` and siblings, `M/collection/mobile-cell-editor-drawer.tsx` | none | ❌ |
| Tag chips, note type field, tag config (schema, icon) | `D/components/tags/tag-chips.tsx`, `tag-config-sheet.tsx`, `D/components/notes/note-type-field.tsx` | tags show only as frontmatter pill `tags: a, b` | 🟡 |
| Type editor: a relation property's Target and a reverse property's Of list only types (sidebar Types incl. empty ones, icon and display name, "Any note" first, plain tags never, a stale stored target kept, menu scrolls at ~13 rows), Tauri #930 | `D/components/tags/tag-config-sheet.tsx` and its property editor | none: Native reads a type's schema (`N/UI/NoteFields.swift` `target`) but has no editor for a type's properties; Add a property writes the note's frontmatter only (`N/UI/NoteProperties.swift` `AddPropertySheet`) | ❌ |
| Add tag to note (picker with existing tags, create new) | `M/screens/note.tsx:30-51`, `D/components/notes/note-type-picker.tsx` | `N/UI/NoteList.swift:811-830` `AddTagSheet`, `N/Vault/NoteText.swift:75-110` (uncommitted) | ✅ |
| Note icon and cover | `M/note-appearance-drawer.tsx`, `D/components/notes/note-icon-picker.tsx`, `note-cover-picker.tsx` | none | ❌ |
| Incoming backlinks section under the note: collapsible, grouped by source, line snippets, load more | `M/incoming-backlinks.tsx:18-109`, `M/incoming-backlink-group.tsx` | footer with title and one context line per source: `N/UI/NoteChrome.swift:75-110`; plus toolbar count and sheet `N/UI/Backlinks.swift:6-67`, data `N/Vault/Graph.swift:47` | 🟡 |
| Tapping a daily-note backlink opens Daily at that date | `M/incoming-backlinks.tsx:26-27` | opens the note page | 🟡 |
| Unlinked mentions | `D/components/unlinked-mentions-panel.tsx` (desktop panel; iPhone uses `showBacklinks={false}`) | none | ❌ |
| Note actions: Add tag | `M/note-actions-menu.tsx:125-136` | `N/UI/NoteEditor.swift:92` (uncommitted) | ✅ |
| Note actions: Add or change icon, Add or change cover | `M/note-actions-menu.tsx:137-166` | none | ❌ |
| Note actions: Move to | `M/note-actions-menu.tsx:168-181`, `M/move-to-drawer.tsx` | `N/UI/NoteEditor.swift:91` and `N/UI/FolderPicker.swift:5-82` | ✅ |
| Note actions: Pin or Unpin | `M/note-actions-menu.tsx:182-196` | `N/UI/NoteEditor.swift:83-86` | ✅ |
| Note actions: Make private or public | `M/note-actions-menu.tsx:197-210` | none (only a `private` pill in the header) | ❌ |
| Note actions: Share | `M/note-actions-menu.tsx:211-222`, `M/share.ts` | `N/UI/Components.swift:236-249` (`ShareLink` of the file URL) | ✅ |
| Note actions: Delete with confirm | `M/note-actions-menu.tsx:223-234`, `M/note-delete-dialog.tsx` | `N/UI/NoteEditor.swift:1126-1137` (moves to vault `.trash`) | ✅ |
| Note actions: Rename (with link rewrite) | rename by editing the title (`D/editor/title-rename.ts`, `rename-coordinator.ts`) | `N/UI/NoteEditor.swift:87-90,1114`, `N/Vault/NoteFiles.swift:19` | ✅ |
| Note actions: Properties, Copy Link | none in the menu | `N/UI/NoteEditor.swift:93-95`, `N/UI/Components.swift:236-243` | ➕ |
| Weekly note header | `D/components/weekly/week-header` | none | ❌ |
| Protected (private) note view and sync conflict notice | `D/components/protected-note-view.tsx`, `sync-conflict-notice.tsx` | none | ❌ |
| Note history | `D/components/note-history-dialog.tsx` (desktop) | none | ❌ |
| Anchored files: Quick Look for non-note files from lists | `D/components/asset-viewer-dialog.tsx`, `M/file-row-list.tsx` | `N/UI/NoteList.swift:99,361-400` | ✅ |

## 5. All notes list

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Search pill on top, no title | `M/screens/all-notes.tsx:152-181` | `N/UI/NoteList.swift:510-540`, header `:82` | ✅ |
| Sort: field (Last updated, Title) times direction (Newest, Oldest, A to Z, Z to A), summary shown | `M/all-notes-sort-drawer.tsx:14-38` | Menu with Last edited and Title only, no direction: `N/UI/NoteList.swift:41,173-184` | 🟡 |
| List and grid layout toggle, remembered | `M/layout-toggle.tsx`, `M/screens/all-notes.tsx:182` | `N/UI/NoteList.swift:547-582`, `@AppStorage` `:13` | ✅ |
| Note cards in grid | `M/note-card-grid.tsx` | `N/UI/NoteList.swift:672-708` | ✅ |
| Filter chip: Reset | `M/search-filters/filter-bar.tsx:63-67` | `N/UI/NoteList.swift:246` | ✅ |
| Filter chip: Folders (opens folder page) | `M/search-filters/filter-bar.tsx:68-74` | `N/UI/NoteList.swift:249` | ✅ |
| Filter chip: File type | `M/search-filters/filter-bar.tsx:75-81`, `file-kind-drawer.tsx` | `N/UI/NoteList.swift:253`, picker `:146-149` | ✅ |
| Filter chip: Pinned | `M/search-filters/filter-bar.tsx:82` | `N/UI/NoteList.swift:256` | ✅ |
| Filter chip: Tags, multi-select, nested tags match | `M/search-filters/tag-filter-drawer.tsx`, `filter-state.ts` (`tags: string[]`) | single tag only: `N/UI/NoteList.swift:259`, `TagPicker :143` | 🟡 |
| Filter chip: Linked to, Linked by (note pickers) | `M/search-filters/filter-bar.tsx:88-101`, `note-picker-drawer.tsx` | `N/UI/NoteList.swift:262-267,465-476` | ✅ |
| Filter chip: Updated with custom range | `M/search-filters/updated-filter-drawer.tsx` | presets Today, 7 days, 30 days: `N/UI/NoteList.swift:45-55` | 🟡 |
| Filter chip: Daily notes | `M/search-filters/filter-bar.tsx:107-110` | `N/UI/NoteList.swift:271` | ✅ |
| Typing `#` switches the chip row to tag suggestions | `M/screens/all-notes.tsx:197-200,290-310` | none (a `#` in the field is plain text) | ❌ |
| Filters persist across navigation | `M/screens/all-notes.tsx:48-54` (lifted to shell) | `@State` in the screen, lost on tab rebuild | 🟡 |
| Folder page: back, title with parent path, subfolders with counts, notes, loose files section | `M/screens/folder.tsx:43-222`, `M/folder-rows.tsx`, `M/folder-row.tsx` | `N/UI/NoteList.swift:194-240,327-400` | ✅ |
| Folder actions: New note here, New subfolder | `M/folder-actions-drawer.tsx:50-60` | `N/UI/NoteList.swift:220-235,478` | ✅ |
| Folder actions: Rename, Move to, Move to Trash | `M/folder-actions-drawer.tsx:61-90` | none | ❌ |
| Folder: Include subfolders switch | `M/folder-actions-drawer.tsx:70-80`, `M/screens/folder.tsx:58-81` | none | ❌ |
| Folder sort follows the shared sort setting | `M/screens/folder.tsx:72-80` | none (sort not applied to folder view) | 🟡 |
| Swipe a row to reveal round Move, Pin, Delete | `M/swipeable-note-row.tsx:69-120`, `M/use-note-row-swipe.ts` | `N/UI/Components.swift:107-160,240-262` | ✅ |
| Long-press row menu with live note preview (Open, Pin, Move, Copy Link, Share, Delete) | none | `N/UI/Components.swift:180-200`, `NotePreview :251` | ➕ |
| Search hit highlighting in rows | `M/highlighted-text.tsx` | `N/UI/NoteList.swift:655-668` | ✅ |
| Meaning-based "Related by meaning" under results | `M/note-search-feed.ts:120` (`recall`) | `N/UI/NoteList.swift:303-325`, `N/Search/SemanticIndex.swift:12` (on-device embeddings) | ✅ |
| Empty states: No notes yet, No matches, No matching files, error with Try again | `M/screens/all-notes.tsx:185-250` | `N/UI/NoteList.swift:483-503` (no error state) | 🟡 |
| New folder alert | `M/folder-actions-drawer.tsx` | `N/UI/NoteList.swift:161-165` | ✅ |
| Scroll position restore | `M/use-scroll-restore.ts` | tabs kept alive in a stack: `N/App/KoreNativeApp.swift:216-222` | ✅ |

## 6. Search

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Free-text full-text search over title and body | `C/indexing/search-query.ts`, `M/note-search-feed.ts` | FTS5 `N/Vault/SearchIndex.swift:4-89`, fallback title filter `N/Vault/VaultStore.swift:53-79` | ✅ |
| `#tag` token, repeatable, nested match | `C/indexing/filter-query.ts:3-13` | none (words only) | ❌ |
| `tag:name`, `-tag:name`, `-#tag` | `C/indexing/filter-query.ts:229-232` | none | ❌ |
| `path:CRM/`, `-path:`, `file:name`, `-file:` | `C/indexing/filter-query.ts:255,329`, folder route builds `path:"…/"` `M/search-filters/filter-state.ts:68-74` | none (folder page filters in memory) | ❌ |
| `is:daily`, `is:pinned` | `C/indexing/filter-query.ts:345-350` | via chips only | 🟡 |
| `links:Target`, `linked-from:Target` | `C/indexing/filter-query.ts:355,64` | via Linked to and Linked by chips only | 🟡 |
| `updated:>D`, `updated:<D`, `updated:D` | `C/indexing/filter-query.ts:382` | presets only | ❌ |
| `prop:key`, `prop:key=value`, `[key:value]` | `C/indexing/filter-query.ts:10-12` | none | ❌ |
| `"exact phrase"`, `-word` exclusion | `C/indexing/filter-query.ts:14-20` | none | ❌ |
| Typed tokens and chips compose into one query | `M/search-filters/filter-state.ts:197-250` | chips AND each other in memory: `N/UI/NoteList.swift:402-446` | 🟡 |
| Global search sheet (pull down), recent-first feed when empty | `M/global-search-sheet.tsx` | none | ✅ |
| Settings search field | `M/screens/settings.tsx:219-226`, `M/settings-search.ts` | none | ❌ |
| Task search | `M/screens/tasks.tsx:209-215` | `N/UI/TasksScreen.swift:92` | ✅ |
| Search in Kore from Siri or Shortcuts | none | `N/Intents/NoteIntents.swift:23-35`, `N/UI/NoteList.swift:117-121` | ➕ |
| Spotlight indexed entities (notes, folders, tasks) | none | `N/Intents/NoteEntities.swift:10-172`, `N/Intents/NoteSearchIndex.swift` | ➕ |

## 7. Tasks

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Views: Inbox, Today, Upcoming, Projects, All, with counts | `M/screens/tasks.tsx:239-268`, `D/lib/tasks/task-view-labels.ts` | chips without counts: `N/UI/TasksScreen.swift:94-103`, `N/Vault/TaskViews.swift:14-37` | 🟡 |
| Done view (completed history) | "Show archived" filter `M/task-filters-drawer.tsx:58` | Done chip: `N/Vault/TaskViews.swift:13-25`, `N/Vault/Tasks.swift:143` | ✅ |
| Groups: Current, Overdue, Upcoming by day, then per note | `M/screens/tasks.tsx:307-320`, `M/task-group.tsx` | `N/Vault/TaskViews.swift:98-179`, `N/UI/TasksScreen.swift:34-80` | ✅ |
| Filters drawer: Pinned notes, Current, Overdue, Upcoming, Other notes, Show archived | `M/task-filters-drawer.tsx:17-22,58` | none | ✅ |
| Archive completed tasks button | `M/screens/tasks.tsx:216-226,193-196` | none (ticked tasks leave the list, no archive step) | ✅ |
| Tick a task with haptic; row stays struck until archive | `M/task-row.tsx:40-48`, `D/lib/tasks/recently-completed` | `N/UI/TasksScreen.swift:287-336,189-235` (ring fill, strike sweep, Undo toast) | 🟡 |
| Undo toast after tick | none | `N/UI/TasksScreen.swift:119-124,229` | ➕ |
| Quick-edit sheet: edit text | `M/task-edit-sheet.tsx:227` (full note editor in sheet) | `N/UI/TasksScreen.swift:379-470` (plain text field) | 🟡 |
| Schedule chips: Today, Tomorrow, Next week, Pick date, Clear | `M/task-edit-sheet.tsx:266-297`, `M/date-grid.tsx` | `N/UI/TasksScreen.swift:411-452` | ✅ |
| Priority chips `!` medium and `!!` high | `M/task-edit-sheet.tsx:298-307` | `N/UI/TasksScreen.swift:429-440` | ✅ |
| Priority and due shown on the row (flag, date label, overdue in red) | `M/task-row.tsx` | `N/UI/TasksScreen.swift:322-352` | ✅ |
| Complete or Reopen from sheet | `M/task-edit-sheet.tsx:311-319` | tick on the row only | 🟡 |
| Convert to bullet | `M/task-edit-sheet.tsx:320-328` | none | ❌ |
| Open note from sheet | `M/task-edit-sheet.tsx:329-337` | `N/UI/TasksScreen.swift:453-461` | ✅ |
| Delete task | `M/task-edit-sheet.tsx:338-346` | none | ❌ |
| Add a task from a group header (+) | `M/task-group.tsx:84-85` | none; adding goes through New, Task: `N/UI/Shell.swift:228-241,303-312` | 🟡 |
| Empty state with "Add a task" button | `M/screens/tasks.tsx:285-297` | `N/UI/TasksScreen.swift:111-116,250-269` (per-view copy, no button) | 🟡 |
| Recurring tasks `@repeat(weekly)`; completing spawns the next | `C/indexing/task-repeat.ts:1-50` | token tolerated when parsing a due stamp only: `N/Vault/TaskViews.swift:45`; no spawn on tick | ✅ |
| Due time `@HH:MM`, task reminders | `C/markdown/task-due.ts:12-43`, `D/components/task-reminders-runner.tsx` | time tolerated, not shown or edited: `N/Vault/TaskViews.swift:45`; no reminders | ❌ |
| Quick Add natural language ("tomorrow 3pm p1 #Project") | `C/indexing/quick-add.ts` (desktop `D/components/tasks/task-quick-add.tsx`; not on iPhone) | none | n/a |
| Projects view from project notes and linked projects | `M/screens/tasks.tsx:99-103`, `D/lib/tasks/use-task-projects` | `N/Vault/TaskViews.swift:116` (tasks in regular notes by note) | 🟡 |
| Child tasks indented by depth | list grouping | `N/Vault/Tasks.swift:50-75`, `N/UI/TasksScreen.swift:335` | ✅ |
| Long-press task menu: Edit, Priority, Open note | none | `N/UI/TasksScreen.swift:44-59` | ➕ |
| Complete task from Siri, Shortcuts, widget | none (widget is recording and daily only) | `N/Intents/NoteIntents.swift:102`, `NW/KoreWidgets.swift:18-26` | ➕ |

## 8. Chat

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Header: history, title pill, new chat | `M/screens/chat.tsx:32-60` | `N/UI/ChatScreen.swift:136-153` | ✅ |
| Starter suggestions ("Summarize my week", "What should I focus on today?", "Which follow-ups am I missing?") plus your saved prompts | `M/chat-suggestions.tsx:15-17,59-73` | `N/UI/ChatScreen.swift:203-240` (greeting with name, suggestions) | 🟡 |
| Providers on iPhone: OpenAI, Anthropic, Google, OpenRouter, OpenAI-compatible, ChatGPT sign-in | `C/ai/provider-catalog.ts:92-139`, `M/add-ai-provider-drawer.tsx:59` | Anthropic key and on-device Apple Intelligence only: `N/Chat/ChatModels.swift:57-95`, `N/Chat/AnthropicEngine.swift:7`, `N/Chat/AppleEngine.swift:7` | 🟡 |
| Add AI provider flow (provider, model, base URL, key, default, consent) | `M/add-ai-provider-drawer.tsx:51-255`, `M/ai-provider-consent.tsx` | single Anthropic key field: `N/UI/ChatScreen.swift:1098-1116` | 🟡 |
| Manage provider: make default, default model, remove | `M/ai-provider-actions-drawer.tsx` | Remove key only: `N/UI/ChatScreen.swift:1101` | 🟡 |
| Keys in device keychain, never synced | `M/screens/settings.tsx:299` | `N/Chat/Keychain.swift:6-52` | ✅ |
| Model picker grouped by provider | `M/chat-model-drawer.tsx:20-53` | `N/UI/ChatScreen.swift:895-960` (4 models) | 🟡 |
| Effort slider (Low to Max) | none on iPhone | `N/UI/ChatScreen.swift:968-1010` | ➕ |
| Custom system prompt | `M/chat-system-prompt-drawer.tsx:23` | "Your instructions" text: `N/UI/ChatScreen.swift:1124-1128`, `N/Chat/ChatModels.swift:158` | ✅ |
| Greeting name setting | none | `N/UI/ChatScreen.swift:1118-1123` | ➕ |
| Vault tools: search, read, recent, daily, collection, set property, edit note, read assets, web pages | `C/ai/chat/tools.ts:237-443` | 10 tools: `N/Chat/VaultTools.swift:25-45` (search, read, recent, daily, tags, tasks, add to today, append, edit, create, complete task) | 🟡 |
| Memory tools (log episode, record decision, loops) | `C/ai/chat/memory-tools.ts` | none | ❌ |
| Tag and type tools | `C/ai/chat/tag-tools.ts` | `list_tags` only | 🟡 |
| MCP servers and connectors in chat | desktop only: Settings "Chat tools" section (`D/components/settings/sections.ts:62`); not on iPhone | none | n/a |
| Private notes never sent to cloud models | `C/ai/checkers.ts` (`cloudSafe*`) | `N/Chat/VaultTools.swift:249`, footer `N/UI/ChatScreen.swift:1116` | ✅ |
| Attachments: photo or file | `M/chat-composer.tsx:175-183`, `C/ai/chat/attachment-files.ts` | photos, camera, recent photos: `N/UI/ChatAdd.swift:10-102`, `N/Chat/ChatAttachments.swift:6-80` | 🟡 |
| Attach a note as context (`@` mention) | `C/ai/chat/mentions.ts` | note chips: `N/UI/ChatScreen.swift:290-305` (`NotePicker :1023`) | ✅ |
| Context chip "all notes in vault" | `M/chat-composer.tsx:102-106` | none | ❌ |
| Steer a streaming reply with a typed message, Stop | `M/chat-composer.tsx:76-120,201-218` | Stop only: `N/UI/ChatScreen.swift:487` | 🟡 |
| Dictation into the composer | none | `N/Chat/Dictation.swift:10-116`, `N/UI/ChatScreen.swift:460` | ➕ |
| History: list, switch, delete | `M/chat-history-drawer.tsx:42-82` | drawer with pinned and recents, rename, delete: `N/UI/ChatScreen.swift:754-893`, `N/Chat/ChatModels.swift:182-232` | ✅ |
| Pin and rename chats | none | `N/Chat/ChatModels.swift:208-220` | ➕ |
| "Made with AI": notes the chat wrote | none | `N/UI/ChatScreen.swift:779`, `N/UI/ChatAdd.swift:330`, `N/Chat/ChatAttachments.swift:81` | ➕ |
| Citations in answers navigate to the note | `M/screens/chat.tsx:6-9` (settled markdown citations) | `[[links]]` rendered and tappable: `N/UI/ChatScreen.swift:638` (`MarkdownText`) | ✅ |
| Tool activity chips | `M/screens/chat.tsx:6-9` | `N/Chat/ChatModels.swift:10-30` | ✅ |
| Chat changes notes directly, one Undo away | `D/components/chat/chat-change-card.tsx` (#860) | Undo on each change line: `N/Chat/ChatUndo.swift`, `N/UI/ChatScreen.swift` (`activityRow`) | ✅ |
| On-device model, free, offline | none | `N/Chat/AppleEngine.swift:7-218` | ➕ |
| Empty state without provider: "Add an AI provider" button to Settings | `M/screens/chat.tsx:84-100` | demo or on-device fallback: `N/Chat/ChatModels.swift:134-137` | 🟡 |
| Retry a failed reply | none seen | `N/UI/ChatScreen.swift:576` | ➕ |

## 9. Settings

Tauri iPhone Settings is a list of pages (Vault card at the top, then Sync, Agents, Connected apps, AI, Appearance, Writing, About) with a search field: `M/settings-home.tsx:19-80`, `M/screens/settings.tsx`. Native Settings is one modal sheet with five sections: `N/UI/Shell.swift:316-419`.

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Settings home with Vault card (name, note count, storage) and page rows | `M/settings-home.tsx:44-80`, `M/screens/settings.tsx:229-246` | Vault section with name, notes, list source: `N/UI/Shell.swift:344-349` | 🟡 |
| Search settings | `M/screens/settings.tsx:219-226`, `M/settings-search.ts` | none | ❌ |
| Vault: switch or create vault, storage (iCloud or device) | `M/screens/settings.tsx:248-257` | none | ❌ |
| Memory page (Episodes, Overview, session detail) | `M/screens/memory.tsx:26-109`, `M/screens/settings.tsx:261-267` | none | ❌ |
| Sync > Status hero, Sync method tiles, Devices list, Kore Cloud space meter | `M/settings-sync-overview.tsx:20-52` | Kore Cloud page: status, host, device, Notes in sync: `N/UI/CloudSettings.swift:7-119` | 🟡 |
| Sync > GitHub: Connect, status, Delete files anyway, Disconnect | `M/settings-github-sync-group.tsx:57-89` | none | ❌ |
| Sync > Kore Cloud pairing (QR link opened from Camera, confirm once) | `M/kore-cloud-pairing.tsx:95-164` | paste or open `kore://pair` link, connect: `N/UI/CloudSettings.swift:56-80`, `N/App/KoreNativeApp.swift:92-112` | ✅ |
| Sync > confirm paused mass deletion | `M/settings-sync-overview.tsx:36` (`onConfirmDeletions`) | `N/UI/CloudSettings.swift:160-180` | ✅ |
| Sync > Disconnect this device | `D/components/settings` Kore Cloud section | `N/UI/CloudSettings.swift:105-119` | ✅ |
| Agents: "Add Kore to" Claude, ChatGPT, Grok (connect from Mac) | `M/settings-agents-group.tsx:13-14` | none | ❌ |
| Connected apps: Granola, Readwise connector drawers | `M/connectors-group.tsx:18-40`, `M/connector-drawer.tsx` | none | ❌ |
| Connected apps: Calendar toggle and Open Settings | `M/mobile-calendar-settings.tsx:46-64` | none (prompt in Daily only) | 🟡 |
| AI: provider rows, Add AI provider, System prompt | `M/screens/settings.tsx:296-322` | Chat > AI page: `N/UI/Shell.swift:393-397`, `N/UI/ChatScreen.swift:1068-1130` | 🟡 |
| AI: custom AI prompts (add, edit, remove) | `M/screens/settings.tsx:325-345`, `M/ai-prompt-drawer.tsx` | none | ❌ |
| AI: Audio memos (auto-format, spoken language, transcription model per provider) | `M/screens/settings.tsx:350-395` | none | ❌ |
| Appearance: Theme (six themes plus system), Accent color, Text size, Font, Line spacing, Corners | `M/settings-appearance-group.tsx:100-136` | follows system light and dark only; Text size picker in Editor section: `N/UI/Shell.swift:357-373` | 🟡 |
| Appearance: Haptic feedback switch | `M/settings-appearance-group.tsx:137-141` | none (always on) | ❌ |
| Writing: Smooth caret animation, Start with a bullet, Bullet after a heading | `M/screens/settings.tsx:273-292` | none | ❌ |
| Writing: Date and time, Note templates, Tasks, Pasted links and files, All notes, Browser sections | `D/components/settings/sections.ts:72-83` (desktop pages; the iPhone shows only Editor) | none | n/a |
| Autocorrect and Check spelling toggles | none | `N/UI/Shell.swift:374-379`, `N/UI/Theme.swift:147-155` | ➕ |
| About: Notes count, Version, Privacy Policy | `M/screens/settings.tsx:405-423` | Version and Timings: `N/UI/Shell.swift:399-405` (no Privacy Policy) | 🟡 |
| Obsidian compatibility, Convert to Kore layout, Danger zone | `D/components/settings/sections.ts:93-96` (Vault page, desktop) | none | n/a |

## 10. Sync

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Kore Cloud live two-way sync | `C/cloud`, `C/sync`, `M/kore-cloud-pairing.tsx` | `N/Sync/CloudSyncEngine.swift:20-304`, `N/Sync/KoreCloudSync.swift:12-268`, `N/Sync/CloudClient.swift:97` | ✅ |
| Three-way line merge of notes edited on two devices | `C/sync/note-merge.ts` | `N/Sync/NoteMerge.swift:15-287` (ported line for line) | ✅ |
| Same-line conflicts keep both, offer Keep both | STATE.md 0.162.0 (#765), `D/components/sync-conflict-notice.tsx` | both versions kept in the merge, no notice: `N/Sync/NoteMerge.swift:3-12` | 🟡 |
| Local conflict copy when the file changed under the editor | `D/components/note-conflict-banner.tsx` | conflict copy file plus toast: `N/Vault/Vault.swift:202-216`, `N/UI/NoteEditor.swift:44` | 🟡 |
| Status words: Synced, Syncing with step, Needs review, Error, Offline | `M/sync-status.ts:36-94` | enum on, syncing, offline, paused: `N/UI/Shell.swift:332-339`, `N/Sync/KoreCloudSync.swift:13` | 🟡 |
| Floating status pill when something needs attention | `M/sync-status-pill.tsx:36` | none | ❌ |
| Devices list and storage meter (500 MB), nearly-full warning | `M/settings-sync-overview.tsx:43-50` | notes in sync count only: `N/UI/CloudSettings.swift:98` | ❌ |
| Mass-deletion guard with confirmation | STATE.md 0.159.0 | `N/UI/CloudSettings.swift:160-180` | ✅ |
| Version history and trash on the server | STATE.md 0.159.0 (#736) | none (local `.trash` only: `N/Vault/NoteFiles.swift:62-65`) | ❌ |
| GitHub sync and backup | `M/settings-github-sync-group.tsx`, `M/use-github-sync-summary.ts` | none | ❌ |
| iCloud Drive vault | `M/use-icloud-refresh.ts` | none | ❌ |
| Private notes and hidden folders stay on device | STATE.md 0.164 line | `N/UI/SyncPage.swift:301` | ✅ |
| Attachments through Kore Cloud (R2 blobs) | `C/cloud/file-sync-engine.ts` (#868) | `N/Sync/CloudFileSyncEngine.swift` | ✅ |

## 11. Memory and agents

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Memory screen: Episodes tab, Overview (NOW, loops, decisions, writes), episode detail | `M/screens/memory.tsx:26-109`, `D/components/memory/memory-overview` | none | ❌ |
| Empty state "Memory isn't set up in this vault" | `M/screens/memory.tsx:66-75` | none | ❌ |
| Agents card: connect Claude, ChatGPT, Grok through Kore Cloud | `M/settings-agents-group.tsx`, STATE.md 0.166.0 | none | ❌ |
| Agent presence, live highlights in the vault | `D/components/agent-presence`, `D/editor/agent-live-plugin.ts` | none | ❌ |
| Kore MCP tools for outside agents | `kore mcp` (desktop CLI) | none (chat has its own tools) | n/a |

## 12. Widgets, Shortcuts, Share, capture

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Today widget: open tasks and latest lines, small, medium, large | `TA/RecordingWidget/DailyNoteWidget.swift:62-64` | `NW/KoreWidgets.swift:18-26` (small, medium, lock-screen rectangular and circular; tap a task to tick) | ✅ |
| Record audio memo widget | `TA/RecordingWidget/RecordAudioWidget.swift:35-37` | none | ❌ |
| Recording Live Activity and Dynamic Island with Stop | `TA/RecordingWidget/RecordingActivityWidget.swift` | none | ❌ |
| Control Center controls: Add to Today, New Note | none | `NW/KoreWidgets.swift:181-201` | ➕ |
| Share extension: destination choice (daily note, existing note, new note), files preview | `TA/ShareExtension/ShareChoices.swift:109-247`, `ShareFilesPreview.swift` | always today's daily note, with an optional thought: `NS/ShareViewController.swift:191-232,249-261` | 🟡 |
| Share extension: links, text, images | `TA/ShareExtension/ShareView.swift` | links, text, up to 5 photos: `NS/ShareViewController.swift:38-100` | ✅ |
| Audio memo recording with AI transcription and auto-format | `M/recording-drawer.tsx`, `M/audio-memo-provider.tsx`, `M/use-native-audio-recorder.ts` | on-device dictation to a daily line only: `N/UI/Shell.swift:285-300`, `N/Chat/Dictation.swift:10` | 🟡 |
| Siri or Shortcuts: start and stop recording | `docs/porting/upstream-mobile/native-entry-points.md` | none | ❌ |
| App Intents: Add to Today, New Note, Open Note, Find Notes, Create Note, Append to Note, Complete Task, Search in Kore | none | `N/Intents/CaptureIntents.swift:20-82`, `N/Intents/NoteIntents.swift:8-136`, `N/App/KoreShortcuts.swift:4-38` | ➕ |
| Quick actions on the app icon (new note, record) | `docs/porting/upstream-mobile/native-entry-points.md` | none | ❌ |
| Add to Today control opens the task field | none | `N/UI/Shell.swift:257-262` | ➕ |

## 13. Gestures and haptics

| Feature | Tauri (evidence) | Native (evidence) | Status |
|---|---|---|---|
| Haptic vocabulary: selection, toggle, action, lift, snap, drop, success, warning, error; user switch | `D/lib/haptics.ts:25-60`, `M/settings-appearance-group.tsx:137` | system feedback generators at use sites (e.g. `N/UI/NoteEditor.swift:1062-1064`, `N/UI/BlockDrag.swift:240,270,312`); no switch | 🟡 |
| Edge swipe back on pushed screens | `M/use-back-swipe.ts:99-324` | system back swipe | ✅ |
| Swipe a note row for Move, Pin, Delete | `M/use-note-row-swipe.ts` | `N/UI/Components.swift:107-160` | ✅ |
| Swipe between days, swipe the week strip | `M/use-day-carousel.ts`, `M/use-week-strip.ts` | `N/UI/TodayScreen.swift:44,221` | ✅ |
| Pull down from the top to search | `M/pull-to-search.tsx` (snap haptic at `:132`) | none | ❌ |
| Hold a block, drag to reorder, haptic on lift, snap, drop | `D/editor/block-drag-haptics.tsx` | `N/UI/BlockDrag.swift` | ✅ |
| Swipe on a block | `D/editor/block-swipe-gestures.ts` | none | ❌ |
| Long-press toolbar button repeats | none | `N/UI/FormatBar.swift:74-89` | ➕ |
| Long-press a tab, a row, a chat, a task for a menu | none | `N/UI/Shell.swift:88-127`, `N/UI/Components.swift:180`, `N/UI/ChatScreen.swift:880`, `N/UI/TasksScreen.swift:44` | ➕ |
| Edge swipe opens the chat drawer, swipe left closes | none | `N/UI/ChatScreen.swift:73` | ➕ |
| Reduced motion respected | `M/use-reduced-motion.ts` | `N/UI/Shell.swift:71,149`, `N/UI/Motion.swift` | ✅ |

---

## Gaps by priority

Ordered by daily-use importance. Sizes are relative: small is under about 150 lines in one file, medium is 150 to 600 lines across a few files or one new screen, large is a new subsystem or more than 600 lines.

### P1. Editor (daily writing)

1. Draw images inline (and lightbox) | ❌ | Render `![[x]]` and `![](x)` as a text attachment in `MarkdownStyler` and make the photo insert from `/` and the toolbar actually land. Mirror `D/editor/vault-media-plugin.ts`, `image-lightbox.tsx`, `use-asset-persistence.ts`. Size: medium.
2. Tap a `#tag` to open it | ❌ | Add a `.koreTag` attribute in `MarkdownStyler` and route a tap to All notes filtered by that tag. Mirror `D/editor/use-tag-navigation.ts`, `tag-actions-menu.tsx`. Size: small.
3. Wiki link behaviour | 🟡 | Create and open an empty note when an unresolved `[[link]]` is tapped; resolve aliases in suggestions and tap; open external `[text](url)` links. Mirror `D/editor/resolve-wikilink.ts`, `wiki-autocomplete-entries.ts`, `open-external-link.ts`. Size: small.
4. Callouts and tables | ❌ | Style `> [!KIND]` blocks and GFM tables in `MarkdownStyler`, add Callout rows to the slash menu. Mirror `D/editor/callout-plugin.ts`, `use-callout-slash-items.ts`, `gfm-table`. Size: medium.
5. Slash menu extras | ❌ | Add Callout, Template, Embed link, Page, `/now` time, divider and table items. Mirror `D/editor/use-*-slash-items.ts`. Size: small (items only; the blocks are separate rows).
6. Date chips | 🟡 | Draw `[[YYYY-MM-DD]]` as a chip with relative label. Mirror `D/editor/date-chip-plugin.ts`. Size: small.
7. Paste and drop | ❌ | Paste a URL as a link, paste or drop images and files into `attachments/`. Mirror `D/editor/use-asset-persistence.ts`, `vault-media-plugin.ts`. Size: medium.
8. Block action bar | ❌ | Long-press a block for Turn into, Date, Move, Duplicate, Copy, Delete beside the existing drag. Mirror `M/block-action-bar.tsx`. Size: medium.
9. Link cards, embeds, post embeds, Mermaid, HTML iframe | ❌ | Draw `![[note]]` embeds and URL link cards first; the rest are lower value. Mirror `D/editor/link-card-plugin.ts`, `D/components/notes/embedded-note.tsx`. Size: large.
10. Outline rail | ❌ | A heading jump list at the right edge. Mirror `D/components/notes/note-outline-rail.tsx`. Size: small.
11. Editor settings | ❌ | Smooth caret, start with a bullet, bullet after a heading. Mirror `M/screens/settings.tsx:273-292`, `D/editor/default-bullet.ts`. Size: small.
12. Ask AI on selection and custom AI prompts | ❌ | Selection menu with prompts that run through the chat engine. Mirror `D/editor/ai-menu/`, `M/ai-prompt-drawer.tsx`. Size: medium.

### P2. Tags, properties, backlinks, note chrome

13. Properties editing by type | 🟡 | Replace raw frontmatter typing with per-type editors (select, multi, checkbox, date, number, relation). Mirror `D/components/notes/note-properties-header.tsx`, `D/components/tags/property-editors.tsx`. Size: large.
14. Tag chips and note types | ❌ | Show tags as chips under the title, tap opens the tag or collection page; read tag schema from the index. Mirror `D/components/tags/tag-chips.tsx`, `D/components/notes/note-type-field.tsx`. Size: medium.
15. Backlinks section parity | 🟡 | Make the footer collapsible, group by source note with several line snippets and load more, and open a daily-note source in Daily at that date; also show backlinks under each day. Mirror `M/incoming-backlinks.tsx`, `M/incoming-backlink-group.tsx`, `M/day-slide.tsx:144`. Size: medium.
16. Note icon and cover | ❌ | Add icon and cover in the note menu, drawn above the title. Mirror `M/note-appearance-drawer.tsx`, `D/components/notes/note-cover.tsx`. Size: medium.
17. Make private or public | ❌ | Toggle `private` in frontmatter from the note menu. Mirror `M/note-actions-menu.tsx:197-210`. Size: small.
18. Weekly notes | ❌ | W pill opens the weekly note, weekly header. Mirror `C/graph` weekly path, `D/components/weekly/week-header`. Size: small.

### P3. Tasks

19. Filters drawer and Archive | ❌ | Bucket toggles (Pinned notes, Current, Overdue, Upcoming, Other notes), Show archived, and an Archive button that hides this session's completed tasks. Mirror `M/task-filters-drawer.tsx`, `M/screens/tasks.tsx:193-226`, `D/lib/tasks/task-filters`. Size: medium.
20. Recurring tasks | ❌ | On tick, spawn the next occurrence for `@repeat(...)`; show the repeat in the row and sheet. Mirror `C/indexing/task-repeat.ts`. Size: small.
21. Due time and reminders | ❌ | Read, show and set `@HH:MM`; local notifications for due tasks. Mirror `C/markdown/task-due.ts`, `D/components/task-reminders-runner.tsx`. Size: medium.
22. Task sheet actions | 🟡 | Add Complete or Reopen, Convert to bullet, Delete; add a "+" on group headers and an "Add a task" empty-state button; view counts on the chips. Mirror `M/task-edit-sheet.tsx:311-346`, `M/task-group.tsx:84`, `M/screens/tasks.tsx:262-264`. Size: small.

### P4. Search and All notes

23. Search operators | ❌ | Parse `#tag`, `tag:`, `path:`, `file:`, `is:daily`, `is:pinned`, `links:`, `linked-from:`, `updated:`, `prop:`, `[key:value]`, quotes and `-` exclusions into SQL over the index. Port `C/indexing/filter-query.ts` and `search-query.ts` to Swift (as `NoteMerge` was ported). Size: large.
24. Global search sheet and pull-to-search | ❌ | Pull down from the top of any root screen to open a full-screen search with the All notes feed. Mirror `M/pull-to-search.tsx`, `M/global-search-sheet.tsx`. Size: medium.
25. Typed `#` tag suggestions row in All notes | ❌ | When the query ends in `#x`, replace the chip row with matching tags and turn a pick into a tag filter. Mirror `M/screens/all-notes.tsx:290-310`, `filter-state.ts:168-200`. Size: small.
26. Multi-tag filter, custom Updated range, filter persistence | 🟡 | Tags drawer with multi-select and nested match, before and after dates, filter state kept at the shell. Mirror `M/search-filters/tag-filter-drawer.tsx`, `updated-filter-drawer.tsx`. Size: medium.
27. Sort field and direction | 🟡 | Add direction to the sort sheet and apply it to folder pages. Mirror `M/all-notes-sort-drawer.tsx`. Size: small.
28. Folder actions | ❌ | Rename, Move to, Move to Trash and Include subfolders switch on the folder page. Mirror `M/folder-actions-drawer.tsx`, `M/screens/folder.tsx:58-81`. Size: medium.

### P5. Settings and shell

29. Settings structure | 🟡 | Pages (Sync, Agents, Connected apps, AI, Appearance, Writing, About) with a search field and vault card. Mirror `M/settings-home.tsx`, `M/settings-search.ts`. Size: medium.
30. Appearance | 🟡 | Theme list, accent, font, line spacing, corners, haptics switch; needs a settings model feeding `Theme.swift`. Mirror `M/settings-appearance-group.tsx`. Size: medium.
31. Vault switcher, onboarding, iCloud Drive vault | ❌ | First-run choice between iCloud Drive and this device, vault list and New vault. Mirror `M/onboarding-screen.tsx`, `M/screens/graphs.tsx`, `M/use-icloud-refresh.ts`. Size: large.
32. About: Privacy Policy and note count | 🟡 | Add the two rows. Mirror `M/screens/settings.tsx:405-423`. Size: small.
33. Connected apps and Calendar setting | ❌ | Granola and Readwise connector drawers, Calendar toggle row. Mirror `M/connector-drawer.tsx`, `M/mobile-calendar-settings.tsx`. Size: medium.

### P6. Chat

34. More providers and keys | 🟡 | Add OpenAI, Google, OpenRouter, OpenAI-compatible (base URL) and ChatGPT sign-in beside Anthropic; model list per provider, default, remove. Mirror `C/ai/provider-catalog.ts`, `M/add-ai-provider-drawer.tsx`, `M/ai-provider-actions-drawer.tsx`. Size: large.
35. Chat tools parity | 🟡 | Add collection listing, set property, read assets, web page tools and the memory tools. Mirror `C/ai/chat/tools.ts`, `memory-tools.ts`, `tag-tools.ts`. Size: medium.
36. Steering and context chip | 🟡 | Let a typed message steer a streaming reply; show the vault scope chip. Mirror `M/chat-composer.tsx:76-120`. Size: small.
37. Saved prompts as suggestions | 🟡 | Show custom prompts under the starter list. Mirror `M/chat-suggestions.tsx:73`. Size: small.
38. Chat as a root tab | 🟡 | Decide whether Chat should be a tab like Tauri; today it is a cover. Mirror `M/mobile-tab-bar.tsx:117`. Size: small.

### P7. Sync status

39. Sync status pill and wording | ❌ | Floating pill when syncing, needs review, error or offline; Synced, Syncing with step, Needs review wording. Mirror `M/sync-status-pill.tsx`, `M/sync-status.ts`. Size: small.
40. Devices list and space meter | ❌ | Show paired devices and the 500 MB meter from the Worker. Mirror `M/settings-sync-overview.tsx`, `D/components/settings` sync devices. Size: medium.
41. Keep both notice for same-line conflicts and a conflict banner | 🟡 | Surface merged conflicts and offer resolution. Mirror `D/components/sync-conflict-notice.tsx`, `note-conflict-banner.tsx`. Size: medium.
42. GitHub sync and backup | ❌ | Connect, status, disconnect, delete files anyway. Mirror `M/settings-github-sync-group.tsx`, `M/connect-github-drawer.tsx`. Size: large.
43. Server version history and trash | ❌ | Expose Kore Cloud trash and history. Mirror STATE.md 0.159.0 (#736). Size: medium.

### P8. Memory, agents, capture, widgets

44. Memory screen | ❌ | Episodes and Overview from the vault's memory contract. Mirror `M/screens/memory.tsx`, `D/components/memory/memory-overview`. Size: medium.
45. Agents card | ❌ | "Add Kore to" Claude, ChatGPT, Grok with Connect through Kore Cloud. Mirror `M/settings-agents-group.tsx`. Size: small.
46. Audio memos with transcription | 🟡 | Record audio, save the file, transcribe with a provider and auto-format; show a recording drawer. Mirror `M/recording-drawer.tsx`, `M/audio-memo-provider.tsx`, `M/use-native-audio-recorder.ts`. Size: large.
47. Record widget, Live Activity, Siri start or stop recording, quick actions | ❌ | Needs the recording above first. Mirror `TA/RecordingWidget/*`. Size: medium.
48. Share extension destination | 🟡 | Let the user choose daily note, an existing note or a new note. Mirror `TA/ShareExtension/ShareChoices.swift`, `ShareView.swift`. Size: medium.
49. Collection views (table, board, calendar, gallery, timeline) and embedded bases | ✅ | Done in 0.3.12. Mirror `M/collection/*`. Size: large.
50. Template notes and daily template seed | ❌ | Insert templates from `/` and seed new daily notes. Mirror `D/lib/note-templates.ts`, `D/hooks/use-periodic-note-seed.ts`. Size: medium.

## Appendix: re-audit 2026-12-14, part A

### Parity audit A: Tauri iPhone (origin/master) vs native SwiftUI (apps/ios-native/KoreNative)

Scope: screens, navigation, menus, gestures, Settings, vault management, sync, widgets/share/Shortcuts/deep links, Tasks, Daily, Notes home/folders/types/bases/canvases, search. Excludes editor internals and chat/agents/memory screens.

Paths: Tauri files are under `apps/desktop/src/` (`mobile/...` unless a prefix is given). Native files are under `apps/ios-native/KoreNative/` (or `KoreWidgets/`, `KoreShare/`). Status: present = found and read in native; missing = no code found; different = exists but behaves differently or only partly.

| Area | Feature (Tauri behaviour, concrete) | Tauri file:line | Native status | Native file or note | User impact |
|---|---|---|---|---|---|
| Shell | Three root tabs Daily / Notes / Tasks in a floating glass capsule, sliding selection indicator | mobile-tab-bar.tsx:121 | present | UI/Shell.swift KoreTabBar (glassEffect capsule, matchedGeometry indicator) | high |
| Shell | Second capsule: Chat button + solid "New" (+) button | mobile-tab-bar.tsx:146 | present | UI/Shell.swift KoreTabBar pair | high |
| Shell | Chat opens as a sheet grown out of the Chat button, shrinks back | mobile-tab-bar.tsx:191 | present | KoreNativeApp.swift fullScreenCover + .zoom transition from chatSource | medium |
| Shell | Tap the tab you are on returns to its root screen | mobile-shell.tsx:109 | present | KoreNativeApp.popToRoot (pops path; Notes also posts koreNotesHome) | high |
| Shell | Double-tap Daily tab: jump to today and focus today's editor with caret at end (capture gesture) | mobile-shell.tsx:129 | present (0.3.17) | reselect only pops the stack; no double-tap handling (grep: none in App/ or Shell.swift) | medium |
| Shell | Double-tap Notes tab: open All notes with the search field focused | mobile-shell.tsx:116 | present (0.3.17) | no double-tap handler | low |
| Shell | Double-tap Tasks tab: focus the search field | mobile-shell.tsx:125 | present (0.3.17) | no double-tap handler | low |
| Shell | Hold Daily tab: menu "Recent days" (Today, Yesterday, 4 more calendar days) | tab-hold-menu.tsx:85 | different | KoreNativeApp.quickItems lists Today plus the last days that actually have a note (up to 6) | low |
| Shell | Hold Notes tab: "Recently opened" notes (this phone's open history), "No notes opened yet" empty row | tab-hold-menu.tsx:113 | different | quickItems(.all) lists the 6 most recently modified notes, not opened; no empty row | medium |
| Shell | Hold Chat button: "Recent chats" (6), opens that conversation | tab-hold-menu.tsx:150 | present | Shell.swift recentChats Menu (5 chats, loadRecentChats) | low |
| Shell | Tasks tab has no hold menu | mobile-tab-bar.tsx:138 | present | quickItems(.tasks) returns [] | low |
| Shell | Tab bar slides away on scroll down, returns on scroll up | chrome-visibility.ts | present | UI/BarVisibility.swift hidesTabBarOnScroll | medium |
| Shell | Tab bar hidden while the keyboard is up; formatting toolbar takes its slot | mobile-shell.tsx:168,185 | present | KeyboardWatch + FormatBar.swift | high |
| Shell | Selected blocks: block action bar replaces the tab bar | mobile-shell.tsx:168 | present | UI/BlockSelection.swift BlockActionBar in safeAreaBar | medium |
| Shell | Pull down from top opens global search on Daily, Tasks and note pages (not the Notes tab) | mobile-shell.tsx:31,79 | different | UI/GlobalSearch.swift PullToSearch is on Daily, Notes list and Tasks; not on note pages | medium |
| Shell | Pull indicator while pulling | pull-to-search.tsx | present | GlobalSearch.swift "Search" capsule that arms with haptic | low |
| Shell | Edge swipe back on stacked screens (also from anywhere on page) | use-back-swipe.ts | present | UI/Shell.swift SwipeBack | high |
| Shell | Wake to today: foregrounding the app on a later calendar date lands on today | use-wake-to-today.ts:12 | present (0.3.17) | TodayScreen keeps the `day` state it was opened on; no scenePhase/day-change hook in App or TodayScreen | high |
| Shell | App left open across midnight rolls "today" over (useToday) | screens/daily.tsx:28 | present (0.3.17) | no day-change observer; the `day` stays on the old date | medium |
| Shell | Flush dirty notes/settings and commit when app goes to background | mobile-app.tsx:57 | present | NoteEditor.swift:667 didEnterBackground begins a background task and saves; KoreCloudSync flushes | high |
| Shell | iCloud vault: nudge downloads and re-reconcile on resume | use-icloud-refresh.ts:54 | present | App/ICloudRefresh.swift, session.sceneActive() | medium |
| Shell | Status layer above tab bar: operation-failure pills, index progress pill, sync pill | status-layer.tsx | different | SyncStatusPill (UI/SyncStatusPill.swift), FirstReadPill/AudioMemoPill overlay, GlassToast; no operation-failure pill queue | medium |
| Shell | Sync status pill: glyph only, tap opens Settings, Sync | sync-status-pill.tsx:43 | present | Shell.swift openSync -> SettingsSheet(start: .sync) | medium |
| Shell | Index progress pill (semantic indexing, pulsing dot) | index-progress-pill.tsx:24 | different | FirstReadPill shows first-read progress; semantic indexing runs silently (indexMeanings) | low |
| Shell | Operations pills for failed note operations (move, delete, etc.) | operations-pill.tsx:41 | different | errors surface as alerts/toasts per screen (fileError, folderError); no shared pill | low |
| Shell | Focus mode bar (step away chrome, pill to exit) | mobile-shell.tsx:161 | present | UI/FocusMode.swift FocusModeBar | low |
| Shell | iPad: tab bar as rail | mobile-tab-bar.tsx (none) | present | native extra: vertical KoreTabBar on regular width | low |
| Shell | Error boundary screen on a render crash | mobile-error-boundary.tsx | missing | no equivalent (SwiftUI); nothing to port | low |
| Daily | Month title centred with chevron; tap opens month picker sheet | calendar-strip.tsx:153 | present | TodayScreen.swift header + MonthPicker | high |
| Daily | Month picker: year pager (prev/next year) over a 12-month grid | month-picker-drawer.tsx:65 | present | TodayScreen.swift MonthPicker (month grid, year arrows) | medium |
| Daily | Settings gear top-left opens Settings as a pushed card | calendar-strip.tsx:137 | present | TodayScreen.swift NavigationLink SettingsRoute | high |
| Daily | "Today" pill appears when away from today, jumps back | calendar-strip.tsx:83 | present | TodayScreen.swift header Today pill | high |
| Daily | "W<n>" pill opens the visible week's weekly note | calendar-strip.tsx:186 | present | TodayScreen.swift W pill -> IsoWeek.summary; Vault/IsoWeek.swift | medium |
| Daily | Week strip: swipe weeks (browse without changing the selected day), dots for days with notes | calendar-strip.tsx:61 | different | TodayScreen WeekStrip swipe moves the selected day by a week; dots present | low |
| Daily | Tap a strip day selects it; carousel follows | calendar-strip.tsx:97 | present | TodayScreen.go(to:) | high |
| Daily | Swipeable day carousel (page per day), strip follows mid-swipe | day-carousel.tsx | present | TodayScreen horizontal ScrollView pager, `heading` follows | high |
| Daily | Today's calendar events strip; one tap creates a named meeting note (+ attendee notes) | mobile-day-events.tsx | present | UI/DayEvents.swift DayEventsStrip + Vault/Meetings.swift | medium |
| Daily | Incoming backlinks section under the day, with options sheet | day-slide.tsx:147 | present | UI/BacklinkGroups.swift | medium |
| Daily | "On this day" section under the day | day-slide.tsx:148 | present | UI/OnThisDayFooter.swift, Vault/OnThisDay.swift | low |
| Daily | Daily note file born on first keystroke, never on open | day-slide.tsx | present | TodayScreen header comment; store.exists check | medium |
| Daily | Drag a block onto a strip day to move it (header names target, month hold pages the strip) | calendar-strip.tsx:148 | present | UI/DayDrop.swift, TodayScreen dropTitle | medium |
| Daily | Pinch in on the day to zoom out to the month | (no Tauri equivalent) | present | native extra: UI/MonthZoom.swift | low |
| Daily | Daily widget digest sync to the App Group | daily-widget-sync.tsx:26 | present | widgets read the vault directly; WidgetCenter.reloadAllTimelines on change | medium |
| Notes home | Search field on top; focusing hands off to All notes with search focused | screens/notes-home.tsx:61 | present | NoteList.swift home search pill pushes Place(focusSearch: true) | high |
| Notes home | Pinned card: folders and types pinned (shared .kore.json), counts, empty hint | screens/notes-home.tsx:80 | present | NotesHome.swift NotesHomeList (also pinned notes) | high |
| Notes home | Pinned "Edit": unpin button per row and drag handle to reorder, "Done" | screens/notes-home.tsx:239 | present | NotesHome.swift PlaceRow editing, PinDrop onDrag | medium |
| Notes home | "Add folder or type" opens a searchable picker (Types, Folders) | pin-picker-drawer.tsx:55 | present | NotesHome.swift PinPickerSheet | medium |
| Notes home | Types section: every unpinned type with note count, opens its type page | screens/notes-home.tsx:144 | present | NotesHome.swift types card + TypesListView | medium |
| Notes home | "All notes" row with live count | screens/notes-home.tsx:120 | present | NotesHome.swift All notes row | high |
| Notes home | "Recently deleted" row only when Kore Cloud is on | screens/notes-home.tsx:127 | present | NotesHome.swift (cloud.connected) | medium |
| Notes home | Canvases index reachable from home | (Tauri: via canvas back fallback only, components/canvas/canvas-index.tsx) | present | native extra: Canvases row, FileRoute.canvases | low |
| Notes home | Bases index (list of .base files) reachable | components/bases/bases-index.tsx:43 | missing | FileRoute has no bases list; bases open only from a file/link | low |
| Notes home | Segmented Notes / Folders / Types switch | (not in Tauri home) | present | native extra: NotesHome.swift SegmentedPicker | low |
| All notes | Back + search field + Sort button + list/grid toggle in one bar | screens/all-notes.tsx:175 | present | NoteList.swift All-notes chrome (Back, SearchPill, Filter, LayoutToggle, Sort) | high |
| All notes | Sort sheet: Last updated (newest/oldest), Last opened, Title (A-Z/Z-A); tinted button when non-default | all-notes-sort-drawer.tsx:14 | present | NoteList.swift Sort enum + SortSheet (5 orders) | medium |
| All notes | Filter chip bar: File type, Tags, Linked to, Linked by, Updated | search-filters/filter-bar.tsx:62 | different | NotesFilterSheet: Tag, Property, Linked to, Updated, plus Show (notes/files/types); no File type picker, no Linked by | medium |
| All notes | File-type filter (Everything, PDFs, Images, Links, Files...) lists loose files of that kind | search-filters/file-kind-drawer.tsx:41 | different | NoteList shows "Files" as one bucket and groups by VaultFile.Kind in the list; no per-kind filter | low |
| All notes | Linked by filter (notes this note links to) | search-filters/filter-bar.tsx:98 | missing | only Linked to (NotePicker) | low |
| All notes | Updated filter: presets + custom from/to dates | search-filters/updated-filter-drawer.tsx:57 | present | NoteList.swift UpdatedRange + UpdatedPicker | medium |
| All notes | Tags filter drawer (multi-select with counts) | search-filters/tag-filter-drawer.tsx | present | NoteList.swift TagPicker | medium |
| All notes | Typing #word switches the bar into tag suggestions; pick adds a tag filter | screens/all-notes.tsx:317 | present | NoteList.swift "Matching tags" chips | medium |
| All notes | Empty query = recall feed, pinned first; free text = ranked full-text search | screens/all-notes.tsx:64 | present | NoteList.swift data + Search/SearchQuery.swift | high |
| All notes | Search by meaning ("Related by meaning") | (embeddings, EmbeddingsSync) | present | NoteList.swift "Related by meaning", Search/SemanticIndex.swift | medium |
| All notes | Loading spinner, "No notes yet", "No matches", "Couldn't load your notes" + Try again states | screens/all-notes.tsx:203 | present | NoteList.swift emptyState / EmptyState | low |
| All notes | List rows: swipe left reveals round Move, Pin/Unpin, Delete buttons | swipeable-note-row.tsx:112 | present | UI/Components.swift NoteRowButton(swipe:) roundAction | high |
| All notes | Delete from swipe asks for confirmation, then moves to trash | note-delete-dialog.tsx:74 | present | Components.swift confirmDelete | high |
| All notes | Hold a row: peek preview with Open, Pin, Move to, Copy Link, Share, Delete | note-peek.tsx:43 | present | Components.swift contextMenu + NotePreview preview | medium |
| All notes | Card grid (masonry) layout with the same persisted preference | note-card-grid.tsx | present | NoteList.swift LayoutToggle + NoteCard, Vault/CardPreview.swift | medium |
| All notes | Move to... sheet (folder tree picker) | move-to-drawer.tsx:38 | present | UI/FolderPicker.swift | medium |
| All notes | PDFs and HTML pages listed among the notes, tap opens in viewer | screens/all-notes.tsx:141 | present | NoteList.fileList + QuickLook preview | low |
| Folders | Folder page: back, path title with note count, list/grid toggle, ••• actions | screens/folder.tsx:157-189 | present | NoteList.swift folder chrome, pinMenu | high |
| Folders | Subfolders listed above notes (rows or compact cards) | screens/folder.tsx:137 | present | NoteList.swift FolderCard / folder rows | high |
| Folders | Folder actions: New note here, New subfolder, Pin/Unpin to Notes, Rename, Move to..., Move to Trash | folder-actions-drawer.tsx:66 | present | NoteList.swift FolderActionsSheet, runFolderAction, Vault/FolderActions.swift | medium |
| Folders | "Include subfolders" switch in the folder actions | folder-actions-drawer.tsx:92 | present | NoteList.swift includeSubfolders binding in FolderActionsSheet | low |
| Folders | Empty folder state with "New note" button | screens/folder.tsx:213 | present | NoteList.swift emptyState | low |
| Folders | Protected structural folders cannot be renamed/moved/trashed | (use-folder-operations) | present | NoteList.isProtected | low |
| Folders | Folder move rewrites explicit [[Folder/Note]] links | lib/folders/use-folder-operations | present | Vault/FolderActions.swift rewriteFolderLinks | medium |
| Types | Type page: back, name as title, search, gear (Configure #type) | collection/mobile-type-page.tsx:290-302 | present | NoteList.swift type chrome, typeSearchButton, typeSettingsMenu | medium |
| Types | Gear menu: new note of the type, edit fields, open its note, open home folder, pin | collection/mobile-type-page.tsx:299 | present | NoteList.typeSettingsMenu (richer: New, Edit type, Open its note, Open folder, Pin) | medium |
| Types | View bar with saved views; Views sheet (list, new view, layout choice, rename, delete) | collection/mobile-view-bar.tsx:35, mobile-views-sheet.tsx:112 | present | UI/TypeViewSheets.swift TypeViewsSheet, TypeViewEditPage | medium |
| Types | View options: Filter, Sort, Group, Fields, Freeze columns, Match all/any | collection/mobile-view-options.tsx:114 | present | TypeViewSheets.swift TypeViewOptionsSheet | medium |
| Types | Layouts: table, board, calendar, gallery, timeline, list | collection/mobile-*.tsx | present | TypeTable.swift, TypeLayoutViews.swift (Board, Calendar, Timeline, Gallery) | medium |
| Types | Cell editor sheet for a table cell | collection/mobile-cell-editor-drawer.tsx | present | TypeTable.swift CellTarget editor | medium |
| Types | Type editor (fields, icon, home folder) | collection/mobile-type-page.tsx (configure) | present | UI/TypeEditor.swift TypeEditorSheet | medium |
| Bases | Base screen (database view of a .base file), view switching | components/bases/mobile-base-database-page.tsx:39 | present | UI/BaseScreen.swift, Vault/Base*.swift | medium |
| Bases | Embedded base inside a note, tap opens the base | components/notes/embedded-base.tsx:51 | present | UI/BaseEmbed.swift | low |
| Canvas | Canvas screen with pushed-file frame (back + name) | components/canvas/canvas-screen.tsx:47 | present | UI/CanvasScreen.swift | medium |
| Canvas | Canvases index (card per canvas), new canvas | components/canvas/canvas-index.tsx:186, new-canvas-dialog.tsx:49 | present | UI/CanvasesScreen.swift, Vault/CanvasLibrary.swift | low |
| Trash | Recently deleted screen with Kore Cloud promise text, restore | screens/trash.tsx:25 | present | UI/CloudVersionsScreens.swift RecentlyDeletedScreen | medium |
| Trash | Note ••• Versions: kept versions by day, preview, restore | versions-drawer.tsx:33 | present | CloudVersionsScreens.swift NoteVersionsSheet | medium |
| Note menu | ••• sheet: About this note | note-actions-menu.tsx:140 | present | NoteEditor.swift:~168 menu, UI/NoteAboutSheet.swift | medium |
| Note menu | Add tag (not on templates) | note-actions-menu.tsx:157 | present | NoteEditor menu "Type, tags and look" > Add tag | medium |
| Note menu | Add/Change icon and cover (not on daily/weekly) | note-actions-menu.tsx:173,185 | present | UI/NoteChromeActions.swift Appearance, UI/NoteAppearance.swift | low |
| Note menu | Versions (only with Kore Cloud) | note-actions-menu.tsx:200 | present | NoteEditor menu Versions (cloud.connected) | low |
| Note menu | Move to... (not on daily notes) | note-actions-menu.tsx:214 | present | NoteEditor menu Move (ControlGroup) | medium |
| Note menu | Focus mode | note-actions-menu.tsx:227 | present | NoteEditor menu Focus mode | low |
| Note menu | Pin / Unpin | note-actions-menu.tsx:239 | present | NoteEditor menu Pin | medium |
| Note menu | Lock / Unlock note (private flag), disabled while loading | note-actions-menu.tsx:94 | present | NoteChromeActions.swift Lock | medium |
| Note menu | Share: shares the note body as text (frontmatter stripped, title as subject) | share.ts:25 | different | Components.swift NoteActions ShareLink of the .md file URL (shares the file, frontmatter included) | low |
| Note menu | Delete with confirmation, then leave the note | note-actions-menu.tsx:276 | present | NoteEditor menu Delete + confirmDelete | high |
| Note menu | Backlinks options sheet: Expand all / Collapse all, sort rows | backlinks-menu-sheet.tsx:52 | present | BacklinkGroups.swift ("Backlinks options"), FilterSheets.swift | low |
| Note menu | Rename note, Copy link, Outline, Find in note | (no Tauri row in this menu) | present | native extras in NoteEditor menu | low |
| Tasks | Search field + Archive button (count of just-completed) + Filters button | screens/tasks.tsx:210-238 | present | TasksScreen.swift SearchPill, roundButton Archive, Task filters | high |
| Tasks | View tabs with counts: Inbox, Today, Upcoming, Projects, All | screens/tasks.tsx:249 | present | TasksScreen.swift TaskViewChip, Vault/TaskViews.swift (adds Done) | high |
| Tasks | Filters drawer: Pinned notes, Current, Overdue, Upcoming, Other notes, Show archived | task-filters-drawer.tsx:17-59 | present | TasksScreen.swift TaskFiltersSheet | medium |
| Tasks | Groups with icon, label, count and "+" to add a task to that day/note | task-group.tsx:63,87 | present | TasksScreen.swift section header + add button | high |
| Tasks | Tap checkbox to complete; row stays struck through until Archive | task-row.tsx:61 | present | TasksScreen.swift tick() / archive | high |
| Tasks | Tap row opens edit sheet | task-row.tsx:84 | present | TasksScreen.swift editing sheet | high |
| Tasks | Edit sheet: text, Today / Tomorrow / Next week / Pick date / Clear, ! Medium / !! High | task-edit-sheet.tsx:266-305 | present | TasksScreen.swift TaskEditSheet (adds repeat and time) | high |
| Tasks | Hold row: menu Edit, Priority (High/Medium/None with check), Open note / Open the day | task-hold-menu.tsx:67-108 | different | TasksScreen.swift contextMenu: Edit, Priority, Open note (no check mark; label always "Open note") | low |
| Tasks | New task from capture sheet inserts in today's daily and opens the edit sheet focused | screens/tasks.tsx:176 | different | CaptureSheet "Task" chip appends "- [ ] text" to the daily; with no text it only switches to Tasks, no new-task editor | medium |
| Tasks | Empty state "No tasks to show" + "Add a task" | screens/tasks.tsx:287 | present | TasksScreen.swift emptyState | low |
| Tasks | Error state "Couldn't load tasks." | screens/tasks.tsx:272 | different | no error state seen (store.tasks nil = loading) | low |
| Tasks | Task haptics on check | use-task-haptics.ts | present | koreFeedback / Haptics | low |
| Search | Global search sheet: "Search anything…", Cancel, recall feed when empty | global-search-sheet.tsx:86 | present | UI/GlobalSearch.swift GlobalSearchSheet | high |
| Search | Search results rows with highlighted text, folder hint | note-row-list.tsx | present | GlobalSearch.swift NoteRow(highlight:, folderHint:) | medium |
| Search | Settings search: field filters sections across all pages inline | screens/settings.tsx:227 | different | SettingsSheet.found lists matching sections that link to their page (no inline controls) | low |
| Search | Settings search "No settings found" state | screens/settings.tsx:452 | present | Settings.swift found | low |
| Search | Spotlight indexing of notes (CoreSpotlight) | (none) | present | native extra: Intents/NoteSearchIndex.swift | low |
| Settings | Settings list: vault card on top, three clusters of page rows with muted current values | settings-home.tsx:39-79 | present | Settings.swift cards (vault card + clusters, values via value(page)) | high |
| Settings | Vault card shows name, "N notes · storage", opens Vault page | settings-home.tsx:44, screens/settings.tsx:243 | present | Settings.swift vaultDetail | medium |
| Settings | Page intro sentence + AI direction hero on AI/Agents pages | screens/settings.tsx:234 | present | Settings.swift PageIntro, AIDirectionHero | low |
| Settings | Settings opened as pushed card on Daily stack with back | screens/settings.tsx:211 | present | SettingsSheet(pushed:) | medium |
| Settings: Sync | Status hero (state at a glance), confirm-deletions + move-to-phone-vault actions | settings-sync-overview.tsx:36 | present | SyncPage.swift hero, "Move notes to this iPhone", "Delete them anyway" | high |
| Settings: Sync | "Sync with" method tiles (Kore Cloud / GitHub / iCloud) | settings-sync-overview.tsx:43 | present | SyncPage.swift "Sync with" tiles | medium |
| Settings: Sync | Devices list + storage meter | settings-sync-overview.tsx:54-58 | present | SyncPage.swift Devices, SpaceMeter | medium |
| Settings: Sync | GitHub group: Repository, Status value rows | settings-github-sync-group.tsx:80-82 | present | SyncPage.swift githubRows | medium |
| Settings: Sync | Connect GitHub drawer (new private repo or existing owner/name, token, finish) | connect-github-drawer.tsx:45-148 | present | SyncPage.swift ConnectGitHubSheet wizard (also device-flow, access check, public-repo warning) | high |
| Settings: Sync | Sync now (on error/offline) | settings-github-sync-group.tsx:86 | present | SyncPage.swift githubRows | medium |
| Settings: Sync | Delete files anyway (paused mass deletion), confirmation | settings-github-sync-group.tsx:89 | present | SyncPage.swift:363-368 | high |
| Settings: Sync | Disconnect GitHub (keeps local clone, forgets credential) | settings-github-sync-group.tsx:97 | present | SyncPage.swift:377-382 confirmationDialog | medium |
| Settings: Sync | Kore Cloud on iPhone: join from the Mac's pairing link/QR (tap link opens sheet, confirm) | kore-cloud-pairing.tsx:42-80 | different | SyncPage.swift KoreCloudJoinSheet + in-app QR scanner; only `korenative://pair` opens the app, a Camera scan of the Mac's `kore://pair` QR does not (scheme not registered) | high |
| Settings: Sync | Kore Cloud disconnect this iPhone | (cloud provider) | present | SyncPage.swift:321-331 | medium |
| Settings: Sync | Kore Cloud footers: private notes never leave, attachments sync over limit | (sync overview) | present | SyncPage.swift:340 | low |
| Settings: Sync | iCloud Drive: refresh on open | use-icloud-refresh.ts | present | VaultPage.swift ICloudSection "Check now" | medium |
| Settings: Sync | Background sync while app closed | (none; Tauri has no BG task) | present | native extra: App/BackgroundSync.swift | low |
| Settings: AI | Who answers: provider rows with key hint and Default, tap opens manage sheet | screens/settings.tsx:315 | present | AIPage.swift models + ProviderActionsSheet | high |
| Settings: AI | Add AI provider: provider, default model, base URL (compatible), API key, "use as default", verify with unverified-save retry | add-ai-provider-drawer.tsx:51-251 | present | AIPage.swift AddProviderSheet (adds ChatGPT sign-in) | high |
| Settings: AI | Manage provider: pick default model, Use as default, Remove provider | ai-provider-actions-drawer.tsx:77-105 | present | AIPage.swift ProviderActionsSheet | medium |
| Settings: AI | Data-sharing consent before first use of a provider | ai-provider-consent.tsx:29-52 | present | AIPage.swift:432-437 | medium |
| Settings: AI | "How it works": Changes notes for you (Always on) + Instructions (Default/Custom) | screens/settings.tsx:335-342 | present | AIPage.swift howItWorks, SystemPromptSheet | medium |
| Settings: AI | Prompts: list, add, edit, delete, "{{selectedText}}", Replaces/Inserted-below result | ai-prompt-drawer.tsx:87-148 | present | AIPage.swift PromptSheet | medium |
| Settings: AI | Voice memos: Transcription auto-format switch | screens/settings.tsx:382 | present | AIPage.swift:136 | low |
| Settings: AI | Voice memos: Spoken language chips (native shell only) | screens/settings.tsx:389 | present | AIPage.swift ChipsRow | low |
| Settings: AI | Voice memos: per-provider transcription model chips (custom model kept) | screens/settings.tsx:395 | present | AIPage.swift ChipsRow + modelOptions | low |
| Settings: AI | "What should Kore call you?" | (not in Tauri settings) | present | native extra: AIPage.swift:59 | low |
| Settings: Agents | Kore link card (Kore Cloud connection) + agent list with status, tap opens connect sheet with steps | settings-agents-group.tsx:45-85 | present | AgentsPage.swift KoreLinkCard, ConnectAgentSheet (chat/agents screens are another audit) | medium |
| Settings: Agents | "What they know about you": About you + Memory rows | screens/settings.tsx:268-275 | present | AgentsPage.swift:111 NavigationLink | medium |
| Settings: Connected | Calendar: "Show today's meetings" switch, requests access, "Open Settings" if denied | mobile-calendar-settings.tsx:50-64 | present | Connectors.swift:19-37 | medium |
| Settings: Connected | Granola / Readwise rows with logo, opens drawer | connectors-group.tsx:22 | present | Connectors.swift ConnectedAppsPage rows | medium |
| Settings: Connected | Connect form: token field, token hint, "Import past items" switch | connector-drawer.tsx:101-116 | present | Connectors.swift ConnectForm | medium |
| Settings: Connected | Connected view: Sync switch, frequency, Sync now, status line | connector-drawer.tsx:152-176 | present | Connectors.swift ConnectedGroups | medium |
| Settings: Connected | Destination: Folder, File name, Tags with live preview | connector-drawer.tsx:183-214 | present | Connectors.swift CommitField + preview | low |
| Settings: Connected | Content options, Daily-note link switch + heading, Disconnect | connector-drawer.tsx:218-260 | present | Connectors.swift:290-335 | low |
| Settings: Appearance | Theme chips (10 themes) | settings-appearance-group.tsx:101 | present | Settings.swift AppearancePage themeChip (ThemeChoice 10 cases) | medium |
| Settings: Appearance | Accent swatches (16 presets, custom is desktop-only) | settings-appearance-group.tsx:107 | present | Settings.swift swatch (AccentChoice 16) | medium |
| Settings: Appearance | Text size (Small/Medium/Large), Font (Sans/Serif/System/Mono), Line spacing, Corners | settings-appearance-group.tsx:113-136 | different | native uses segmented pickers; text size shown as "Aa" glyphs (EditorPrefs.sizes) instead of Small/Medium/Large labels | low |
| Settings: Appearance | Haptic feedback switch | settings-appearance-group.tsx:137 | present | Settings.swift:560 | low |
| Settings: Appearance | Settings stored in the shared settings document (same keys as Mac) | components/settings (useSettings) | different | native stores appearance and editor prefs in UserDefaults (Appearance.swift:81, EditorPrefs); not shared with Mac | low |
| Settings: Writing | Editor switches: Smooth caret, Start with a bullet, Bullet after a heading | screens/settings.tsx:285-301 | present | Settings.swift WritingPage | low |
| Settings: Writing | Daily notes: Folder and File name rows open a sheet, source footer + "Today: ..." | settings-daily-notes-group.tsx:19-25 | present | Settings.swift DailyNotesGroup / DailyNotesSheet | medium |
| Settings: Writing | Daily sheet: validation warning, Save, "Use what Kore finds" | settings-daily-notes-group.tsx:63-95 | present | Settings.swift DailyNotesSheet | medium |
| Settings: Writing | Links: look for YouTube / X posts / other links | settings-links-group.tsx:14-20 | present | Settings.swift linkPicker (menu, 4 looks) | low |
| Settings: Writing | Autocorrect, Check spelling, "Open on folders" | (not in Tauri) | present | native extras: Settings.swift:415-437 | low |
| Settings: Vault | Vault row opens the Vaults switcher | screens/settings.tsx:254 | present | VaultPage.swift -> VaultsScreen | high |
| Settings: Vault | Search group: Semantic search switch, Status, Download now, Try again | settings-search-group.tsx:76-101 | different | VaultPage.swift Semantic search switch + Status + "Reload notes"; no download/Try again (on-device embeddings) | low |
| Settings: Vault | Cellular/Low Data ask-first dialog for the ~330 MB model download | settings-search-group.tsx:94 | missing | not applicable to native index; no download path | low |
| Settings: About | Notes count, Version (marketing), What's new, Privacy Policy | screens/settings.tsx:428-449 | present | Settings.swift AboutPage (+ Timings row, prototype note) | low |
| Settings: About | What's new drawer with changelog since last version | whats-new-drawer.tsx:11 | present | UI/WhatsNew.swift WhatsNewView | low |
| Vaults | Vaults screen: iCloud Drive vaults list with selected check, "New vault", footer | screens/graphs.tsx:91-128 | present | VaultsScreen.swift | high |
| Vaults | "This device" vault row | screens/graphs.tsx:130-139 | present | VaultsScreen.swift "This device" section | high |
| Vaults | Switch vault: pending spinner on row, error alert, rebuild every screen on the new vault | screens/graphs.tsx:49-73 | present | VaultSession.swift generation rebuild (KoreNativeApp .id(session.generation)) | high |
| Vaults | New iCloud vault drawer: name field, taken-name validation, Create | new-graph-drawer.tsx:74-106 | present | VaultsScreen.swift NewVaultSheet (also device vaults) | medium |
| Vaults | Open a folder from Files as a vault | (not in Tauri) | present | native extra: VaultsScreen.swift "Open a folder" | medium |
| Vaults | Delete vault (typed-name confirm) | (not in Tauri mobile) | present | native extra: VaultPage.swift DeleteVaultSheet | low |
| Vaults | Obsidian compatibility report | (desktop-only section) | present | native extra: VaultPage.swift compat | low |
| Onboarding | First run: "Start with iCloud sync", iCloud section lists existing vaults or "Start fresh" with name | onboarding-screen.tsx:69-90 | present | Onboarding.swift OnboardingScreen | high |
| Onboarding | iCloud unavailable card ("Sign in to iCloud, then reopen Kore") | onboarding-screen.tsx:127-135 | present | Onboarding.swift:168 + UnavailableScreen | medium |
| Onboarding | "Or, use this device only" | onboarding-screen.tsx:104 | present | Onboarding.swift:59 | high |
| Onboarding | "Open a vault from GitHub" drawer: owner/name, token, public-repo warning, one-time clone | open-from-github-drawer.tsx:29-56 | present | UI/OpenFromGitHub.swift | high |
| Onboarding | Pending iCloud container state ("Checking iCloud Drive...") | onboarding-screen.tsx:45 | present | Onboarding.swift:128 | low |
| Onboarding | Inline error alert on a failed choice | onboarding-screen.tsx:119 | present | Onboarding.swift VaultNotice/alerts | low |
| Capture | New (+) opens capture drawer on a text field with keyboard up | capture-drawer.tsx:132-160 | present | Shell.swift CaptureSheet | high |
| Capture | Destination chips Daily / Task / Note; with text picks target, empty opens that screen | capture-drawer.tsx:169-181 | present | Shell.swift chip() | high |
| Capture | Mic button records a voice memo; send arrow adds | capture-drawer.tsx:188-201 | present | Shell.swift mic + AudioMemoPanel | high |
| Capture | Return sends; note chip creates a note titled by the line | capture-drawer.tsx:109 | present | Shell.swift onChange newline, createNote(named:) | medium |
| Capture | Voice memo recording drawer, live level waveform, survives tab switches | recording-drawer.tsx, audio-memo-provider.tsx | present | UI/AudioMemoPanel.swift, Chat/AudioMemos.swift, AudioMemoPill | high |
| Capture | Recording Live Activity with stop button | (RecordingWidget/RecordingActivityWidget.swift) | present | KoreWidgets/RecordingActivityWidget.swift, Intents/RecordingIntents.swift | medium |
| Capture | Shared links/text/files spooled by the share extension, drained on launch and resume (CaptureProvider) | providers/capture-provider | different | KoreShare writes straight into the vault via App Group (ShareViewController.write); no enrichment pass | medium |
| Widgets | Today widget small/medium/large: date, open tasks, latest lines, mic button; "Nothing yet today. Tap to write." | DailyNoteWidget.swift:60-140 | different | KoreWidgets.swift TodayWidget: small, medium, lock-screen sizes; no large family, no "latest lines" preview; tasks tick in place | medium |
| Widgets | Record audio widget (circular lock screen + small) | RecordAudioWidget.swift:35 | present | KoreWidgets/RecordAudioWidget.swift (adds rectangular) | medium |
| Widgets | Recording Live Activity | RecordingActivityWidget.swift | present | KoreWidgets/RecordingActivityWidget.swift | medium |
| Widgets | Control Center controls | (none in Tauri) | present | native extra: AddToTodayControl, NewNoteControl | low |
| Widgets | Home Screen quick actions (New note, Record) | (none in Tauri) | present | native extra: App/QuickActions.swift | low |
| Share ext | Share sheet accepts URLs, pages, text, files/photos | ShareExtension/Info.plist | present | KoreShare/Info.plist activation rules (links, text, files, images) | high |
| Share ext | "Where": Today / A note... (search) / New note (title field), remembered | ShareExtension/ShareView.swift:67 | present | KoreShare/ShareDestination.swift ShareWhere | high |
| Share ext | "How" link look chips (Link, Compact, Card, Large, Embed, Text) per kind, remembered | ShareExtension/ShareChoices.swift:35-90 | missing | KoreShare has no look chooser (writes a plain link line) | medium |
| Share ext | "Add a thought" field | ShareExtension/ShareView.swift:64 | present | KoreShare/ShareViewController.swift:312 | medium |
| Share ext | Safari page metadata (title, selection, description) captured in-page | ShareExtension/ExtensionClass.js | different | native reads item title/URL only (ShareViewController.swift:107-127); no selection or og:description | low |
| Shortcuts | Add quick note intent | Sources/kore-open/QuickNoteIntent.swift:19 | present | Intents/CaptureIntents.swift AddToTodayIntent, NewNoteIntent | medium |
| Shortcuts | Start / Stop recording intents (Siri, Shortcuts) | RecordingIntents.swift:16,30 | present | Intents/RecordingIntents.swift | medium |
| Shortcuts | Open note, search, find notes, complete task, create/append (entities, Spotlight, Siri phrases) | (none in Tauri) | present | native extras: Intents/NoteIntents.swift, NoteEntities.swift, App/KoreShortcuts.swift | medium |
| Deep links | `kore://today`, `kore://tasks`, `kore://daily/<date>`, `kore://search?q=` navigate | lib/deep-links/parse.ts:29-40 | present (0.3.17) | scheme registered is `korenative://`; handles open?path, today, tasks, all, canvases, deleted, chat, pair, capture, new, record, perf, report; no daily/<date> or search | medium |
| Deep links | `kore://note/<id|date| present (0.3.17) |alias>` opens a note by resolved target | lib/deep-links/parse.ts:43, handle.ts | different | `korenative://open?path=` takes a vault path only; no id/title/alias resolution | medium |
| Deep links | `kore://append`, `kore://checkbox`, `kore://task` write links (capture spool) | lib/deep-links/parse.ts:45-49 | present (0.3.17) | no write verbs in KoreNativeApp.open(url) | medium |
| Deep links | `kore://pair?url=&code=` Kore Cloud pairing from the Camera | mobile/kore-cloud-pairing.tsx:48-55 | different | `korenative://pair` works (CloudClient accepts both prefixes when pasted/scanned in-app); Camera-opened `kore://` links do not reach this app | high |
| Deep links | `kore://record-audio` from the widget starts recording | DailyNoteWidget.swift:106 | present | `korenative://record` (widget, Siri, quick action) | low |
| Deep links | In-note date link / #tag / folder breadcrumb / type pill navigate within the app | lib/note-deep-link.ts | present | KoreNativeApp .koreOpenDay, .koreOpenTag, .koreOpenFolder, .koreOpenType | medium |

#### Totals

207 rows: present 173, different 23, missing 11.

#### Top 25 missing or different rows by user impact

1. Wake to today on foreground after midnight is missing (Shell). The Daily tab stays on yesterday.
2. App left open across midnight does not roll "today" over (Daily).
3. Kore Cloud pairing from the Camera: `kore://pair` is not a registered scheme, only `korenative://pair` works (Settings: Sync, Deep links).
4. Double-tap Daily tab to jump to today and focus the editor is missing (Shell).
5. `kore://note/<target>` and `korenative://open?path=` differ: no id, title or alias resolution (Deep links).
6. `kore://daily/<date>` and `kore://search?q=` are missing (Deep links).
7. `kore://append`, `checkbox` and `task` write verbs are missing (Deep links).
8. Hold Notes tab lists recently modified notes, not recently opened, and has no empty row (Shell).
9. Capture "Task" with no text does not open a new-task editor (Tasks, Capture).
10. Share extension has no link look chooser (Link, Compact, Card, Large, Embed, Text) (Share ext).
11. Share extension writes straight into the vault with no enrichment pass (Capture).
12. Today widget has no large size and no latest-lines preview (Widgets).
13. File type filter (PDFs, Images, Links, Files) is only a single "Files" bucket (All notes).
14. Linked by filter is missing (All notes).
15. Filter bar differs: Tag, Property, Linked to, Updated, Show; no File type or Linked by (All notes).
16. Pull-to-search is not on the note screen (Shell).
17. Status layer has no shared operation-failure pill (Shell).
18. Double-tap Notes tab to open All notes with search focused is missing (Shell).
19. Double-tap Tasks tab to focus search is missing (Shell).
20. Share note shares the .md file with frontmatter, Tauri shares the body text (Note menu).
21. Appearance and editor settings live in UserDefaults, not the shared settings document (Settings: Appearance).
22. Safari selection and og:description are not captured by the share extension (Share ext).
23. Bases index list screen is missing (Notes home).
24. Settings search shows a section list, not inline controls (Search).
25. Task hold menu has no check mark on the current priority and no "Open the day" label (Tasks).

## Appendix: re-audit 2026-12-14, part B

### Parity audit B: editor, note chrome, chat / AI / agents / memory / connectors

Spec: Tauri iPhone app on `origin/master`. Native: SwiftUI app in the working tree (branch kn-scroll, HEAD 650f07459). Read only; nothing built or run.

Path shorthand: `D/` = `apps/desktop/src/`, `C/` = `packages/core/src/`, `N/` = `apps/ios-native/KoreNative/`.

Method notes:
- "present" means I found the native code that does it. "different" means it exists with another behaviour, or I could not confirm the exact Tauri behaviour. "missing" means no native code found by search.
- Meowdown (`@meowdown/*`) is not installed in the checkout, so what the Tauri editor does through Meowdown alone (base markdown constructs, base slash items, base keybindings) is taken from Kore's own wiring (`D/editor/keymap.ts`, `note-editor.tsx`, slash-item hooks) and the native comments that cite it. Those rows say "Meowdown" in the Tauri column.
- `bench/parity.md` is stale on many rows (aliases in `[[`, Ask AI, block action bar, tables, callouts, memory, agents, templates, folds are all done natively now). Everything below was re-read in the Swift.
- Desktop-only things (sidebar, tabs, palette, CLI engines, routines, agent presence capsule, Mac-only memory undo) are not listed as gaps.

| Area | Feature (Tauri behaviour, concrete) | Tauri file:line | Native status | Native file or note | User impact |
|---|---|---|---|---|---|
| Editor: constructs | Headings 1 to 6 drawn as sized text, `#` hidden away from the caret and shown muted on the caret line | Meowdown, `D/editor/mark-mode.ts` | present | `N/UI/MarkdownStyler.swift:612` | high |
| Editor: constructs | Bold, italic, strikethrough, inline code | Meowdown | present | `N/UI/MarkdownStyler.swift:934-938` | high |
| Editor: constructs | Highlight `==text==` | Meowdown | present | `N/UI/MarkdownStyler.swift:939`, format bar Highlight | low |
| Editor: constructs | Bullet, numbered and task lists with nesting; Enter continues the list, numbers keep counting, empty item exits | Meowdown | present | `N/UI/NoteEditor.swift:1711,1801` (continue and renumber), `N/UI/MarkdownStyler.swift:613-615` | high |
| Editor: constructs | Task checkbox is a real tappable box, tap toggles with a haptic | `D/mobile/use-task-haptics.ts:12` | present | `N/UI/NoteEditor.swift:2704-2712` (tick spring, success haptic) | high |
| Editor: constructs | Blockquote drawn with accent-soft rule | Meowdown | present | `N/UI/MarkdownStyler.swift:617,725-739` | medium |
| Editor: constructs | Horizontal rule `---` drawn as a rule | Meowdown | present | `N/UI/MarkdownStyler.swift:745` | low |
| Editor: constructs | Callouts `> [!note]` as a tinted card with the kind's icon and title, all kinds | `D/editor/callout-plugin.ts:1`, `D/editor/use-callout-slash-items.ts:29` | present | `N/UI/MarkdownStyler.swift:466-510`, `N/UI/EditorSyntax.swift:112` | medium |
| Editor: constructs | Callout fold marker `[!note]-` / `+` collapses or opens the callout body (state kept per callout) | `D/editor/callout-plugin.ts:1` (collapsed state) | missing | `EditorSyntax.calloutHead` reads the `+`/`-` marker but no fold toggle was found in the styler | low |
| Editor: constructs | Fenced code blocks as a mono card, content protected from list and paste rules | Meowdown | present | `N/UI/MarkdownStyler.swift:332-390`, paste guard `N/UI/NoteEditor.swift:1672` | medium |
| Editor: constructs | Per-language syntax colouring in code blocks | Meowdown (not verifiable locally) | different | Native draws one mono tone, no language highlighting found | low |
| Editor: constructs | GFM tables drawn as a grid card (header row, aligned columns, separator row folded) | Meowdown table | present | `N/UI/MarkdownStyler.swift:511-600` | medium |
| Editor: constructs | Table editing: add or remove rows and columns, move between cells | Meowdown table (controls not verifiable locally) | different | Native: Tab and Shift-Tab move cell to cell (`N/UI/NoteChrome.swift:878`), slash inserts a 2x2 table (`N/UI/NoteEditor.swift:1235`); no row or column commands found | medium |
| Editor: constructs | Wiki links `[[Note\|alias]]` styled as links, tap opens the note | `D/editor/use-wiki-link-navigation.ts:17` | present | `N/UI/MarkdownStyler.swift:940`, `N/UI/NoteEditor.swift:2640-2700` | high |
| Editor: constructs | Tapping an unresolved wiki link creates the note and opens it | `D/mobile/screens/note.tsx:19`, `D/editor/resolve-wikilink.ts:13` | present | `N/UI/NoteEditor.swift:1351,2194` (`createLinkedNote`) | medium |
| Editor: constructs | Links to a heading `[[Note#Heading]]` or block `[[Note#^id]]` open the note and scroll to that spot | `D/editor/resolve-wikilink.ts:13`, `D/editor/block-id-plugin.ts` | different | Native scrolls only for same-note `[[#Heading]]` (`N/UI/NoteEditor.swift:2514`); cross-note heading and `^id` scrolling not found | medium |
| Editor: constructs | Markdown links `[text](url)` tap opens the browser; bare URLs are links | `D/editor/open-external-link.ts` | present | `N/UI/NoteEditor.swift:2679,2696`, `N/UI/EditorSyntax.swift:43` | medium |
| Editor: constructs | `#tag` drawn as a tag, tap opens All notes filtered by it | `D/editor/use-tag-navigation.ts:5` | present | `N/UI/NoteEditor.swift:2700-2704` (`IntentInbox.shared.tag`) | medium |
| Editor: constructs | Tag actions menu on tapping a `#tag` in a daily note (Tana gesture) | `D/editor/tag-actions-menu.tsx:14` | missing | Tap goes straight to All notes | low |
| Editor: constructs | A leading or trailing paragraph that is only `#tags` collapses, because the Type field already shows it as chips | `D/editor/tag-membership-paragraph.ts:2` | missing | Native card previews skip it (`N/Vault/CardPreview.swift:33`) but the editor shows the tag line | low |
| Editor: constructs | Dates as chips: `[[2026-11-16]]` and bare `2026-11-16` read as "Mon, Nov 16", markdown unchanged, caret reveals text | `D/editor/date-chips.tsx:15`, `D/editor/date-chip-plugin.ts:14` | present | `N/UI/MarkdownStyler.swift:999,1111,1126` | medium |
| Editor: constructs | Task metadata chips: `@16:30` time, `@repeat(weekly)`, priority `!` / `!!` | `C/` task content (`D/lib/tasks/task-content.ts`) | present | `N/UI/MarkdownStyler.swift:1127-1129` | medium |
| Editor: constructs | Images `![[x.png]]` and `![](path)` drawn inline at text width, web images fetched | `D/editor/vault-media-plugin.ts` | present | `N/UI/EditorImages.swift`, `N/UI/MarkdownStyler.swift:1197` | high |
| Editor: constructs | Image lightbox: tap opens full screen, pinch zoom, drag down to dismiss | `D/editor/image-lightbox.tsx:4`, `D/editor/use-image-dismiss-drag.ts:37` | present | `N/UI/EditorImages.swift:196,244,287`, `N/UI/NoteEditor.swift:1580` | medium |
| Editor: constructs | Video and audio files embedded in a note play inline | `D/editor/vault-media.tsx:14` | different | Native draws a file card that opens in Quick Look (`N/UI/EmbedBlocks.swift:206`, `N/UI/NoteEditorEmbeds.swift:328`); `InlinePlayer.swift` is YouTube only | medium |
| Editor: constructs | PDF embed shows the first page as a card | `D/editor/vault-media.tsx:14` | different | File card plus Quick Look, no page thumbnail | low |
| Editor: constructs | Other file embeds `![[file.ext]]` draw a card that opens the file | `D/editor/vault-media.tsx:14` | present | `N/UI/EmbedSyntax.swift:37`, `N/UI/EmbedBlocks.swift:206` | low |
| Editor: constructs | Embedded notes `![[Note]]`, `![[Note#Heading]]`, `![[Note#^id]]` shown as a faded excerpt card, tap opens | `D/components/note-pane.tsx:843` (`EmbeddedNote`) | present | `N/UI/EmbedBlocks.swift`, `N/UI/EmbedSyntax.swift:31`, `N/UI/NoteEditorEmbeds.swift` | medium |
| Editor: constructs | Embedded bases `![[X.base#View]]` | `D/components/note-pane.tsx:856` | present | `N/UI/BaseEmbed.swift` | medium |
| Editor: constructs | Embedded collections (type fence) as live table, board, calendar or gallery | `D/mobile/collection/mobile-collection-embed.tsx` | present | `N/UI/CollectionEmbed.swift`, `N/Vault/CollectionFence.swift` | medium |
| Editor: constructs | Sub-page blocks (a bullet ending in a hidden `^page-` id) open in place | `D/editor/page-blocks.tsx:10` | present | `N/UI/NoteEditorEmbeds.swift` (`togglePage`), `N/UI/EmbedBlocks.swift` | low |
| Editor: constructs | Mermaid diagrams drawn from a fence, offline | `D/editor/mermaid-diagram.tsx:5` | present | `N/UI/WebEmbeds.swift` (Pele bundle) | low |
| Editor: constructs | Embedded HTML / iframe card loads only on Show | `D/editor/iframe-cards.tsx:8` | present | `N/UI/WebEmbeds.swift`, `N/UI/EmbedBlocks.swift` | low |
| Editor: constructs | Bare URL on its own line becomes a link card with OpenGraph title, site and thumbnail | `D/editor/link-card-plugin.ts` | present | `N/UI/LinkCards.swift`, `N/Vault/LinkPreviews.swift` | high |
| Editor: constructs | Mention pill `[Title](url)` with the site's logo or favicon | `D/editor/link-mentions.tsx:42` | present | `N/UI/LinkLooks.swift` | medium |
| Editor: constructs | "Show link as": Mention, Card, Preview, Plain from the card button or a hold | `D/editor/link-layout-menu.tsx:33` | present | `N/UI/LinkLookMenu.swift`, `N/UI/NoteEditor.swift:415` | medium |
| Editor: constructs | X post card and YouTube preview as the real post or video | `D/editor/use-post-embed-resolvers.ts` | present | `N/UI/LinkCards.swift`, `N/UI/HeadingFolds.swift` (byline), `N/UI/EditorSyntax.swift:198` | medium |
| Editor: constructs | YouTube plays inline, floats when scrolled away, saved moments listed and a save-moment chip | `D/editor/youtube-previews.tsx:15` | present | `N/UI/InlinePlayer.swift`, `N/UI/LinkCards.swift:181` | low |
| Editor: constructs | Link previews and favicons are not fetched for `private: true` notes | `D/components/note-pane.tsx:781` (`enabled={noteRow?.isPrivate === false}`) | present (0.3.17) | No private check found in `N/Vault/LinkPreviews.swift`, `N/UI/LinkCards.swift` or `N/UI/LinkLooks.swift`; a private note still fetches the linked host | medium |
| Editor: constructs | Heading folds: chevron at the heading's end, section folds, remembered per note | `D/editor/heading-folds.tsx:17` | present | `N/UI/HeadingFolds.swift` | medium |
| Editor: constructs | Block zoom: show only one block, list item with children or heading section; Back out | `D/editor/block-zoom.tsx:12` | different | Native zooms from the action bar Zoom button only (`N/UI/NoteEditorEmbeds.swift:177-243`); Tauri also zooms by tapping a bullet and shows a breadcrumb | low |
| Editor: constructs | Agent ink: lines an agent wrote shown with who and when under them | `D/editor/line-author-shading.tsx:44` | present | `N/UI/AgentInkMarks.swift`, `N/UI/AgentInkViews.swift` | medium |
| Editor: constructs | Line author shading from backup history: every block tinted by who last changed it | `D/editor/line-authors-plugin.ts:8` | missing | Native marks only the runs recorded in agent ink, not git-history authorship | low |
| Editor: constructs | Agent live write-in: new agent lines resolve from a blur, avatar rides the last line | `D/editor/agent-live-plugin.ts:7` | missing | Native shows the static ink mark only after the fact | low |
| Editor: constructs | Agent "show": passages an agent names via `open_note` are lit and scrolled to | `D/editor/agent-show-plugin.ts:7` | missing | No handler found | low |
| Editor: constructs | Notes with no `#` line draw the file name or `title:` as inline title; with a `#` line that differs, name above it | `D/editor/note-inline-title.tsx:21` | present | `N/UI/NoteChrome.swift` (`note-inline-title`), `N/Vault/NoteNaming.swift` | medium |
| Editor: constructs | Icon drawn inline at the start of the title line | `D/editor/note-title-icon.tsx` | different | Native draws icon and cover in the header above the title (`N/UI/NoteAppearance.swift`, `N/UI/NoteChrome.swift`) | low |
| Editor: constructs | Typed note's properties sit between the H1 and the body | `D/editor/editor-note-properties.tsx:20` | present | `N/UI/NoteTypeHeader.swift`, `N/UI/NoteChrome.swift` (`part: .fields`) | high |
| Editor: input | Slash menu opens at line start or after a space, narrows as you type, tap picks | Meowdown slash menu, `D/editor/note-editor.tsx:371` | present | `N/UI/SlashMenu.swift:8-129`, `N/UI/NoteEditor.swift:1093-1139` | high |
| Editor: input | Slash: Heading 1, 2, 3 | Meowdown | present | `N/UI/SlashMenu.swift:35-37` | high |
| Editor: input | Slash: To-do, Bullet, Numbered, Quote, Code block | Meowdown | present | `N/UI/SlashMenu.swift:38-42` | high |
| Editor: input | Slash: Divider and Table | Meowdown | present | `N/UI/SlashMenu.swift:49-50`, `N/UI/NoteEditor.swift:1235` | medium |
| Editor: input | Slash: Image (photo picker) | Meowdown, `D/editor/use-asset-persistence.ts:36` | present | `N/UI/SlashMenu.swift:45`, `N/UI/NoteEditor.swift:1596` | medium |
| Editor: input | Slash: today's date and current time (`/now` honours the clock setting) | `D/editor/note-editor.tsx:268` | present | `N/UI/SlashMenu.swift:43,48` | low |
| Editor: input | Slash: Callout per kind, appears when you type | `D/editor/use-callout-slash-items.ts:29` | present | `N/UI/SlashMenu.swift:11,19` | low |
| Editor: input | Slash: Type collection `Type: #tag` | `D/editor/use-collection-slash-items.ts:42` | present | `N/UI/SlashMenu.swift:14`, `N/UI/NoteEditor.swift:1247` | medium |
| Editor: input | Slash: insert a template note | `D/editor/use-template-slash-items.ts:38` | present | `N/UI/SlashMenu.swift:13`, `N/UI/NoteEditor.swift:1245`, `N/Vault/NoteTemplates.swift` | medium |
| Editor: input | Slash: Embed a link, Embed HTML | `D/editor/use-embed-slash-items.ts:29,40` | present | `N/UI/SlashMenu.swift:51-52` | low |
| Editor: input | Slash: Page (sub-page) | `D/editor/use-page-slash-items.ts:18` | present | `N/UI/SlashMenu.swift:44` | low |
| Editor: input | Keyboard toolbar: Slash command button | `D/mobile/formatting-toolbar.tsx:48` | present | `N/UI/FormatBar.swift:10-17` | high |
| Editor: input | Keyboard toolbar: Cycle list style (bullet, numbered, off) | `D/mobile/formatting-toolbar.tsx:53` | present | `N/UI/FormatBar.swift:16`, `N/UI/NoteEditor.swift` (`.list`) | medium |
| Editor: input | Keyboard toolbar: Cycle checklist and task | `D/mobile/formatting-toolbar.tsx:58` | present | `N/UI/FormatBar.swift:17` | medium |
| Editor: input | Keyboard toolbar: Link note, or Link selection when text is selected | `D/mobile/formatting-toolbar.tsx:65` | present | `N/UI/FormatBar.swift:18`; selection tools replace the line tools (`webLink`) | medium |
| Editor: input | Keyboard toolbar: Add tag | `D/mobile/formatting-toolbar.tsx:72` | present | `N/UI/FormatBar.swift:19` | medium |
| Editor: input | Keyboard toolbar: Outdent and Indent, disabled when they cannot act | `D/mobile/formatting-toolbar.tsx:84` | present | `N/UI/FormatBar.swift:20-23,50-72` | medium |
| Editor: input | Keyboard toolbar: Move up and Move down | `D/mobile/formatting-toolbar.tsx:96` | present | `N/UI/FormatBar.swift:22-23`, hold to repeat | medium |
| Editor: input | Keyboard toolbar: Insert image | `D/mobile/formatting-toolbar.tsx:111` | present | `N/UI/FormatBar.swift:24` | medium |
| Editor: input | Keyboard toolbar: Hide keyboard pinned outside the scroll | `D/mobile/formatting-toolbar.tsx:124` | present | `N/UI/FormatBar.swift:25` | medium |
| Editor: input | Toolbar hidden when no editor is focused and for hardware keyboards | `D/mobile/formatting-toolbar.tsx:38` | present | `N/UI/FormatBar.swift` (glass capsule tied to the editor's keyboard) | low |
| Editor: input | `[[` suggestions: ranked notes with type icon, `Type · Folder` second line | `D/editor/use-editor-autocomplete.tsx:18`, `D/editor/note-picker-row.tsx` | present | `N/UI/NoteEditor.swift:986-1015`, `N/UI/NotePickerRows.swift`, aliases in `N/Vault/VaultStore.swift:441-451` | high |
| Editor: input | `[[` "Create "title"" row when nothing matches | `D/editor/use-editor-autocomplete.tsx:132` | present | `N/UI/NoteEditor.swift:996-1000` | medium |
| Editor: input | `[[` accepts date phrases ("tomorrow", "next friday") as daily-note links | `D/editor/wiki-autocomplete-entries.ts:58` | missing | No date-phrase parsing found in native suggestions | medium |
| Editor: input | `[[` offers Apple Contacts, creating a person note from the address book | `D/editor/use-editor-autocomplete.tsx:9`, `D/editor/wiki-autocomplete-entries.ts:11` | missing | No Contacts framework use in native | low |
| Editor: input | `[[` picks the shortest unique link when two notes share a name | `D/editor/use-editor-autocomplete.tsx:63` | present | `N/UI/NoteEditor.swift:1067-1080` | low |
| Editor: input | `#tag` suggestions, most used first | `D/editor/use-editor-autocomplete.tsx:17` | present | `N/UI/NoteEditor.swift:972-985,1003-1007` | medium |
| Editor: input | `@` note mention autocomplete | `D/hooks/use-note-mention-autocomplete.ts` | present | `N/UI/NoteEditor.swift:1026-1052` | low |
| Editor: input | Paste a URL alone on an empty line takes its site's look (Preview for X and YouTube, card otherwise) | `D/editor/link-paste-looks.tsx:70` | present | `N/UI/NoteEditor.swift:1641-1651` | medium |
| Editor: input | Paste a URL over selected text makes a markdown link | Meowdown | present | `N/UI/NoteEditor.swift:1653-1661` | medium |
| Editor: input | Paste an image saves it to attachments and embeds it | `D/editor/use-asset-persistence.ts:18` | present | `N/UI/NoteEditor.swift:1630-1640` | high |
| Editor: input | Paste a file (PDF, audio, any attachment) saves it and links it | `D/editor/use-asset-persistence.ts:36` | missing | Paste handles images and rich text only; files arrive only by drop | medium |
| Editor: input | Drop images and files into the note | `D/editor/vault-media-plugin.ts` | present | `N/UI/NoteEditorEmbeds.swift:8-41,275-283` | low |
| Editor: input | Rich text pasted from Safari, Mail, Notes becomes Markdown; copy out carries Markdown, HTML and clean text | Meowdown paste | present | `N/UI/RichText.swift`, `N/UI/NoteEditor.swift:1690-1716` | medium |
| Editor: input | Multi-line paste into a list item becomes list items | Meowdown | present | `N/UI/NoteEditor.swift:1707-1750` (`listPaste`) | low |
| Editor: input | Save failure shown: "Saving failed" and "Couldn't save the pasted image" inline alerts | `D/components/note-pane.tsx:668-680` | present (0.3.17) | No error surface for a failed save or attachment write found in `N/UI/NoteEditor.swift` | medium |
| Editor: input | Large attachment warning (over the size limit) | `D/editor/use-asset-persistence.ts:18` | missing | No size warning found | low |
| Editor: input | Undo and redo cover editor-made edits (list continue, toolbar, slash, block actions) as single steps | `D/editor/editor-history.ts` | present | `N/UI/EditorUndo.swift:3-30` | high |
| Editor: input | Hardware keys: Cmd-B, I, Shift-X strike, E code, Shift-H highlight, K link, Cmd-1..6 headings, Shift-7/8/9 lists, indent, Alt-arrows move | Meowdown `EDITOR_KEY_BINDINGS`, `D/editor/keymap.ts:1` | present | `N/UI/NoteChrome.swift:886-915` | low |
| Editor: input | Cmd-Shift-J opens the AI menu on the selection | `D/editor/keymap.ts:67` | missing | Not in `N/UI/NoteChrome.swift` shortcut list; Ask AI only from the edit menu and block bar | low |
| Editor: input | Cmd-Shift-period / comma zoom in and out of a block | `D/editor/keymap.ts:77` | missing | No shortcut | low |
| Editor: input | Cmd-Shift-M moves the branch to another note | `D/editor/keymap.ts:79` | missing | Move is in the block bar only | low |
| Editor: input | Cmd-Option-Return folds the heading; Cmd-Option-P turns a block into a page | `D/editor/heading-folds.tsx:17`, `D/editor/keymap.ts:81` | missing | No shortcut | low |
| Editor: input | Shift-Return is a soft line break inside the block | Meowdown | present | `N/UI/NoteChrome.swift:908,936` | low |
| Editor: input | Selection formatting: bold, italic, strike, code, link from the selection | `D/editor/selection-bubble.tsx` (Mac bubble; iPhone uses the system menu) | present | `N/UI/NoteEditor.swift:2726-2744`, `N/UI/InlineFormat.swift`, format bar selection tools | medium |
| Editor: input | Link picker on a selection: turn text into `[[Note\|text]]` or `[text](url)`, edit an existing link | `D/editor/link-picker.tsx:71` | present | `N/UI/NoteEditor.swift:2109` (`linkSelection`), `N/UI/NotePickerRows.swift` (url from query) | medium |
| Editor: input | Link the word at the caret to a note | `D/editor/link-selection.ts:130` | present | Hold-to-link lens `N/UI/HoldLink.swift` (different gesture, same result) | low |
| Editor: input | Long-press or hover on a wiki link peeks the note | `D/editor/use-wiki-link-hover-preview.tsx:9`, `D/mobile/note-peek.tsx:47` | present | `N/UI/NoteEditorEmbeds.swift` (long-press preview), `N/UI/HoldLink.swift` | low |
| Editor: input | Smooth caret, start list with bullet, bullet after heading editor options | `D/mobile/screens/settings.tsx` editor options | present | `N/UI/SmoothCaret.swift`, `N/UI/Settings.swift`, `N/UI/NoteEditor.swift` | low |
| Editor: input | Reopening a note restores the caret where it was; a fresh note opens with the caret at the title end | `D/editor/arrival-caret.ts:14` | different | Native keeps scroll history (`N/UI/BackHistory.swift`) but a restored caret was not found | low |
| Editor: input | Open a note from search with the matched text highlighted and scrolled into view | `D/editor/note-editor.tsx:386` (`searchText`) | missing | Native has in-note Find (`N/UI/NoteChrome.swift:224-244`) but opening a result does not highlight the hit | medium |
| Editor: blocks | Block action bar replaces the tab bar when blocks are selected: Turn into, Date, Move, Zoom/Open, Ask AI, Delete | `D/mobile/block-action-bar.tsx:113-136` | present | `N/UI/BlockSelection.swift:740-745` | medium |
| Editor: blocks | Turn into: Heading, Text, Quote, To-do, Bulleted list | `D/mobile/block-action-bar.tsx:38-41,204-222` | present | `N/UI/BlockSelection.swift:831-841` | medium |
| Editor: blocks | Turn into: Page | `D/mobile/block-action-bar.tsx:194` | missing | Turn into sheet has no Page tile (Page is only the slash item) | low |
| Editor: blocks | Turn into sheet: Move up, Move down, Outdent, Indent, Duplicate, Copy | `D/mobile/block-action-bar.tsx:225-261` | present | `N/UI/BlockSelection.swift:845-852` | medium |
| Editor: blocks | Date sheet: Today, Tomorrow, In a week, Pick a date; the block becomes a dated to-do | `D/mobile/block-action-bar.tsx:276-331` | present | `N/UI/BlockSelection.swift:926-960` | medium |
| Editor: blocks | Move block or branch to the end of another note (block ids follow) | `D/editor/move-branch-picker.tsx:20` | present | `N/UI/BlockSelection.swift:1030`, `N/UI/NoteEditor.swift:2924-2947` | medium |
| Editor: blocks | Ask AI on the selected blocks | `D/mobile/block-action-bar.tsx:134` | present | `N/UI/BlockSelection.swift:744`, `N/UI/NoteEditorEmbeds.swift` | medium |
| Editor: blocks | Swipe a block left to select; haptic tick at commit; tap blocks to add or drop | `D/editor/block-swipe.tsx:65` | present | `N/UI/BlockSelection.swift:93-240` | medium |
| Editor: blocks | Swipe right completes a task or nests the block under the one above | `D/editor/block-swipe.tsx:73` | present | `N/UI/BlockSelection.swift:233` | medium |
| Editor: blocks | Vertical sweep after a swipe selects neighbouring blocks | `D/editor/block-swipe-gestures.ts:33` | present | `N/UI/BlockSelection.swift` (sweep after commit) | low |
| Editor: blocks | Hold a block and drag to reorder with lift, spring and haptics | `D/editor/block-drag.ts:10`, `D/editor/block-drag-haptics.tsx` | present | `N/UI/BlockDrag.swift:12-348` | medium |
| Editor: blocks | Hold a link to open "Show link as" instead of dragging | `D/editor/link-layout-menu.tsx:33` | present | `N/UI/BlockDrag.swift` (protected link holds), `N/UI/LinkLookMenu.swift` | low |
| Editor: blocks | Copy link to a line (`^id`, `[[Note#^id]]`) | `D/editor/copy-block-link.ts:13` | missing | Desktop block handle and palette only on Tauri; not on the iPhone block bar either | low |
| Note page | Header: folder breadcrumb until the title scrolls away, then the title | `D/mobile/screens/note.tsx:130` | present | `N/UI/NoteEditor.swift:110-122` | medium |
| Note page | Outline rail: dashes at the right edge, tap lists headings, jump | `D/mobile/screens/note.tsx:180`, `D/components/notes/note-outline-rail.tsx:53` | present | `N/UI/OutlineRail.swift` | low |
| Note page | Incoming backlinks: collapsible, grouped by source, line context, load more, daily source opens Daily at its date | `D/mobile/incoming-backlinks.tsx:34` | present | `N/UI/BacklinkGroups.swift` | medium |
| Note page | On this day footer on a daily note, closed at launch | `D/mobile/on-this-day.tsx:24` | present | `N/UI/OnThisDayFooter.swift`, `N/Vault/OnThisDay.swift` | low |
| Note page | Backlinks menu sheet from the actions menu | `D/mobile/backlinks-menu-sheet.tsx:21` | present | Menu item "Linked from N notes", `N/UI/NoteEditor.swift:144` | low |
| Note page | Properties header: type pills, first filled fields folded into one line, tap opens the panel | `D/components/notes/note-field-summary.tsx:65` | present | `N/UI/NoteTypeHeader.swift` | high |
| Note page | Property editors by type: select, multi-select, checkbox, date, number, relation, text; add a loose key; remove | `D/components/notes/note-field-list.tsx:111`, `D/mobile/collection/mobile-cell-editor-drawer.tsx` | present | `N/UI/NoteProperties.swift` | high |
| Note page | Weekly note header (week range, jump) | `D/components/note-pane.tsx:648` | present | `N/UI/WeeklyNote.swift` | low |
| Note page | Note conflict banner with Keep mine, Load theirs, Keep both when a file changed under an open edit | `D/components/note-pane.tsx:681` | different | Native merges three-way automatically and, when it cannot, writes a conflict copy and toasts (`N/UI/NoteEditor.swift:77`, `N/Sync/NoteMerge.swift`); no choice offered | medium |
| Note page | Sync conflict notice on a note that has a conflicted copy | `D/components/note-pane.tsx:606,688` | different | Toast "Changed elsewhere. Your edit is in ..." only at the moment of conflict | low |
| Note page | Rename by editing the title in place; file name and links follow | `D/editor/use-inline-title-rename.ts:8`, `D/editor/title-rename.ts:4` | different | Native renames only through the menu alert (`N/UI/NoteEditor.swift:2972`, `N/Vault/NoteFiles.swift:19`); editing the title line does not rename | medium |
| Note menu | Menu entry point: one "Note actions" button in the header | `D/mobile/screens/note.tsx:134` | present | `N/UI/NoteEditor.swift:125-176` | high |
| Note menu | About this note | `D/mobile/note-actions-menu.tsx:144` | present | `N/UI/NoteEditor.swift:130`, `N/UI/NoteAboutSheet.swift` | medium |
| Note menu | Add tag (tag picker sheet) | `D/mobile/note-actions-menu.tsx:158`, `D/mobile/screens/note.tsx:182` | present | `N/UI/NoteEditor.swift:165`, `N/UI/NoteChrome.swift:112-131` | medium |
| Note menu | Add or change icon (emoji picker) | `D/mobile/note-actions-menu.tsx:173` | present | `N/UI/NoteAppearance.swift`, menu `N/UI/NoteChromeActions.swift` | low |
| Note menu | Add or change cover, with reposition and remove | `D/mobile/note-actions-menu.tsx:185`, `D/mobile/note-appearance-drawer.tsx:29` | present | `N/UI/NoteAppearance.swift:178` (position slider) | low |
| Note menu | Versions (Kore Cloud on): list, view diff in the page, Back to current, Restore | `D/mobile/versions-drawer.tsx:15`, `D/mobile/note-actions-menu.tsx:200` | present | `N/UI/CloudVersionsScreens.swift` | medium |
| Note menu | Move to (folder chooser), hidden on daily notes | `D/mobile/note-actions-menu.tsx:214`, `D/mobile/move-to-drawer.tsx:21` | present | `N/UI/NoteEditor.swift:160`, `N/UI/FolderPicker.swift` | medium |
| Note menu | Focus mode: quiet page, pill to leave | `D/mobile/note-actions-menu.tsx:227`, `D/editor/focus-mode-editor.tsx:13` | present | `N/UI/FocusMode.swift`, `N/UI/NoteEditor.swift:138-141` | low |
| Note menu | Pin or Unpin | `D/mobile/note-actions-menu.tsx:239` | present | `N/UI/NoteEditor.swift:152` | medium |
| Note menu | Private toggle (lock note from cloud AI) | `D/mobile/note-actions-menu.tsx:252` | present | `N/UI/NoteChromeActions.swift:51-59` ("Lock note") | medium |
| Note menu | Share sends the note body as text with the title as subject, frontmatter stripped | `D/mobile/share.ts:26` | different | Native shares the `.md` file URL with `ShareLink` (`N/UI/Components.swift:258`), frontmatter included | medium |
| Note menu | Delete with confirmation | `D/mobile/note-actions-menu.tsx:276`, `D/mobile/note-delete-dialog.tsx:29` | present | `N/UI/NoteEditor.swift:172,2981` (moves to vault trash) | medium |
| Note menu | Find in note and Rename entries | none in the Tauri menu | present | Native extras: `N/UI/NoteEditor.swift:136,159` | low |
| Note menu | Copy link `[[Note]]` | none in the Tauri menu | present | Native extra: `N/UI/Components.swift:255` | low |
| About sheet | Open tasks of the note, tick in place | `D/mobile/note-about-drawer.tsx:39` | present | `N/UI/NoteAboutSheet.swift` | low |
| About sheet | Latest decision section | `D/mobile/note-about-drawer.tsx:40` | present | `N/UI/NoteAboutSheet.swift`, `N/Vault/LatestDecision.swift` | low |
| About sheet | Agents that touched the note this week | `D/mobile/note-about-drawer.tsx:41`, `D/components/context-sidebar/agents-section.tsx:23` | present | `N/UI/NoteAboutSheet.swift` | low |
| About sheet | "Ask about this note" opens Chat focused on the note | `D/mobile/note-about-drawer.tsx:54` | present | `N/UI/NoteAboutSheet.swift`, `N/UI/ChatScreen.swift:112-118` | medium |
| AI in editor | Ask AI from the selection menu (never in a private note) | `D/editor/ai-menu/use-editor-ai-menu.tsx:82` | present | `N/UI/NoteEditor.swift:2719-2744`, `N/UI/AskAI.swift` | high |
| AI in editor | Prompt list: your saved prompts first, then the 11 built-ins, filtered by what you type | `C/ai/selection-prompts.ts:31-201` | present | `N/UI/AskAI.swift:12-27` (same bodies) | medium |
| AI in editor | Answer streams into a preview; Accept replaces the selection or inserts below | `D/editor/ai-menu/ai-preview-actions.tsx:30` | present | `N/UI/AskAI.swift:300-345` | high |
| AI in editor | Accept with the other placement, Retry, retry with another model, Discard | `D/editor/ai-menu/ai-preview-actions.tsx:33-57` | present | `N/UI/AskAI.swift:315-340` | medium |
| AI in editor | Free-text ask in the prompt field | `D/editor/ai-menu/use-editor-ai-menu.tsx:82` | present | `N/UI/AskAI.swift:196` ("Filter, or ask anything") | medium |
| AI in editor | Saved AI prompts: add, edit, remove, replace or insert mode, `{{selectedText}}` | `D/mobile/ai-prompt-drawer.tsx:37`, `D/hooks/use-ai-prompts.ts:27` | present | `N/UI/AIPage.swift:570-690` | medium |
| Chat | Header: history, title, new chat, close | `D/mobile/screens/chat.tsx:58,77` | present (0.3.17) | `N/UI/ChatScreen.swift:152-175`: drawer button, plain title, pencil, close; no title pill that opens a conversation menu | medium |
| Chat | Conversation menu: recent chats (Show N more), New chat, Rename, Copy chat, Save as note, Delete | `D/components/chat/chat-conversation-menu.tsx:94-166` | present (0.3.17) | Drawer lists pinned and recents with rename and delete in a context menu (`N/UI/ChatScreen.swift:977-1112`); Save chat as note is in the + menu (`N/UI/ChatAdd.swift:47`); no Copy chat | medium |
| Chat | Empty state: Suggestions (summarize my week, focus today, missing follow-ups) and Your prompts, Show N more | `D/mobile/chat-suggestions.tsx:37` | present | `N/UI/ChatScreen.swift:222-290` | medium |
| Chat | No provider: "Add an AI provider" button opens settings | `D/mobile/screens/chat.tsx:100` | present | `N/UI/ChatScreen.swift:234` (opens the AI page sheet) | high |
| Chat | Composer: multiline field, Send, Stop while streaming | `D/mobile/chat-composer.tsx:143,232,242` | present | `N/UI/ChatScreen.swift:331-470` | high |
| Chat | Steer a streaming reply with a typed message (text only) | `D/mobile/chat-composer.tsx:66,222` | present | `N/UI/ChatScreen.swift:327` ("Steering, sent to the current reply") | low |
| Chat | Attach photos | `D/mobile/chat-composer.tsx:191` | present | `N/UI/ChatAdd.swift:42` (also camera and recent photos) | medium |
| Chat | Attach files: PDFs, text, CSV (`CHAT_ATTACHMENT_ACCEPT`) with a kind badge thumbnail | `D/mobile/chat-composer.tsx:191`, `C/ai/chat/attachment-files.ts`, `D/components/chat/chat-attachment-thumb.tsx:14` | missing | Files importer allows images only (`N/UI/ChatScreen.swift:109`, `allowedContentTypes: [.image]`); no PDF or text attach | high |
| Chat | Attached files shown above the sent user message | `D/components/chat/chat-user-attachments.tsx:23` | different | Images shown as thumbs (`N/UI/ChatScreen.swift:641`); no file chips | low |
| Chat | Context chip: tap to choose what the chat reads (All notes or up to N picked notes) | `D/mobile/chat-focus-drawer.tsx:19`, `D/mobile/chat-composer.tsx:109` | different | Native chip is a static label "All notes" (`N/UI/ChatScreen.swift:333-351`); notes are attached through the + menu and a picker (`N/UI/ChatScreen.swift:1273`) | medium |
| Chat | Attach a note and attach today | `D/mobile/chat-focus-drawer.tsx:75` | present | `N/UI/ChatAdd.swift:44-45` | medium |
| Chat | Model picker grouped by provider, checkmark rows | `D/mobile/chat-model-drawer.tsx:18` | present | `N/UI/ChatScreen.swift:1119-1216` | medium |
| Chat | Effort control (not in Tauri iPhone) | none | present | Native extra `N/UI/ChatScreen.swift:1218` | low |
| Chat | Providers: OpenAI, Anthropic, Google, OpenRouter, OpenAI-compatible, ChatGPT sign-in | `C/ai/provider-catalog.ts` | present | `N/Chat/AIProviders.swift:12-84`, `N/Chat/ProviderEngines.swift`, `N/Chat/ChatGPTAuth.swift` | high |
| Chat | Add provider sheet: key check, "Save anyway" when unreachable, consent text before saving | `D/mobile/add-ai-provider-drawer.tsx:44`, `D/mobile/ai-provider-consent.tsx:20` | present | `N/UI/AIPage.swift:299-461` | high |
| Chat | Provider actions: make default, remove | `D/mobile/ai-provider-actions-drawer.tsx:31` | present | `N/UI/AIPage.swift:520-546` | medium |
| Chat | Keys in the device keychain, never synced | `D/mobile/screens/settings.tsx` | present | `N/Chat/Keychain.swift` | high |
| Chat | Custom system prompt editor | `D/mobile/chat-system-prompt-drawer.tsx:15` | present | `N/UI/AIPage.swift:570-590` | low |
| Chat | Streaming Markdown in replies: headings, lists, quote, code, inline marks | `D/components/chat/chat-assistant-part.tsx:26` | present | `N/UI/ChatScreen.swift:861-960` | high |
| Chat | Replies render tables, images and horizontal rules (read-only Meowdown view) | `D/components/chat/chat-turn.tsx:93` | missing | Native `MarkdownText` blocks: heading, bullet, quote, code, paragraph only (`N/UI/ChatScreen.swift:880`) | medium |
| Chat | `[[note]]` citations in answers open the note | `D/components/chat/chat-turn.tsx:93`, `D/editor/use-answer-link-navigation.ts:19` | present | `N/UI/ChatScreen.swift:954-975`, `N/Chat/AnswerLinks.swift` | high |
| Chat | `::note{path}` directive in a reply becomes a note card (live title over path) | `D/components/chat/chat-note-card.tsx:22`, `C/ai/chat/note-directives.ts` | missing | No directive parsing in native chat | medium |
| Chat | Tool activity folds into "Working" then "Worked · N steps", open while streaming | `D/components/chat/chat-activity-fold.tsx:29` | present | `N/UI/ChatScreen.swift:757-798`, `N/Chat/ActivityRuns.swift` | medium |
| Chat | Failed tool call as a quiet line, error on tap | `D/components/chat/chat-failed-chip.tsx:33` | present | `N/UI/ChatScreen.swift:801-838` | low |
| Chat | Tool chips name what was searched or read, tap opens the note | `D/components/chat/chat-tool-chip.tsx:141` | present | `N/UI/ChatScreen.swift:700-725`, `N/Chat/ChatModels.swift:10-30` | medium |
| Chat | Note edits land when the reply settles with an Undo; refuses once the note moved on | `D/components/chat/chat-change-card.tsx:29`, `D/components/chat/chat-note-patch-card.tsx:24` | present | `N/Chat/ChatUndo.swift`, `N/UI/ChatScreen.swift:607-632,700-725` | high |
| Chat | Edit card shows the hunk as a line diff | `D/components/chat/chat-note-patch-card.tsx:24` | different | Native shows one summary line plus Undo, no diff | low |
| Chat | Property chip: set_note_property lands with Undo writing the old value back | `D/components/chat/chat-property-chip.tsx:53` | present | `N/Chat/ActivityRuns.swift:23` (write tool, Undo line) | low |
| Chat | Chat can set a tag icon (card with old and new glyph, Undo) | `D/components/chat/chat-tag-icon-card.tsx:45`, `C/ai/chat/tag-tools.ts:109` | missing | No `set_tag_icon` or `list_tag_icons` tool (`N/Chat/VaultTools.swift:25-45`, `N/Chat/VaultToolsMore.swift`) | low |
| Chat | Chat can set a tag's property schema (diff card, Undo) | `D/components/chat/chat-tag-schema-card.tsx:39`, `C/ai/chat/tag-tools.ts:187` | missing | No `set_tag_schema` tool | low |
| Chat | Chat can set a note's type (card, Undo) | `D/components/chat/chat-note-type-card.tsx:23`, `C/ai/chat/tag-tools.ts:141` | missing | No `set_note_type` tool | medium |
| Chat | Tool: search_notes, read_notes, list_recent_notes, list_daily_notes | `C/ai/chat/tools.ts:244-421` | present | `N/Chat/VaultTools.swift:25-31` | high |
| Chat | Tool: list_collection and set_note_property | `C/ai/chat/tools.ts:297,352` | present | `N/Chat/VaultToolsMore.swift:15-20` | medium |
| Chat | Tool: edit_note exact-passage replace | `C/ai/chat/tools.ts:390` | present | `N/Chat/VaultTools.swift:40` | high |
| Chat | Tool: read_assets (image and PDF descriptions) | `C/ai/chat/tools.ts:432` | present | `N/Chat/VaultToolsMore.swift:25` | low |
| Chat | Tool: open_web_page and read_web_page | `C/ai/chat/tools.ts:445,456` | present | `N/Chat/VaultToolsMore.swift:27-29` | medium |
| Chat | Tool: list_tags | `C/ai/chat/tag-tools.ts:76` | present | `N/Chat/VaultTools.swift:33` | low |
| Chat | Memory tools: remember, forget, open_loop, update_loop, close_loop, record_decision, log_episode | `C/ai/chat/memory-tools.ts:100-106` | present | `N/Chat/VaultToolsMore.swift:36-58`, `N/Memory/MemoryWriter.swift` | medium |
| Chat | Private notes never sent to a cloud model | `C/ai/checkers.ts` | present | `N/Chat/VaultTools.swift` (`allowPrivate`), footer in chat settings | high |
| Chat | Context sources pill above a reply: the notes that rode along, collapsed, tap row opens | `D/components/chat/chat-context-sources.tsx:31` | missing | No provenance pill in native replies | low |
| Chat | Live "Thinking" status line with the reasoning summary heading and "Thought for 12s" | `D/components/chat/chat-thinking.tsx:12` | different | Native shows three breathing dots and a glow around the composer (`N/UI/ChatScreen.swift:840,458`); no reasoning summary or duration | low |
| Chat | Copy button on each reply | `D/components/chat/chat-copy-button.tsx:20` | present (0.3.17) | No copy affordance on replies (text selection only) | medium |
| Chat | Save one reply as a note (button beside copy) | `D/components/chat/chat-save-note-button.tsx:23` | present (0.3.17) | Native saves the whole chat as a note from the + menu (`N/UI/ChatAdd.swift:47`), not one reply | low |
| Chat | Copy the whole chat | `D/components/chat/chat-conversation-menu.tsx:149` | present (0.3.17) | No Copy chat item | low |
| Chat | Retry a failed reply | none seen in Tauri iPhone | present | Native extra `N/UI/ChatScreen.swift:692` | low |
| Memory | Memory screen: Episodes and Overview tabs, opens on Episodes when there is one | `D/mobile/screens/memory.tsx:26-109` | present | `N/UI/MemoryScreen.swift:34-80` | medium |
| Memory | Episodes grouped by day with the agent's logo | `D/components/memory/memory-episodes.tsx:155` | present | `N/UI/MemoryScreen.swift:344` | medium |
| Memory | Episode detail: what it did, what it learned, every changed line as a diff | `D/components/memory/memory-episodes.tsx:236` | present | `N/UI/MemoryScreen.swift:380-480` | medium |
| Memory | Episode without a written episode explains it was put together from runs | `D/mobile/screens/memory.tsx:76` | present | `N/UI/MemoryScreen.swift:381` | low |
| Memory | Overview: Now, In transit, Open loops, Decisions, Exclusions, Recent memory writes; each row opens its file | `D/components/memory/memory-overview.tsx:13-25` | present | `N/UI/MemoryScreen.swift:136-274` | medium |
| Memory | "Memory isn't set up in this vault" empty state | `D/mobile/screens/memory.tsx:58` | present | `N/UI/MemoryScreen.swift:34` | low |
| Memory | Undo an episode (Mac only; the phone tells you to use the Mac) | `D/mobile/screens/memory.tsx:73-80` | present | `N/UI/MemoryScreen.swift:395` (same message) | low |
| Agents | Connect Agents page: Kore link and key to copy, agent list, numbered steps per agent | `D/mobile/settings-agents-group.tsx:23` | present | `N/UI/AgentsPage.swift` | high |
| Agents | Agents already connected are marked | `D/mobile/settings-agents-group.tsx:17` | present | `N/UI/AgentsPage.swift` (Kore Cloud grants matched by site and name) | medium |
| Agents | "While you were away" card on today: one sentence per agent, See changes, Keep, Undo a run | `D/components/agent-ink/away-card.tsx:30` | present | `N/UI/AgentInkViews.swift` | medium |
| Agents | Mark under an agent's lines: who and when, Keep, Undo, Why | `D/editor/line-author-shading.tsx:44` | present | `N/UI/AgentInkMarks.swift` | medium |
| Agents | Agent presence capsule and activity feed | `D/components/agent-presence/agent-presence-capsule.tsx` | missing | Desktop surface only (note tabs strip and sidebar); not on the iPhone shell, listed for completeness | low |
| Connectors | Connected apps list (Granola, Readwise) with status text | `D/mobile/connectors-group.tsx:9` | present | `N/UI/Connectors.swift` | medium |
| Connectors | Connector sheet: key, sync every, destination path pattern with preview, content options, daily-note link, disconnect | `D/mobile/connector-drawer.tsx:32` | present | `N/UI/Connectors.swift`, `N/Connectors/ConnectorSettings.swift` | medium |
| Connectors | Granola meetings imported as notes, never rewritten | `C/connectors/granola.ts` | present | `N/Connectors/Granola.swift` | medium |
| Connectors | Readwise highlights appended per source document | `C/connectors/readwise.ts` | present | `N/Connectors/Readwise.swift` | medium |
| Connectors | Calendar toggle: show today's meetings on the daily note | `D/mobile/mobile-calendar-settings.tsx` | present | `N/UI/Connectors.swift`, `N/UI/DayEvents.swift` | medium |

#### Top 25 missing or different rows by user impact

1. Chat: attach files (PDF, text, CSV); native allows images only.
2. Editor: save failure is silent; Tauri shows "Saving failed" and "Couldn't save the pasted image".
3. Note menu: Share sends the `.md` file with frontmatter; Tauri sends the body as text with the title as subject.
4. Note page: conflict handling is automatic merge or a conflict copy; Tauri asks Keep mine, Load theirs or Keep both.
5. Editor: cross-note `[[Note#Heading]]` and `[[Note#^id]]` links do not scroll to the target.
6. Editor: opening a note from search does not highlight and scroll to the match.
7. Editor: link previews and favicons are fetched for `private: true` notes (Tauri skips them).
8. Editor: `[[` does not accept date phrases ("tomorrow", "next friday").
9. Editor: pasting a file (PDF, audio, other attachment) does nothing special; only images and rich text are handled.
10. Note page: renaming by editing the title line is not supported; only the menu alert renames.
11. Editor: video and audio embeds open in Quick Look; Tauri plays them inline.
12. Editor: table row and column controls are missing (Tab moves cells, nothing adds a row).
13. Chat: replies render no tables, images or rules.
14. Chat: no Copy button on replies and no Copy chat.
15. Chat: the "All notes" context chip is a label, not the control that picks what the chat reads.
16. Chat: header has no conversation menu (title pill with recents, Rename, Copy chat, Save as note, Delete); the drawer covers part of it.
17. Chat: `::note{path}` directives are not turned into note cards.
18. Chat: no `set_note_type` tool, so the chat cannot type a note.
19. Chat: edit cards show a one-line summary, not the line diff.
20. Editor: Turn into has no Page tile.
21. Editor: block zoom only from the action bar (no bullet tap, no breadcrumb).
22. Editor: tag-only membership paragraph is not collapsed.
23. Chat: no context sources pill showing which notes rode along.
24. Chat: "Thinking" is three dots, with no reasoning summary or "Thought for Ns".
25. Editor: callout fold markers `[!note]-` and `+` do not collapse the callout.
