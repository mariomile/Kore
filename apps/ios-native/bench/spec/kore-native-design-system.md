# Kore Native design system (approved by Mario 2026-12-14 01:02 Rome, "va bene")

Visual reference with before/after mocks (light + dark): https://claude.ai/artifact/UZNoK98Hk1z1GnHvoj4yYo
HTML source + JPGs: /mnt/project-files/analisi/design-system-native-2026-12-14/
Applies to Kore Native iPhone (apps/ios-native, branch claude/project-thread-8mb9ds) and Mac (apps/macos-native, branch claude/project-thread-95ndvb). Values still come from design-system/tokens/*.css. The rule: pages use named roles and components, never raw numbers.

## 1. One token source
- Script generates a shared, UIKit/AppKit-free Swift file (e.g. `apps/ios-native/KoreNative/Design/KoreTokens.gen.swift`) from design-system/tokens/*.css: colours per theme (all themes + accents), type roles, spacing, radius ramp, motion. Commit it; CI fails when stale (like schema.gen.ts).
- `Tokens` (iPhone) and `MacTokens` become thin wrappers over it. Remove MacTokens' hand-written hex tables.
- Mac radius follows Settings > Appearance > Corners like iPhone (today fixed 8).

## 2. Type roles (iPhone / Mac)
| role | iPhone | Mac | use |
|---|---|---|---|
| title | 28/34 semibold | 28 semibold | note subject, Daily date, chat greeting |
| headline | 17 semibold | 14 semibold | header title, sheet title, Mac page header |
| body | 17 regular | 16 regular | note prose |
| row | 16 regular | 13 regular | row title, menu item (note title in a note list: medium) |
| control | 15 regular | 13 regular | buttons, pills, chips, segmented, row values (selected: medium) |
| secondary | 13 regular | 12 regular | subtitles, previews, section labels |
| meta | 12 regular | 12 regular | dates, counts, table headers |
iPhone drops 9, 10, 11, 14, 18, 22, 30, 32. Dynamic Type scales every role together (not only body).

## 3. Space, rows, radius
- Spacing ramp only: 4 8 12 16 20 24 32. Alignment columns: see section 11 (replaces the old 20/36 and Mac 48/28 numbers).
- Rows: iPhone single 44, two-line 56, note row auto min 64. Mac single 28, two-line 44, note min 44. Sheet rows are single rows (44), not 73.
- Radius: card radius2xl, row inside card radiusXl (outer minus 4 inset), pills and round buttons full. No literal radii.

## 4. Colour and state
- Accent only for: links, today, the primary button, active filter chips (accentSoft + accentSoftText), tags.
- Selected in a list or sheet = accent check glyph trailing; the row stays neutral. Remove accentSoft row fills (85 uses on iPhone).
- Pressed = surfaceActive + scale 0.97 (one ButtonStyle replacing PressScale/RowPress/CellPress/PickerRow); Mac hover = surfaceHover.
- Red only for overdue and Delete. No outlined pills or buttons (the Filter pill becomes filled surfaceHover).

## 5. Lists
- Navigation/settings rows = rows in cards on `surface`. Note lists = free rows on the app background.
- Row icon: Kore Solar glyph 20 in a 24 column, textSecondary, 12 gap to the text. No grey discs (Home today has them, Settings not). Discs only for avatars and brand logos. Type icon = same Solar glyph on Mac and iPhone (emoji only if the user set one).
- Section label: 13 regular textSecondary, sentence case, count after a space in textMuted ("Folders 4", no "·"), text action trailing ("Edit").
- No divider lines between rows (remove Divider() in lists; Mac has 18). Only table gridlines.

## 6. Components (same names iPhone + Mac, in one DS folder)
KoreCard, KoreRow (single/two-line/note, glyph, value, chevron or check), SectionLabel, KoreSegmented (track surfaceHover, raised thumb; icon-only variant; full-width variant), KorePill (default, primary = accentFill, chip), KoreIconButton (glass 44 in header/floating; surfaceHover 36 visual with 44 hit in content), KoreTextButton (accent / destructive), KoreSheet, KorePage templates.

## 7. Page templates (KorePage)
1. Tab root (Today, Notes, Tasks, Chat): no back; top = page control (search pill or month) + at most one round button. Applies tab-bar clearance automatically.
2. Collection (folder, type, base, canvas, all notes, Settings and its subpages): glass back + LEFT-aligned one-line title ("Parent / Title" + count in meta), at most 2 trailing round buttons, then controls row. Settings title moves left; Settings search becomes a header button.
3. Document (note, Daily, file pages): glass back and •••, centered muted path, big title in content. Keyboard bar replaces tab bar while typing.
4. Sheet: grabber, centered headline title, optional leading text action (Reset), trailing close X (or Done check when it stages changes), ALWAYS. Rows 44 in cards. Height fitted to content by one helper, no hand-typed `.presentationDetents([.height(N)])` (8 today).
- Tab-bar clearance is applied by the template to every scrolling page (today only 5 screens; Daily stops ~50pt early, audit B6). Screens never add it themselves.

## 8. Liquid Glass, Kore's way
- Glass only on the floating layer: tab bar, header round buttons, top search pill, toasts, menus, sheets (system glass).
- Content is never glass: cards, rows, tables, in-page segmented controls (Notes/Folders/Types becomes a plain KoreSegmented).
- Glass is neutral, no tint, except an armed state (recording). The + stays solid ink, the only primary per screen.
- Glass shapes: capsule or circle only (no rect glass with hand radii 26/28).
- Mac: sidebar and toolbar use the system material; the page stays a `surface` card like Tauri.
- Motion: new page visible at the tap, motion on top; short springs (~0.3 s, damping 0.9), transform/opacity only, interruptible. Never remove motion to fix lag.

## 9. Mac specifics
- Every collection page header: title in headline (14 semibold) + count (13 textMuted), same row and gutter as Notes/Tasks. Fix Insights/Canvases (16) and skill/file pages (24) that are collection-like; documents keep title 28.
- Insights stat cards: surfaceHover tone, radius xl, no border.
- Settings window sidebar rows = main sidebar rows (28, 13).

## 10. CI ratchet
A lint (like pnpm lint:colors) fails on `.inter(<number>`, `.font(.system(size:`, `.padding(<number>)`, `cornerRadius: <number>`, `frame(minHeight|height: <number>)`, `presentationDetents([.height(` outside the DS folder. Baseline = today's count, stored in a file; it may only go down.

## 11. Alignment (Apple HIG Layout/Toolbars/Sidebars/Sheets, measured on the mocks 2026-12-14)
Weights lightened by Mario 2026-12-14 ("peso del font un po' troppo alto"): section 2 is the new table.
iPhone, five columns on every screen (393 pt wide; read the system layout margin, never type 16):
- 16 system margin: card edge, search pill, first/last glass button, tab bar, Daily and note text (today the editor sits at 10: fix). 20 on Plus/Max widths, from the system margin.
- 32 content start inside a card (16 from the card edge, same 16 on the trailing side) and every section label. Labels align with row content, not with the card edge (iOS Settings).
- 68 text after a glyph (24 slot + 12). If one row in a card has a glyph, all rows do (e.g. "Add a property" is the last row of the properties card with a + glyph; backlink rows get the type glyph).
- 361 trailing chevron, check, value (16 inside the card). 377 last glass button, card and tab bar trailing edge.
- Header: back ‹ glass button at the margin (today margin-left -6 puts it at 10: fix). Chat composer and table pages also on the 16 margin.
- Labels with a glyph (Overdue, Today) use the same 24 slot + 12 so their text sits on 68 with the task text.
Mac:
- Sidebar: traffic lights, toolbar icons, row glyphs and section labels on one line at 16. Rows 28 = macOS medium sidebar size; follow the system sidebar icon size setting (small/medium/large).
- Page content at 32 from both page edges (title, filters, row text, labels). Row hover pill extends 8 past the text (starts at 24) so text never moves.
- Right rail: content 12 inside the tone; labels align with row glyphs. Label glyph 15 + 8 gap = row glyph + gap.
- Note text in a readable column (Tauri max width), centred in wide windows.
- Deliberate deviation: Apple tints sidebar icons with the accent by default; Kore keeps them textSecondary (one accent rule).
Concentric corners: inner radius = outer radius minus inset. Card 16 / inset 4 / pressed row 12; tab bar 30 / 4 / pill 26; Mac tone 12 / 4 / row 8. Sheets inset 8 use the system concentric shape (ConcentricRectangle on iOS 26), no literal. Corner controls in a sheet sit with their centre on the corner's centre: 44 circle at 22 from the edges (today 14).
Type chips (type column, note rows): neutral surfaceHover + textSecondary, never accentSoft.
Chat empty state: Kore mark as the transparent asset (inverted in light like apps/desktop app-boot-screen), no white tile or border.
Round 2 screens (approved 2026-12-14 with the fixes above): Mac All notes, note + rail, Daily + calendar rail, Tasks (one-line header, date chips), Insights, Settings window (fits content); iPhone Daily, Tasks, note, All notes, type page, chat. Page: https://claude.ai/artifact/UZNoK98Hk1z1GnHvoj4yYo
Mac right rail: closes by itself when nothing is selected on Tasks and Insights (and any page whose rail would only show the empty state); reopens on selection or with the toolbar button. Taken as approved by Mario's "va bene tutto" 2026-12-14 01:14 Rome.

## Rollout order
iPhone: tokens gen + DS components, then Notes home, folder page, sort/filter/view sheets, Settings, Tasks, note page, then the rest. Mac: tokens gen, page headers, Settings window, Insights, then the rest. Mac/iPhone stay coherent; screenshot light + dark per screen and compare with the reference page before shipping. Ship notes per build say what changed.
