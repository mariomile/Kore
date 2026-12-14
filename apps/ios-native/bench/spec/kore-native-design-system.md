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
| title | 28/34 bold | 28 bold | note subject, Daily date, chat greeting |
| headline | 17 semibold | 14 semibold | header title, sheet title, Mac page header |
| body | 17 regular | 16 regular | note prose |
| row | 16 medium | 13 regular | row title, menu item |
| control | 15 medium | 13 medium | buttons, pills, chips, segmented, row values |
| secondary | 13 regular | 12 regular | subtitles, previews; section labels = 13 medium |
| meta | 12 medium | 12 medium | dates, counts, table headers |
iPhone drops 9, 10, 11, 14, 18, 22, 30, 32. Dynamic Type scales every role together (not only body).

## 3. Space, rows, radius
- Spacing ramp only: 4 8 12 16 20 24 32. iPhone screen margin 16, card content at 20 from card edge, section label at 36 from screen edge. Mac gutter 48 left / 28 right (Tauri).
- Rows: iPhone single 44, two-line 56, note row auto min 64. Mac single 28, two-line 44, note min 44. Sheet rows are single rows (44), not 73.
- Radius: card radius2xl, row inside card radiusXl (outer minus 4 inset), pills and round buttons full. No literal radii.

## 4. Colour and state
- Accent only for: links, today, the primary button, active filter chips (accentSoft + accentSoftText), tags.
- Selected in a list or sheet = accent check glyph trailing; the row stays neutral. Remove accentSoft row fills (85 uses on iPhone).
- Pressed = surfaceActive + scale 0.97 (one ButtonStyle replacing PressScale/RowPress/CellPress/PickerRow); Mac hover = surfaceHover.
- Red only for overdue and Delete. No outlined pills or buttons (the Filter pill becomes filled surfaceHover).

## 5. Lists
- Navigation/settings rows = rows in cards on `surface`. Note lists = free rows on the app background.
- Row icon: Kore Solar glyph 20 in a 24 column, textSecondary. No grey discs (Home today has them, Settings not). Discs only for avatars and brand logos. Type icon = same Solar glyph on Mac and iPhone (emoji only if the user set one).
- Section label: 13 medium textSecondary, sentence case, count after a space in textMuted ("Folders 4", no "·"), text action trailing ("Edit").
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

## Rollout order
iPhone: tokens gen + DS components, then Notes home, folder page, sort/filter/view sheets, Settings, Tasks, note page, then the rest. Mac: tokens gen, page headers, Settings window, Insights, then the rest. Mac/iPhone stay coherent; screenshot light + dark per screen and compare with the reference page before shipping. Ship notes per build say what changed.
