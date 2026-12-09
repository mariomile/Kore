# Visual parity: Kore Native vs Tauri iPhone (2026-12-09)

Reference: the Tauri iPhone app. Tauri shots from Mario's device are in
`feedback/2026-12-09/tauri-reference/` (visual reference only). Native shots
are from the simulator on a synthetic vault, in `parity-native-2026-12-09/`.

| Screen | Tauri | Native | Differences found | Status |
|---|---|---|---|---|
| Daily, today | `1-daily-future-day-on-this-day.png` | `N01b-daily-today.png` | Header inset was 20pt (Tauri 16); day title was pinned instead of scrolling; H2/H3 sizes; heading with a link not bold | Fixed |
| Daily, other day with an X card | `1-daily-future-day-on-this-day.png` | `N02-daily-other-xcard.png` | Card date and "X posts" pill overlapped the byline; date on its own line above the pill in Tauri | Fixed |
| Daily, On this day | `1-daily-future-day-on-this-day.png` | `N03-daily-onthisday.png`, `N03b-daily-onthisday-scrolled.png` | Excerpt lines (3), "Mon 2025" detail, 12/14 type; section drew over the card in edit mode | Fixed |
| Note page with backlinks | (no Tauri shot; Tauri backlinks spec) | `N04-note-backlinks.png` | Backlink snippets now render like the note (X card included), compact, by date; seams inside snippet cards; card bottom clipped; footer drawn over the title on first open; backlinks right under the "+" row (Tauri gives the body `min-h-[30dvh]`, also on the day slide) | Fixed |
| Notes home | `2-notes-home-pinned.png` | `N05-notes-home.png`, `N05-notes-home-dark.png` | Large "Notes" title (Tauri: search leads); accent circles (Tauri: neutral tile); count on the right (Tauri: "3 notes" / "Type · 3 notes" under the name); cards without border | Fixed |
| All notes | (Tauri source `mobile/screens/all-notes.tsx`) | `N06-all-notes.png`, `N06-all-notes-dark.png`, `N06b-filter-show.png` | Large title (Tauri: back + search in one row); Show pill (#888, Tauri has none) | Fixed: Show moved into Filter's first section |
| Tasks | `3-tasks-inbox-xcard.png` | `N07-tasks.png`, `N07b-tasks-inbox.png` | Native groups tasks under their note in a card; Tauri lists them flat with the date on the right; Tauri's filter icon has no round button | Not changed (deliberate, below) |
| Settings | `5-settings.png` | `N08-settings.png` | Rows ~72pt tall (Tauri ~40pt) | Fixed: 44pt rows |
| Search | (Tauri: All notes search) | `N06-all-notes.png` | Placeholder "Search" (Tauri "Search anything…"); field below a title | Fixed with All notes |
| Chat | (no Tauri shot) | `N09-chat.png` | None visible: greeting, suggestions, composer with scope and model | Checked |
| Sync | (no Tauri shot) | `N10-sync.png` | None visible; errors show path, status and Cloudflare code | Checked |
| Keyboard toolbar | (no Tauri shot) | `N11-keyboard-toolbar.png` | None visible: one pill, slash, list, task, link, tag, indent, dismiss | Checked |

## Deliberate Native differences

- Folder breadcrumb above a note's title.
- "+" property row under the title.
- "[[]] N" backlinks pill in the note toolbar.
- Smaller gap between the title and a first-line heading.
- Notes home search field keeps the magnifier icon.
- All notes keeps the Notes / Folders / Types segment (Tauri reaches folders through a chip and has no types list).
- Tasks are grouped by note, in cards, with the round filter button.
- Settings opens as a sheet with a close button (Tauri pushes a page with back); rows stay 44pt for the touch target.

## Not compared

Large text: no Tauri reference to compare against.
