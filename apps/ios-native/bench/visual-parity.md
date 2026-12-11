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
| Tasks | `3-tasks-inbox-xcard.png` | `N07-tasks.png`, `N07b-tasks-inbox.png`, `N13-tasks-inbox-dark.png` | Inbox was split per note (Tauri: one "Inbox N" group, newest first); headers without the kind icon; note title under each row (Tauri: the daily's date on the right); round filter button (Tauri: bare glyph) | Fixed (rows stay in a rounded card, design system) |
| Settings | `5-settings.png` | `N08-settings.png`, `N14-settings-pushed-light.png`, `N14-settings-pushed-dark.png` | Opened as a sheet with a close button (Tauri: pushed page with back, tab bar visible); rows ~52pt (Tauri ~40pt); gap under the search; cards without Tauri's thin border | Fixed: pushed from Daily, bordered cards, 44pt rows (touch target) |
| All notes cards (0.2.2) | `feedback/2026-12-09/native-021-all-notes-cards.png` (device, 0.2.1) | `N17-all-notes-cards.png`, `N17-all-notes-cards-dark.png`, `N17b-all-notes-cards-scrolled.png` | Cards showed a one-line plain snippet (Tauri: the note's real blocks); every card the same height; X posts as raw syntax; no picture | Fixed: two-column masonry, cards size to their content up to a 180pt body with a fade; tasks, bullets, quotes, tables, X posts (avatar or initials), link cards and the first picture, the daily's date as its title |
| Note page with properties (0.2.2) | `feedback/2026-12-09/tauri-note-properties.png` | `N18-note-properties-dark.png`, `N19-note-menu-dark.png` | Text jumped under the panel on "N empty" (video `video/2026-12-09-props-before.mp4`); folder breadcrumb above the title; separate outline and backlinks buttons; no "Add a property" | Fixed: text moves with the panel (`video/2026-12-09-props-after.mp4`); breadcrumb in the bar as Tauri draws it (two nearest folders, quiet, `N20-breadcrumb-*.png`); one ••• menu with Outline and "Linked from N notes"; "+ Add a property" before "N empty" |
| Link cards in lists (0.2.2) | `feedback/2026-12-09/tauri-links-xcard.png` | `N16-links-bullet-cards.png` | A bare URL in a bullet stayed a blue link (lnkd.in included) | Fixed: card inset at the list's indent, dot hidden off the caret's line; lnkd.in resolves to the target page, LinkedIn titles cleaned |
| Sync warning (0.2.2) | `feedback/2026-12-09/native-sync-500.png` | `N17-all-notes-cards.png` | Warning pill floated over the note text | Fixed: sits in the tab bar's gap, taps open Sync |
| Type page | `4-type-table-concept.png` | `N15-type-table-dark.png` | None left: header with type, count, search, settings; Table pill and options; `#`, Title, field columns with glyphs, link chips, gridlines, fields scroll under a frozen Title | Checked |
| Search | (Tauri: All notes search) | `N06-all-notes.png` | Placeholder "Search" (Tauri "Search anything…"); field below a title | Fixed with All notes |
| Chat | (no Tauri shot) | `N09-chat.png` | None visible: greeting, suggestions, composer with scope and model | Checked |
| Sync | (no Tauri shot) | `N10-sync.png` | None visible; errors show path, status and Cloudflare code | Checked |
| Keyboard toolbar | (no Tauri shot) | `N11-keyboard-toolbar.png` | Icons were 22pt in the body ink; Tauri's are 20px in the muted ink | Fixed in 0.2.4 |

## Editor (0.2.4)

Measured from Tauri's iPhone CSS (`src/styles/index.css`, meowdown `style.css`, `mobile/formatting-toolbar.tsx`, `mobile/mobile-day-events.tsx`) and compared on the simulator. Shots: `N22-daily-lists-{light,dark}.png`, `N23-editor-lists-{light,dark}.png`. Device feedback: `feedback/2026-12-09/native-023-editor-daily.png`.

| Area | Tauri | Native before | Status |
|---|---|---|---|
| Empty bullet caret | Caret right after the dot, text height | Caret tall, low and away from the dot (marker hidden in a 0.01pt font) | Fixed: marker keeps the body font, caret trimmed to the font's height |
| Bullet dot | 5px, centred in a 1lh (25.5px) column, on the first line | 6pt, 14pt left of the text, on the cap height | Fixed: 5pt, centred in the 1lh column, on the x-height |
| List indent | 25.5px per level | 22pt per level, plus a hidden tab jumping a tab stop | Fixed: 25.5pt, tabs take no room |
| Task box | 16.8px round, centred in the marker column | 20pt, 18pt left of the text | Fixed: 17pt, centred in the column (Kore's Circle / CheckCircle glyphs kept) |
| Numbers | "N. " right-aligned in the marker column, body size and ink | At the margin, muted medium | Fixed |
| Body line | 17px, line height 1.5 (25.5px) | Line multiple 1.15 (about 23.7pt) | Fixed |
| Block gap | 0.4em (6.8px); a markdown blank line adds nothing | 2pt plus a 10pt blank line | Fixed: 7pt; a blank line collapses when the caret is elsewhere |
| H2 / H3 | 18 / 16px, margins 1.25em above, 0.4em below | 19 / 17pt, 6pt above, 4pt below | Fixed |
| Quote | Upright, secondary ink, 2px accent-soft bar | Italic, no bar | Upright now; bar left out (house rule: no side bars) |
| Meetings | Rows under the week strip, above the pages, fixed while the note scrolls; tap adds and opens | Pills under the day title, scrolling with the note, behind a confirm sheet | Fixed: Tauri's rows (calendar icon, title, time), 44pt tall for touch; tap adds and opens |
| Gap pill to first line | None (meetings are above the page) | Large gap under the pill | Fixed by the move |
| Day title | 28px bold, today in the accent | Same | Matches. A grey title on device is the slate accent setting |
| Return on empty nested item | Goes up a level | Ended the list | Fixed |
| Return on empty top-level item | Back to plain text at the margin | Ended the list but the caret stayed indented | Fixed |
| Backspace at start of an item | Unwraps it | Same | Matches |
| Toolbar order | Slash, list, checklist, link, tag, outdent, indent, up, down, image, then dismiss | Same | Matches; the last three scroll in on a 402pt screen |

## Side by side on one simulator (0.2.5)

Both apps on the same simulator (iPhone 17 Pro) reading the same synthetic vault (`make-page-vault.py` + `make-types-vault.py` + `make-scroll-vault.py`, Tauri's dev app pointed at its Documents folder). Pairs in `parity-v31/` (Tauri left, Native right); `before-` shots are Native 0.2.4.

| Screen | Pair | Differences found | Status |
|---|---|---|---|
| Daily, ticked task | `daily.png`, `before-daily.png` (dark) | Outline check and a strike (Tauri: a filled accent circle with a check, muted text, no strike) | Fixed |
| Daily, tags | `daily.png` | `#atlas` was plain accent text (Tauri: meowdown's accent pill, 6pt corners, 6pt room each side) | Fixed |
| Daily, dates | `daily.png` | Accent pill with a relative day ("Tomorrow", "Friday") (Tauri: neutral chip, `EEE, MMM d`, `MMM d, yyyy` in another year) | Fixed (`ParityTests.testDateChipsReadAsTauriDates`) |
| Daily, line under a task | `daily.png` | "Lunch with…" right under a task sat at the margin with a gap (Tauri: lazy continuation, inside the item, no gap) | Fixed (`ParityTests.testLazyContinuationTakesTheItemAbove`) |
| Daily, header | `daily.png` | Month title 11pt left of centre (the hidden Today pill kept its room); day title 16pt closer to the first heading | Fixed |
| Headings | `daily.png`, `note-table.png` | A fold chevron on every heading (Tauri: on hover, so on the caret's heading, and on a folded one) | Fixed |
| Note, callout | `note.png`, `before-note.png` (dark) | `[!tip]` in the accent, rounded wash, sparkles (Tauri: cyan, 3pt bar on the left, 9% wash, flame); category hues for abstract, question, example, quote | Fixed |
| Note, `[[#Risks]]` | `note.png` | Read "Risks" (Tauri: "#Risks") | Fixed |
| Note, table | `note-table.png` | Compact grey card (Tauri: full-width bordered grid, padded cells) | Fixed |
| Sync | `sync.png` | No intro sentence (Tauri: "Keep your notes the same on every device…") | Fixed |
| Settings, Appearance, Writing | `settings.png` | Same groups, rows and values | Checked |
| Tasks: Inbox, Today, Upcoming, Projects | `tasks.png` | Same groups and counts; Native draws dates and repeats as chips, Tauri raw | Kept (chips are Native's reading of task metadata, as in the editor) |
| Keyboard toolbar | `keyboard.png` | Same actions in Tauri's order; Native's glass pill scrolls the last three in | Checked |
| Dark | `daily-dark.png`, `note-dark.png`, `notes-dark.png` | Same as light | Fixed with light |
| Notes home | `notes.png` | Native lists notes pinned in their frontmatter under the pinned folders and types (Tauri: only `.kore.json` pins) | Kept (vault organisation v2) |
| Folders | `folders.png` | Native: tree under Notes / Folders / Types; Tauri: a card grid page | Kept (vault organisation v2) |
| Widgets in simulator tests | (crash log) | `KoreWidgets` stopped with "Can't create CHSIntentReference from OpenURLIntent": the simulator's Siri intents service was unreachable | Fixed: the two Control Center controls are left out of simulator builds; devices keep them |

## Daily page, 11 Dec 2026 (device feedback)

Reference: `feedback/2026-12-11/` (Mario's iPhone recording and the Tauri
recording of the same day). Native shots on `bench/make-daily-vault.py`, light
and dark, by `DailyParityTests`.

| Element | Tauri | Native before | Native now | Test |
|---|---|---|---|---|
| X post card: face, name, handle, date, X posts pill, picture | All shown | Raw `![](assets/x-….png)` line, initials, no picture: the files were still in iCloud (hidden `.name.icloud` placeholders), which Native never saw, so it never downloaded them | Placeholders count as present, the download starts, the raw line stays hidden while it comes and the picture draws when it lands | `testPicturesStillInICloudDrawWhenTheyLand` |
| Other pictures (page images, link card thumbnails, attachments) | Shown | Same as above | Same fix (one lookup serves every embed) | same |
| Room between the last picture and On this day | One gap | About 280pt empty: the line after the final newline repeated the picture's room above it | One gap | `testOnThisDayFoldsUnderAStillHeader` (gap under 80pt) |
| Folding On this day | Header pinned, rows fold under it | Header jumped down ~110pt and overlapped the rows mid-animation (footer kept its old height, content centred in it, then the page clamped) | Header holds still while folding and opening (sampled mid-animation), rows never cross it | same |
| On this day labels (Created this day, N years ago, weekday + year, Show more) | Same strings | Same | Same | `testLook` shots |

## Editor behaviour checklist

Each row is checked by a UI test on the simulator (synthetic vaults only).

| Behaviour | Tauri | Test | Status |
|---|---|---|---|
| A long note scrolls down and back without the page jumping, reloading or opening blank stretches, also while sync keeps reporting the note | Holds still | `EditorScrollTests.testLongNoteScrollsWithoutJumpsOrGaps` (bench/make-scroll-vault.py; findings: `feedback/2026-12-09/scroll-jump/FINDINGS.md`) | Fixed in 0.2.4 |
| `/head` then Heading 2 writes `## ` and the caret waits after it | Same | `EditorParityTests.testSlashHeadingThenTyping` | Pass |
| `/todo` finds To-do and writes `- [ ] ` | Same | `EditorParityTests.testSlashToDoAndEscapeClose` | Fixed in 0.2.4 (`todo` keyword) |
| `/meet` inserts the Meeting template, merging its properties | Same | `NotePageTests.testSlashTemplate` | Fixed in 0.2.4 (app froze in a layout loop) |
| `[[Area` offers the note; picking it closes the link, caret after `]]` | Same | `EditorParityTests.testWikiLinkPicker` | Pass |
| `#dom` offers `domain/places`; picking adds the tag and a space | Same | `EditorParityTests.testTagPicker` | Fixed in 0.2.4 (tag list loads when the note opens) |
| A URL pasted over selected words links them: `[Kore](url)` | Same | `EditorParityTests.testPasteLinkOverWords` | Pass |
| Undo after Return in a list takes back the typing, then the new item | Same | `EditorParityTests.testUndoAfterListReturn` | Fixed in 0.2.4 |
| Undo after a slash command gives back `/todo` | Same | `EditorParityTests.testUndoSlashCommand` | Fixed in 0.2.4 |
| Undo after a picked link gives back the `[[` query | Same | `EditorParityTests.testUndoPickedLink` | Fixed in 0.2.4 |
| Swipe a block to select, tap to add, Turn into, date; swipe a task right to complete | Selection via handle | `BlockTests` | Pass |
| Start with a bullet, bullet after a heading, empty notes stay empty | Same | `WritingTests` | Pass |

There is no `@` picker in the Tauri editor (only `[[` and `#`), so Native has none either.

## Deliberate Native differences


- "+" property row under the title of a note without properties.
- Smaller gap between the title and a first-line heading.
- An X post without its avatar file shows the author's initials (Tauri leaves the circle empty).
- Notes home search field keeps the magnifier icon.
- All notes keeps the Notes / Folders / Types segment (Tauri reaches folders through a chip and has no types list).
- Task rows sit in a rounded card (Tauri: full-width rows), per the design system's no full-bleed rule.
- Quotes have no side bar (house rule), and meeting rows are 44pt tall for touch (Tauri about 32px).
- Settings rows stay 44pt for the touch target (Tauri ~40pt). Settings from Chat and the sync pill still opens as a sheet over them.

## Not compared

Large text: no Tauri reference to compare against.
