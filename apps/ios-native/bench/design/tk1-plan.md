# One TextKit 1 Markdown engine for iPhone and Mac ("come Lettera")

> **Dropped 2026-12-20.** Mario: "se la tecnologia nuova è la 2 stiamo sul 2". Native stays on TextKit 2; the TextKit 1 engine was removed from the app. Kept as the record of what was tried; the bench results are in `bench/feedback/2026-12-19/`.

Decided by Mario on 2026-12-17 (card: "TextKit 1, una casella"; "facciamo come lettera").

## Lettera

Lettera is the Bear team's (Shiny Frog) native Markdown editor for the Mac, in public beta since June 2026, grown out of Panda, Bear 2's editor. Markup is hidden except on the element being edited, text is CommonMark, files are plain .md in folders. Sources: blog.bear.app/2026/06/introducing-lettera-a-native-markdown-editor-for-mac-now-in-beta, MacStories, 9to5Mac (2026-06-19).

What we copy:
1. Reveal by element: the caret's paragraph shows its syntax (muted); a card, callout, table or fence reveals as a whole.
2. The file is the truth: storage is exactly the file, no attachment characters or substitutions, so saves are byte-identical.
3. One engine, two thin hosts (UITextView, NSTextView).

Pattern reference: FSNotes (MIT) `FSNotes/LayoutManager.swift`, an NSLayoutManager subclass that is its own delegate, hides syntax in `layoutManager(_:shouldGenerateGlyphs:...)`, sets line heights in `shouldSetLineFragmentRect`, draws backgrounds in `drawBackground`. Proton (Apache 2.0): read only.

## Architecture

New shared folder `KoreNative/EditorCore/`, compiled by both apps, no UIKit or AppKit outside the shim.

| File | Role |
|---|---|
| EditorPlatform.swift | PFont, PColor, PImage, PBezierPath typealiases, current CGContext |
| EditorTheme.swift | fonts, colours, sizes; iPhone over Tokens, Mac over MacTokens |
| EditorAttributes.swift | `.koreHidden` (new) and the marker, card, images, chips, fold, link card, block, byline, title icon keys |
| MarkdownStyler.swift | moved from UI/, parametrised by EditorTheme; hides with `.koreHidden` instead of the 0.01 pt font and negative kern |
| KoreLayoutManager.swift | NSLayoutManager subclass, own delegate: `.null` glyphs for `.koreHidden`; line heights; drawBackground (cards, callouts, quote bars, fences, tables, focus dim); drawGlyphs (bullets, checkboxes, folds, chips, images, link cards, bylines); `allowsNonContiguousLayout` |
| Decorations.swift | pure rect maths of today's MarkerFragment, unit-testable |
| TextGeometry.swift | the only layout API features call (paragraph and line rects, visible range, used height, decoration hit test, invalidate display) |
| CaretRules.swift | snap out of hidden runs, caret at text height, empty last line at body height |
| ActiveLine.swift | the range whose syntax shows, and what to restyle on selection change |
| ParagraphRuler.swift | offscreen measuring (from UI/PageHeights.swift) |
| EditorEngine.swift | the `-KoreTK1 YES` flag while both engines exist; builds storage, layout manager, container |

Hosts: `NoteTextView(frame:textContainer:)` on iPhone, `NSTextView(frame:textContainer:)` on Mac. Never `usingTextLayoutManager: false` (UIKit then makes its own layout manager). Never touch `.layoutManager` on a TextKit 2 view (it switches it to TextKit 1 for good).

## Slices (the app works after each)

1. Large. Plain text, headings, bullets and tasks on TextKit 1 behind the flag. TextKit 2 suite stays green; under TextKit 1: EditorKeys, EditorIME, CaretRect, EditorContent lists and headings, NoteSave, SaveShape, EditorFuzz fixed seed, new HiddenGlyphTests (null glyphs, caret x equal both sides of a hidden run, arrows never stop inside one, byte-identical open/edit/undo). Sim: type, tick, arrow through lines, no clipped letter. Early risk checks: Writing Tools, kana IME, VoiceOver, 5,000-line scroll, undo.
2. Medium. TextGeometry seam with both backends; every TextKit 2 call site moves to it.
3. Medium. Inline syntax and text-only blocks: bold, italic, code, links, wiki links, tags, date chips, quotes, fences, tables.
4. Large. Drawn blocks: cards, callouts, folds, link cards, X bylines, title icon, images, embeds, tick spring, focus mode.
5. Medium. Chrome: keep place, outline rail, page heights, block drag and selection, scroll probe.
6. Small. Backlinks, task editor, cloud versions text views.
7. Large. Mac host on the shared engine; MacMarkdownStyler and MacMarkerFragment deleted; EngineParityTests.
8. Small. Flip the default, remove TextKit 2, the kern hacks and the 0.01 pt branches.

## Risks and early checks

- Writing Tools: TextKit 1 likely gets panel mode only. Check Rewrite in slice 1; return hidden ranges as ignored.
- IME: no restyle or snap while marked text is up. EditorIMETests plus the kana keyboard on a bullet and a heading.
- VoiceOver reads hidden `#` and `**`. Listen in slice 1; then a speech attribute or a clean accessibility value.
- 120 Hz on 5,000 lines: non-contiguous layout, sliced styling, draw only the passed glyph range, never lay out the whole note.
- Undo: styling never makes undo steps; type, tick, undo all gives the original bytes.

## Handover, 2026-12-18

`tk1-slice1.patch` beside this file is the first slice as written so far (local branch `kn-tk1` at 207fa43eb), not merged into the app: `git apply apps/ios-native/bench/design/tk1-slice1.patch` from the repo root. It has never been compiled. The engine is off unless the app starts with `-KoreTK1 YES`.

Check first: `- ` at a note's end, the caret beside hidden runs, the `processEditing` override, `setExtraLineFragmentRect`, page height and scroll on 5,000 lines, a container of width 0, the delegate signatures. With the flag on, cards, tables and images show as plain text, and tests that use `textLayoutManager!` crash. Order: `HiddenGlyphTests` (only in the patch), then the caret, IME and key suites with the flag on, then the whole suite with it off. A slice ships when it beats the current editor on keystroke p95, note open and 120 Hz scroll on the 5,000-line note.
