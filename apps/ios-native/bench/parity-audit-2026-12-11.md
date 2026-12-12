# Kore Native vs Tauri iPhone: screen-by-screen parity audit (2026-12-11)

Spec: the Tauri iPhone app on `master` 3fa1430 (v0.193 + #934 #935).
Audited: Kore Native on `claude/project-thread-8mb9ds` e89b0af (0.3.6 + Daily reference shots).
Method: (1) code audit of every Tauri mobile surface (`apps/desktop/src/mobile`, 114 components, plus the shared editor and collection code it mounts) against `apps/ios-native/KoreNative` (160 Swift files); every Tauri label, menu row and screen was searched in Native and each miss checked by hand; (2) side-by-side simulator shots, light and dark, both apps on one simulator reading one synthetic vault (section B, filled in when the shared simulator is free).

`bench/parity.md` on the Native branch (273 rows, 2026-12-07) is stale: its table still marks as missing many things later passes built (onboarding, vault switcher, block action bar, embeds, settings pages, memory, agents, audio…). This file is the current list. Already-known open items that are still open are marked *(known)*.

## A. Gap list, ranked by impact

Impact = how often Mario meets it on his real vault x how broken it looks when he does.

### Batch 1: features missing (sent to the Native thread 2026-12-11)

| # | Gap | Tauri (spec) | Native today | Impact |
|---|---|---|---|---|
| 1 | **Type page layouts.** Board, Calendar, Timeline, Gallery missing. A type Mario set to Board or Calendar on the Mac (stored per tag, shared) opens as a table on Native. | `M/collection/mobile-type-page.tsx`, `mobile-board.tsx`, `mobile-calendar.tsx`, `mobile-timeline.tsx` (zoom), `mobile-gallery.tsx`; switcher order Table, Board, Calendar, Timeline, Gallery; Board needs a group field, Calendar/Timeline a date field (`mobile-type-view.ts`) | `UI/TypeTable.swift` `TypeView` = table, list only *(known: "collection views beyond the typed list")* | High |
| 2 | **Type page view options.** Filter by any field with conditions (is, contains, >, <, is set, is empty, ticked) and Match all/any, Clear filters; sort by any field and direction; Group by; show/hide Fields; Freeze columns (None, Title, Up to X). | `M/collection/mobile-view-options.tsx` | sort by Title or Last updated only, nothing else | High |
| 3 | **Saved views.** New view, rename, delete, switch; the views a type has on the Mac. | `M/collection/mobile-views-sheet.tsx`, `mobile-view-bar.tsx` | none | High |
| 4 | **Edit cells in the type table.** Tap a cell: select, multi-select, date (Clear date), rating (Clear rating), checkbox, number, text, relation editors; optimistic value (#935). | `M/collection/mobile-cell-editor-drawer.tsx`, `mobile-collection-table.tsx` | a row only opens its note (`TypeTable` "A row opens its note") | High |
| 5 | **Collection embeds in a note.** A ` ```collection ` fence (tag, view, `sort:`, `filter:` lines) renders a live table, board, gallery or calendar inside the note, with Show all and "Remove view from note"; the `/` menu has "Type: #tag" to insert one. | `M/collection/mobile-collection-embed.tsx`, core `tags/collection-embed.ts`, `editor/use-collection-slash-items.ts` | the fence shows as a raw code block; no slash item | High (any note made on the Mac with an embedded view) |
| 6 | **Note ••• menu rows.** Focus mode and Share are missing. Private toggle is worded "Make private / Make public" where Tauri says "Lock note / Unlock note". | `M/note-actions-menu.tsx` (About, Add tag, Icon, Cover, Move to, Focus mode, Pin, Lock note, Share, Delete) | `UI/NoteEditor.swift` menu has About, Outline, Find, Linked from, Pin, Rename, Move, type, tag, Properties, icon/cover, private, Delete | Medium |
| 7 | **Backlinks options.** The ⋯ on Incoming backlinks: Expand all, Collapse all, then sorts (active one shows direction, second tap flips). | `M/backlinks-menu-sheet.tsx` (#809 sort) | one section toggle; no sort, no expand/collapse all | Medium |
| 8 | **Canvas files.** `.canvas` opens read-only (cards, groups, edges, pan). | `components/canvas/canvas-screen.tsx` via `M/mobile-screen.tsx` `canvas` route | no viewer (only synced as a file) | Medium (agents write canvases: `draw_canvas`) |
| 9 | **Obsidian `.base` files.** Opens as a database page. | `BaseScreen` via `M/mobile-screen.tsx` `base` route | no viewer | Low-Medium |
| 10 | **New note from a type page.** Table's last row "New" turns into a title field that creates a typed note; Board lanes have "New in <lane>"; Calendar has "New on <day>". | `mobile-collection-table.tsx:902`, `mobile-board.tsx:249`, `mobile-calendar.tsx:209` (`createTitledCollectionNote`) | none on the type page (new notes only from New, then a type) | Medium |

Checked and at parity, no action: Settings (every Tauri row label found in Native's settings pages; only "Show today's meetings" is worded differently), Kore Cloud pairing (Native scans the Mac's QR in-app and accepts `kore://pair` text), tasks edit sheet (Complete/Reopen, Convert, Open note, Delete, Priority, Schedule), note icon and cover, About this note, What's new, vault switcher and onboarding, memory and agents pages, audio memos, chat providers.

### Batch 2: visual and behaviour differences from the side-by-side (sent 2026-12-11)

Pairs (Tauri left, Native right, light and dark): `pairs/` here, sources in `apps/ios-native/bench/parity-2026-12-11/{tauri,native}/` on 8mb9ds (f4f2c0e3). Native 0.3.6 build 202612111434 on sim 9C39DD6E; Tauri master 3fa1430 rendered in the cloud at 402x874 (Chromium, so no status bar or keyboard; fonts and tokens are the app's own).

| # | Difference | Tauri (spec) | Native 0.3.6 | Pair | Impact |
|---|---|---|---|---|---|
| B1 | **New sheet has no capture field.** | Sheet "Add to today's daily": text field, Daily / Task / Note chips, mic, send (`M/capture-drawer.tsx`) | four tiles (Daily, Task, Note, Voice), nothing to type into | `14-new` | High: the fastest capture path |
| B2 | **Type table cells and footer.** | Select values as tinted pills in the option's colour (In progress orange, Done blue, Planned orange); last row "+ New"; footer "5 notes · 5 filled · 3 filled" | grey pills with a dot, and the Done dot is green like In progress; no New row, no footer | `12-type-project` | Medium |
| B3 | **Folder page header.** | One-line breadcrumb title "Active / Projects" with count, then sort, grid, ••• (Mario 2026-11-27: folder title on one line) | "Active" eyebrow above a large "Projects" title with the type icon; search, +, ••• | `17-folder` | Medium |
| B4 | **Folder lists an extra folder.** | Active/Projects: Atlas, Garden, Harbor, Lisbon Flat | also "Atlas Launch Plan · 3 notes" (that note lives in top-level `Projects/`) | `17-folder` | Medium (wrong content), check the type `folder:` pattern |
| B5 | **Tag counts wrong.** | Book 1, Meeting 2, Person 5, Project 5 (tag sheet and Types agree) | tag list says person 7, project 6, book 5, meeting 3 while Types say 5, 5, 1, 2 | `22b-tag-list`, `12a-types-list` | Medium (wrong numbers) |
| B6 | **Daily bottom inset.** | On this day scrolls fully clear of the tab bar | stops ~50pt early; the last entry stays under the tab bar | `02-daily-scrolled` | Medium |
| B7 | **Link cards.** | Preview card with picture, description, domain and the look/open buttons; a lnkd.in URL in a bullet becomes a card too | compact title + domain card, no picture or description; the lnkd.in bullet stays a bare blue URL | `05-links` | Medium. Caveat: Tauri's dev build seeds link metadata offline; check Native on network before fixing |
| B8 | **Sort sheet lacks Last opened.** | Last updated, Last opened, Title (#854) | Last updated, Title | `21-sort` | Low-Medium |
| B9 | **Heading fold chevron.** | iPhone shows the chevron after every heading ("Morning ⌄") with no caret | only on the caret's heading (0.2.5 read Tauri's hover as caret) | `01-daily` | Low-Medium |
| B10 | **Properties collapsed by default.** | One summary row of pills (#project, In progress, Ada Lovelace) with a chevron; tap expands the panel | panel always expanded | `03-note-typed` | Low: Mario kept Native's panel look (2026-12-09); only the collapsed default differs. Ask him before changing |
| B11 | **On this day excerpt.** | Lines joined into one paragraph, cut at 3 lines with "…" | keeps the note's line break mid-excerpt | `01-daily` | Low |
| B12 | **Note ••• menu shape.** | Bottom sheet list, no dividers | system pull-down menu with section dividers (Focus mode and Share missing: batch 1 #6) | `15-note-menu` | Low |

Matches (no action): Daily header, week strip and day title; month picker; Tasks groups and counts (Native's chips and cards are kept decisions); Settings home rows; dark theme tokens; typed note backlinks; X post card (Native's initials avatar is a kept decision); keyboard toolbar order.

Not a bug: on the sim Native did not follow simctl's dark switch because `appearance.theme` was stored as Light by earlier tests; the default is System, as on Tauri.

## Batch 3: re-check of Native 0.3.12 (f338a0ff) against Tauri master 40fd6c15, 2026-12-12

Method as before: Tauri in the cloud (`?platform=ios&seed=audit`, 402x874), Native on sim 9C39DD6E with vault2. Pairs (Tauri left, Native right, light and dark) in `pairs-0.3.12/`; Native PNGs on 8mb9ds at a0e4d46f, `apps/ios-native/bench/parity-2026-12-11/native2/`.
Batches 1 and 2 hold except B10 (properties collapsed, waiting on Mario) and B12 (menu shape, kept on purpose).

| # | Gap | Tauri (spec) | Native 0.3.12 | Shot | Impact |
|---|---|---|---|---|---|
| C1 | Canvas cards | Note cards render checkboxes and tag pills | Raw markdown (`[ ] task`, plain `#launch`); by path (deep link) the whole file opens as JSON in the editor | `23-canvas` | High |
| C2 | Link cards in lists | Every link in the bullet list is a card inside its bullet: image, description, site line, display-mode + open buttons; lnkd.in card with LinkedIn badge | First card loses its bullet and indents, lnkd.in stays a plain link, third card sits outside the list | `05-links` | Medium |
| C3 | Collection embed | Header: title, count, › to open the type, filter, trash. Shape switcher icon-only with only the views that exist (Person: Table, Grid). Table has #, column icons, grid, New row. Board lanes are grey columns | All four shapes with labels, ••• and collapse chevron; table without #, icons, New row; no lane columns | `06-collection-embed` | Medium |
| C4 | Folder page | A to Z; list/grid toggle in the header next to the title; no sort button, no "Folders · 4" label. Grid = folder-shaped cards with notes peeking (#938) | Z to A, toggle + sort on a second row, section label, plain grid cards | `17-folder`, `17b-folder-grid` | Medium |
| C5 | Focus mode | "Focus ×" pill, nothing dimmed, keyboard stays closed | "15 words ×", other blocks dimmed, keyboard opens | `25-focus` | Medium |
| C6 | Freeze columns default | None | Title (divider after Title) | `12`, `12d` | Low |
| C7 | Sheet rows | ~45 pt rows, footnotes under View options groups | ~73 pt rows, last row clipped (Sort by number of mentions, Freeze columns), no footnotes | `12d`, `18`, `21` | Low |
| C8 | Small text | Embed link shows file name only; scrolled note shows its title in the nav bar | Full path "Maps/Launch map.canvas"; nav bar keeps the folder | `06b` | Low |
| C9 | Month picker | Months as plain text, only the current one filled | Every month a grey pill | `19` | Low |

Also seen on the sim, already being fixed by the Native thread: ••• note menu cut at "Add cover", empty band under the week strip on a short daily.
Not comparable this pass: Tasks (pass crossed midnight), X posts (dev renders blank), .base (dev bridge can't open it), Notes home pins (dev ignores .kore.json), All notes chips (Native follows the approved vault v2 layout).
