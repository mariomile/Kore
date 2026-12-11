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
