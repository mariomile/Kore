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

### Batch 2: visual differences from the simulator (section B)

To be filled from the side-by-side pass.

## B. Side-by-side screens

Pending the shared simulator (iPhone 17 Pro 9C39DD6E, in use by the Native thread's Mac session).
