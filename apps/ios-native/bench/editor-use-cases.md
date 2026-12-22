# Kore Native editor: use-case and edge-case matrix

Rows: 484 · covered: 354 · fixed: 114 · manual: 12 · decision: 4 · untested: 0

Per area: CAR 53, SEL 26, RET 45, BSP 26, TAB 16, LST 17, TYP 13, MD 21, SYN 29, PST 29, UND 26, PCK 38, IME 20, KBD 27, BLK 21, CON 17, SHP 19, TXT 14, LIF 11, AGT 8

## Root causes fixed (batch 2, 0.3.6)

- Find counted and selected matches inside hidden syntax (the stars of bold away from the caret). Kore now runs its own find over the visible text, and closing find puts the caret back.
- Replace All in find was not one undo step.
- Typing was lost when the app went to the background or the keyboard closed within 400 ms of the last key. Both now save at once.
- Each Return in a plain paragraph is its own undo step (one Undo used to take back a whole burst).
- A selection's moving edge could stop inside a hidden list marker. Shift-arrows now step over it.
- Copy from inside a hidden `**` carried half a marker.
- Bold over a whole heading line wrote `**## Title**`.
- Escape collapses a selection. Shift-Return is a line break inside a list item.
- A folded heading section unfolded only the caret's line.
- Rotation or a resized window left the caret line off screen.
- A double tap on a wiki link opened it instead of selecting the word.
- Block selection: Delete after Turn into hit the wrong blocks, and deleting the last block left an empty line.
- Block drag: no auto-scroll at the screen edge, and an item dropped among another item's children did not nest.
- Link picker: chips appeared while a word was still being composed, there was no "New note" chip for a name with no match, and the link command inside an existing link nested a second link.
- Genmoji are declined (the text view does not accept adaptive image glyphs), so a note stays plain Markdown.
- Opening a 5,000-line note took about 420 ms in the simulator, now about 265 ms: patterns run only on lines that hold their mark.
- A selection wholly inside a hidden list marker crashed the editor (found by the fuzz test, seed 118802).

## Root causes fixed (batch 1, 0.3.5)

- The styler kept the caret's old position during an edit, so the caret line was styled as away from the caret: a 0.01 pt caret after deleting back to "> " or a list command.
- A block's cached range grew when typing right at its end, so the line under the properties was folded into them.
- Moving the caret between the empty last line and the line above skipped the restyle (both clamped to the same line).
- The caret could rest inside a numbered item's collapsed indent.
- A file change or an autosave arriving while a word was still being composed (Japanese, Chinese, dictation) broke the composition or saved half a word. Both now wait for the commit.
- A command that leaves the selection where it was (tick a task, make an item a heading) never told the styler where the caret was, so its line stayed styled as away from it. The styler now follows the real selection after every change.
- UIKit's own Undo puts text back through the editor delegate, and Return or Backspace rules ran on it: undo wrote "- " twice.
- Backspace, Return and Tab rules for markers, quotes, numbered lists, code fences, tables and the properties block (renumbering, outdent before removing a marker, fences never joined).
- Saving: a failed save now retries on the next edit; a file opened and closed without edits is never rewritten; Windows line endings (CRLF) are kept.
- Paste: lines pasted into a list become items with its indent; a Kore copy pastes its Markdown; code blocks get plain text; web tables become Markdown tables; pre blocks become fenced code.
- Syntax: link addresses with balanced parentheses, bold inside a link label, italic right after bold, escaped stars.
- Pickers: Return while the link picker offers notes picks the first; two notes with the same name link with their folder.

## Purpose

Every behavior of the native iPhone editor (`apps/ios-native/KoreNative/UI/NoteEditor.swift`, `MarkdownStyler.swift`, `NoteChrome.swift`, `EditorUndo.swift`, `BlockDrag.swift`, `HoldLink.swift`, `FormatBar`, `DayDrop`, `AgentInkMarks.swift`) set against the spec, the Tauri editor (`apps/desktop/src/editor/`, its tests, `docs/contributing/editor-architecture.md`, and Meowdown, the engine under it). One row per case, each edge case its own row. Craft is the UX reference where Tauri is silent.

## How to use and update it

- A row is done when a test named in its Test column passes. Add the test, put its name (`Class.testName`) in Test, set Status to `covered`. Never mark a row `covered` without a test that fails when the behavior breaks.
- `untested` means no test exists yet (Test is `todo`). `fixed` means a bug was found, fixed and has a regression test. `covered` means a test exists. Update the summary line at the top in the same commit (count rows by Status).
- Tests live in `apps/ios-native/KoreNativeUITests/` (ui) and `apps/ios-native/KoreNativeTests/` (unit). Unit rows are written as starting text plus action, so they can be driven through a real hosted editor: `|` is the caret, `[..]` is a selection, `\n` a newline, `\t` a tab. Example: `- a|` + Return -> `- a\n- |`. In table rows the pipe is escaped as `\|` inside code spans; read it as a plain `|`.
- Kore Markdown conventions used in cases: tab indentation for nested lists (the note's own unit wins, `indentUnit`), `- [ ] ` and `- [x] ` tasks, `+ [ ] ` recurring tasks, `1. ` numbered, `> [!kind] Title` callouts, ` ^id` block ids, `[[Note|alias]]` wikilinks.

## Legend

- Test kind: `unit` = text model or coordinator harness driving a real hosted editor (assert text and caret); `ui` = XCUITest gesture, caret frame or screenshot.
- Status: `untested`, `covered`, `fixed`, `manual`, `decision`.
- `manual`: cannot be automated on the simulator; Test says why.
- `decision`: the behavior is a deliberate choice or not pinned yet; Test holds the decision.
- Spec refs in Expected: `MW` = `apps/desktop/node_modules/@meowdown/core/dist/index.js` (the Tauri editor engine: lists, headings, keymaps, `EDITOR_KEY_BINDINGS`); `KB` = `apps/desktop/src/editor/keymap.ts`; `NS` = `note-session.test.ts`; `RT` = `roundtrip.ts` and `roundtrip.test.ts`; `BM` = `block-move.test.ts`; `HF` = `heading-fold-plugin.test.ts`; `DC` = `date-chips.test.tsx`; `IT` = `inline-title-plugin.test.ts`; `ARCH` = `docs/contributing/editor-architecture.md`; native files are cited as `File.swift:line`.
- **CONFLICT** in an Expected cell: Tauri and native differ today. The Tauri side is the spec; the row stays `untested` until the native side is fixed and tested.
- **Pin**: the Tauri behavior comes from reading Meowdown, not from a Tauri test in this repo. Confirm it in the running Tauri app before writing the assertion.

## CAR: Caret

Where the caret sits and how it draws. Starting text uses `|` for the caret. "Full caret" means a body-height bar at the keyline of its line, never a dot or a clipped sliver (CaretTests reads the `editor-caret` frame).

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| CAR-01 | Tap the empty last line under a list: `## Meetings\n- 10:00 A\n- B\n\|` | Full caret (height >= 17pt) at x=16 (paragraph keyline), not a 2pt dot at the far left (bench/feedback/2026-12-10/native-034-caret-clipped-empty-line.png). Typing attributes reset to the base on the empty last line (NoteEditor.swift textViewDidChangeSelection). | ui | `CaretTests.testCaretOnATrailingBlankLineUnderAList` | fixed |
| CAR-02 | Empty last line directly after a list (no blank line) | Same as above: the caret is on the empty line TextKit adds after the final newline | ui | `CaretTests.testCaretOnTheEmptyLastLineUnderAList` | covered |
| CAR-03 | Empty last line after a task `- [ ] Call Ada\n\|` | Full caret at the keyline, plain-text look (the task's indent and checkbox do not carry over) | ui | `CaretTests.testCaretOnTheEmptyLastLineAfterOtherBlocks` | covered |
| CAR-04 | Empty last line after a heading `## Meetings\n\|` | Full caret at the keyline, body size (not heading size) | ui | `CaretTests.testCaretOnTheEmptyLastLineAfterOtherBlocks` | covered |
| CAR-05 | Empty last line after a quote `> A thought\n\|` | Full caret at the keyline, no quote bar or indent | ui | `CaretTests.testCaretOnTheEmptyLastLineAfterOtherBlocks` | covered |
| CAR-06 | Empty last line after a callout `> [!note] Title\n> body\n\|` | Full caret at the keyline, body style, callout card does not extend over it (callout-plugin.test.ts) | ui | `EditorUIRowsATests.testCAR06_emptyLastLineAfterACallout` | covered |
| CAR-07 | Empty last line after a closed code fence ```` ```\ncode\n```\n\| ```` | Full caret at the keyline in body font, not monospace (typing attributes reset) | ui | `EditorUIRowsATests.testCAR07_emptyLastLineAfterAClosedFence` | covered |
| CAR-08 | Empty last line after a table `\| a \| b \|\n\|---\|---\|\n\| 1 \| 2 \|\n\|` | Full caret at the keyline, below the table, not inside a cell | ui | `EditorUIRowsATests.testCAR08_emptyLastLineAfterATable` | covered |
| CAR-09 | Empty last line after an embedded note `![[Other]]\n\|` | Full caret at the keyline below the embed card; the card does not cover it | ui | `EditorUIRowsATests.testCAR09_emptyLastLineAfterAnEmbed` | covered |
| CAR-10 | Empty last line after a link card (a bare URL on its own line, drawn as a card) | Full caret below the card, at the keyline | ui | `EditorUIRowsATests.testCAR10_emptyLastLineAfterALinkCard` | covered |
| CAR-11 | Empty last line after an image `![](assets/a.png)\n\|` | Full caret below the picture | ui | `EditorUIRowsATests.testCAR11_emptyLastLineAfterAnImage` | covered |
| CAR-12 | Empty last line after frontmatter only `---\ntags: [a]\n---\n\|` | Full caret at the keyline, below the properties; the first body line is plain text | ui | `EditorUIRowsATests.testCAR12_emptyLastLineAfterFrontmatterOnly` | covered |
| CAR-13 | Empty document, caret in an empty note (start-with-bullet off) | Caret at offset 0, full height, placeholder visible; typing replaces the placeholder (Tauri definePlaceholder) | ui | `WritingTests.testUntouchedStaysEmpty` | covered |
| CAR-14 | Empty document with start-with-bullet on: `\|- ` seed | Caret waits after the hidden `- ` marker; an untouched seed is never written to disk (DB default-bullet.ts, note-session.test.ts 'a touched seed bullet writes nothing') | ui | `WritingTests.testStartWithBullet` | covered |
| CAR-15 | First line of the note, `\|Title` | Caret at 0, no hidden marker captures it; Backspace does nothing, no crash | unit | `EditorKeysTests.testCaret` | covered |
| CAR-16 | Last line without a trailing newline `last\|` | Caret at end draws full height at the end of the glyphs, not past the line | ui | `EditorUIRowsATests.testCAR16_lastLineWithoutATrailingNewline` | covered |
| CAR-16a | Empty quote line, caret after the marker: `> \|` | Full-height caret (>= 0.9 body line) at or right of the keyline, never a 0.01 pt sliver | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | covered |
| CAR-16b | Caret before an empty quote marker: `\|> ` | Full-height caret inside the container | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | covered |
| CAR-16c | Empty heading `### \|` | Full-height caret, syntax of the caret line shown | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | fixed |
| CAR-16d | Empty task `- [ ] \|` | Full-height caret beside the checkbox | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | covered |
| CAR-16e | Empty bullet `- \|` | Full-height caret after the hidden marker | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | covered |
| CAR-16f | Empty numbered item `1. \|` | Full-height caret after the number | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | covered |
| CAR-16g | Empty quote under a paragraph `a\n> \|` | Full-height caret on the second line | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | covered |
| CAR-16h | Empty heading followed by a tab `### \t\|` | Full-height caret after the tab | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | fixed |
| CAR-16i | Unclosed bold marker only `**\|` | Full-height caret after the stars | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | covered |
| CAR-16j | Pasted stars glued to a list marker `**pasted\|- x` | Full-height caret, the marker is not collapsed under it | unit | `CaretRectTests.testCaretOnSyntaxOnlyLines` | covered |
| CAR-16k | Three Backspaces from `### #> \|` back to a marker-only line | The marker the caret stands after stays shown: full-height caret | unit | `CaretRectTests.testCaretAfterDeletingBackToASyntaxOnlyLine` | fixed |
| CAR-16l | Backspace from `> a\|` to `> \|` | Full-height caret (the styler used the caret's old position, so the line was styled as away from the caret) | unit | `CaretRectTests.testCaretAfterDeletingBackToASyntaxOnlyLine` | fixed |
| CAR-16m | Backspace from `- [ ] a\|` to `- [ ] \|` | Full-height caret beside the checkbox | unit | `CaretRectTests.testCaretAfterDeletingBackToASyntaxOnlyLine` | covered |
| CAR-16n | Backspace from `## x\|` to `## \|` | Full-height caret at heading syntax | unit | `CaretRectTests.testCaretAfterDeletingBackToASyntaxOnlyLine` | fixed |
| CAR-16o | Numbered-list command on the first line under the properties (caret on `Body after frontmatter`) | Full-height caret; the line under the properties stays a body line (a block's cached range grew when typing at its end and folded the line into the properties) | unit | `CaretRectTests.testCaretAfterAListCommandUnderTheProperties` | fixed |
| CAR-16p | Bullet-list command on the first line under the properties | Same as CAR-16o | unit | `CaretRectTests.testCaretAfterAListCommandUnderTheProperties` | fixed |
| CAR-16q | Checklist command on the first line under the properties | Same as CAR-16o | unit | `CaretRectTests.testCaretAfterAListCommandUnderTheProperties` | fixed |
| CAR-16r | Heading command on an empty task `- [ ] \|\n` | Full-height caret on the empty heading line | unit | `CaretRectTests.testCaretAfterAListCommandUnderTheProperties` | fixed |
| CAR-16s | Empty heading directly above the empty last line (caret on the heading) | Full-height caret on the heading line, restyled when the caret moves between the empty last line and the line above (both clamped to the same line before) | unit | `CaretRectTests.testCaretBesideTheEmptyLastLine` | fixed |
| CAR-16t | Blank first line, caret moved back to offset 0: select `x`, type Return, caret 0 | Full-height caret on the blank first line | unit | `CaretRectTests.testCaretBesideTheEmptyLastLine` | fixed |
| CAR-16u | Caret tapped into a numbered item's collapsed indent `- a\n  1. d` at offset 5 | The caret moves to offset 6, past the indent, and is full height; it never rests inside the collapsed indent | unit | `CaretRectTests.testCaretBesideTheEmptyLastLine` | fixed |
| CAR-16v | Toggle done with the caret inside a bold run `- [ ] t**b*\|*e` | Full caret; the caret line stays revealed (the styler follows the real selection after every change) | unit | `CaretRectTests.testCaretAfterACommandThatLeavesTheSelectionInPlace` | fixed |
| CAR-16w | Heading 2 on an empty numbered item `1. \|\n` | Full caret on the new empty heading | unit | `CaretRectTests.testCaretAfterACommandThatLeavesTheSelectionInPlace` | fixed |
| CAR-16x | Heading 1 on an empty bullet below another line `1. [[pas\n- \|\n` | Full caret on the new empty heading | unit | `CaretRectTests.testCaretAfterACommandThatLeavesTheSelectionInPlace` | fixed |
| CAR-17 | A line made only of hidden syntax: `- \|` (empty bullet) | Caret rests after the hidden marker at the keyline plus the marker column, body-height bar (MarkdownStyler collapseMarker) | ui | `EditorUIRowsATests.testCAR17_emptyBulletCaretAfterTheHiddenMarker` | covered |
| CAR-18 | A line made only of hidden syntax: `- [ ] \|` (empty task) | Caret after the hidden marker, beside the drawn checkbox, full height | ui | `EditorUIRowsATests.testCAR18_emptyTaskCaretBesideTheCheckbox` | covered |
| CAR-19 | A line made only of hidden syntax: `## \|` (empty heading) | Caret at heading size on the caret line (syntax revealed, muted) | ui | `EditorUIRowsATests.testCAR19_emptyHeadingCaretAtHeadingSizeWithSyntaxRevealed` | covered |
| CAR-20 | Caret placed inside a hidden list marker by a tap or arrow: `\|- a` | Moves to the end of the marker (`- \|a`); never rests inside it (NoteEditor.swift textViewDidChangeSelection) | unit | `EditorKeysTests.testCaret` | covered |
| CAR-21 | Caret entering a `**bold**` run from outside with Right arrow: `a \|**b** c` | Syntax of the caret line is revealed, so each of the 2 hidden stars is a caret stop; no stop is invisible. Tauri hides marks but snaps the caret off hidden runs (MW defineHiddenRunCaret createSnapPlugin) | unit | `EditorKeysTests.testCAR21_caretStopsInRevealedStars` | covered |
| CAR-22 | Caret on a long wrapped line, 10 visual lines | Caret rect follows the visual line of the offset, including at soft-wrap boundaries (upstream vs downstream affinity) | ui | `EditorUIRowsATests.testCAR22_caretFollowsTheVisualLineOnAWrappedParagraph` | covered |
| CAR-23 | Caret at a soft-wrap boundary, Right then Left | Returns to the same visual position, no jump to the previous line | ui | `EditorUIRowsATests.testCAR23_rightThenLeftAtASoftWrapBoundary` | covered |
| CAR-24 | Caret in an RTL paragraph `مرحبا\|` | Bar is at the visual left end of the typed glyphs (logical end), moves Left when typing; keyline mirrors to the right edge | ui | `EditorUIRowsATests.testCAR24_caretInAnRTLParagraph` | covered |
| CAR-25 | Caret in mixed LTR/RTL text `abc مرحبا\|def` | Caret follows bidi order; Left from the end crosses the run boundary without a skipped stop | ui | UIKit's own Left arrow skips an RTL run at a bidi boundary; Kore has no override; tracked by an expected failure in `EditorUIRowsATests.testCAR25_caretInMixedBidiText` | decision |
| CAR-26 | Caret after an emoji `a😀\|b` | Caret sits after the full grapheme; Left moves to before the emoji in one step | unit | `EditorKeysTests.testCaret` | covered |
| CAR-27 | Caret after a ZWJ sequence `👨‍👩‍👧\|` | One grapheme: Left moves over all 8 UTF-16 units at once; Backspace deletes the whole family | unit | `EditorKeysTests.testCaret` | covered |
| CAR-28 | Caret smooth glide (smooth caret on) crossing from a heading to a body line | The gliding caret ends at the target frame within one animation, never stuck at an old line (SmoothCaret.swift) | ui | `EditorUIRowsATests.testCAR28_smoothCaretEndsAtTheTargetFrame` | covered |
| CAR-29 | Caret after the keyboard hides and returns | Caret restored at the previous offset; the page does not scroll to the top | ui | `EditorUIRowsATests.testCAR29_caretAndScrollSurviveTheKeyboardHidingAndReturning` | covered |
| CAR-32 | Caret on an empty bullet, then on the empty line below it, while lines above grow; smooth caret on and off | Exactly one caret shows, on the line where typing goes; UIKit's own never draws beside the gliding one | ui | `EditorUIRowsATests.testCAR32_oneCaretShowsWhereTheWordsAre` | covered |

## SEL: Selection, gestures and hardware navigation

Taps, double and triple taps, long press and loupe, handles, hardware arrows. `[..]` marks the selection.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| SEL-01 | Single tap in the middle of a word | Caret placed at the tap, no selection, keyboard shows. iOS puts a tapped caret at the nearer edge of the word, as Notes does | ui | `EditorGestureATests.testSEL01_singleTapInTheMiddleOfAWordPlacesTheCaret` | covered |
| SEL-02 | Double tap on a word `a [word] b` | Selects the word; the format bar swaps to the format tools (FormatTests.selectBeta) | ui | `FormatTests.testTheBarFormatsTheSelection` | covered |
| SEL-03 | Double tap on a word inside `**bold**` | Selects the word only, not the stars; stars stay out of the range (Tauri selects the text of the mark) | ui | `EditorGestureATests.testSEL03_doubleTapOnAWordInsideBoldSelectsTheWordOnly` | covered |
| SEL-04 | Double tap on a `[[Wiki Link]]` | Selects the word under the finger; link text is not opened on double tap (single tap opens it, Tauri defineWikilinkClickHandler) | ui | `EditorGestureATests.testSEL04_doubleTapOnAWikiLinkSelectsTheWordAndDoesNotOpenIt`, `EditorUIRowsATests.testSEL04_theLinksTwoTapsNeverWaitForEachOther` | fixed |
| SEL-05 | Triple tap on a paragraph | Selects the whole paragraph; the range never starts inside a hidden list marker or ends mid-grapheme | ui | `EditorGestureATests.testSEL05_tripleTapOnAParagraphSelectsTheWholeParagraph` | covered |
| SEL-06 | Triple tap on a list item `- a long item` | Selects the item text; the marker may be included in the range but the bar offers format tools | ui | `EditorGestureATests.testSEL06_tripleTapOnAListItemSelectsTheItemAndOffersFormatTools` | covered |
| SEL-07 | Triple tap on a heading | Selects the heading line; Bold over the whole line writes `## **Title**`. The line's own syntax (`## `, `- `, `> `) always stays outside inline marks | ui | `EditorUIRowsATests.testSEL07_boldOverAWholeHeadingLine`, `EditorGestureATests.testSEL07_boldOnATripleTappedHeadingNeverWritesStarsBeforeTheHashes` | fixed |
| SEL-08 | Long press on a word | While typing, the loupe magnifies and release places the caret or selects. While reading, the block lifts: still, its menu opens (BlockHoldMenu); moved, it drags (BlockDrag) | ui | `GesturesTests.testHoldAndMoveDragsWithoutTheMenu` | covered |
| SEL-09 | Long press on a word while reading, then its Link row | The lens opens on the word; see BLK-13 | ui | `HoldLinkTests.testTheMenusLinkRowLinksTheHeldWord` | covered |
| SEL-10 | Long press on the empty last line | Caret placed, edit menu offers Paste (when the pasteboard has content), no crash on a zero-length range | ui | `EditorGestureATests.testSEL10_longPressOnTheEmptyLastLineOffersPaste` | covered |
| SEL-11 | Drag the start handle across a hidden `**` | Selection edge may land inside hidden syntax; copy and the format bar still produce valid Markdown (no half star) | ui | `EditorUIRowsATests.testSEL11_selectionStartingInsideHiddenStars` | fixed |
| SEL-12 | Drag the end handle past the last character | Clamps to the text length; the trailing newline is selectable but never makes the bar write outside the document | ui | `EditorUIRowsATests.testSEL12_selectionPastTheLastCharacterStaysInTheDocument` | covered |
| SEL-13 | Select across two paragraphs `[a\nb]` then type `x` | Replaces both with `x`; blank line count preserved around | unit | `EditorKeysTests.testSelection` | covered |
| SEL-14 | Select across a list item boundary `- [a\n- b]` then type `x` | Result `- x`; the second marker is removed with the selection (no orphan `- `) | unit | `EditorKeysTests.testSelection` | covered |
| SEL-15 | Select spanning hidden syntax `a [**b** c] d` then Bold | Toggles to `a **b** c d`-equivalent: removes only when fully covered, else adds, never nests broken stars (InlineFormatTests.testUnwrapsWhenTheMarksAreAlreadyThere) | unit | `InlineFormatTests.testUnwrapsWhenTheMarksAreAlreadyThere` | covered |
| SEL-16 | Select spanning a card (bare URL line) `[text\nhttps://x.io\ntext]` then Delete | Removes the three lines as text; the card is the line's Markdown, no residue | unit | `EditorKeysTests.testSelection` | covered |
| SEL-17 | Select spanning an embed `[a\n![[Other]]\nb]` then copy | Clipboard holds the raw Markdown `a\n![[Other]]\nb`; pasting restores the embed | unit | `EditorKeysTests.testSEL17_copyAcrossAnEmbed` | covered |
| SEL-18 | Select all (Cmd-A) in a 5,000-line note | Selection covers the text without a hang; handles settle under 500 ms | ui | `EditorUIRowsATests.testSEL18_selectAllInAFiveThousandLineNote` | covered |
| SEL-19 | Select all then type `x` | Whole note becomes `x`; frontmatter handling: the editor owns the frontmatter text here (Tauri never sees it, note-session-frontmatter.ts), so select-all must not eat the properties silently | unit | `EditorKeysTests.testSEL19_selectAllKeepsTheProperties` | covered |
| SEL-20 | Shift-Right from a caret at a line end | Extends over the newline onto the next line start; the hidden list marker of the next line is not a stop | ui | `EditorUIRowsATests.testSEL20_shiftRightFromALineEndSkipsTheNextMarker`, `EditorUIRowsATests.testSEL20b_aSelectionInsideAHiddenMarkerIsLeftAlone` | fixed |
| SEL-21 | Shift-Down in a list | Extends by one visual line; never ends inside a hidden marker (selection snaps outside) | ui | `EditorUIRowsATests.testSEL21_shiftDownInAListNeverEndsInsideAMarker` | covered |
| SEL-22 | Cmd-Up and Cmd-Down (hardware) | Caret to document start and end, as Tauri Meta-ArrowUp and Meta-ArrowDown (KB keymap.ts) | ui | XCUITest Command keys do not reach the editor | manual |
| SEL-23 | Option-Left and Option-Right word jumps across `[[Link]]` and `#tag` | Jump by word; caret does not stop inside `[[` or `]]` runs more than once | ui | `EditorUIRowsATests.testSEL23_optionArrowWordJumpsAcrossALinkAndATag` | covered |
| SEL-24 | Escape with a selection | Collapses the selection (Tauri Escape: collapse, KB), and closes an open overlay first (NoteChrome.swift escapePressed) | ui | `EditorUIRowsATests.testSEL24_escapeCollapsesTheSelection` | fixed |
| SEL-25 | Tap on a checkbox of a task | Toggles `[ ]` and `[x]`, caret does not move into the line, one undo step (NoteEditor.swift tapped) | ui | `EditorUIRowsATests.testSEL25_tapOnACheckboxTogglesIt` | covered |
| SEL-26 | Tap on a link `[t](https://x.io)` | Opens the link; a tap on the surrounding text places the caret | ui | `EditorGestureATests.testSEL26_tapOnTextAroundALinkPlacesTheCaret`, `EditorGestureATests.testSEL26_tapOnALinkLabelOpensIt` | covered |
| SEL-30 | Double tap on a word with the keyboard down | Selects that word, never the note's last one: the tap is found where the finger was as the note takes the keyboard | ui | `EditorUIRowsATests.testSEL30_aTapIsFoundWhereItWasAsTheNoteTakesTheKeyboard` | covered |

## RET: Return in every block type

Return (and Shift-Return) at the start, inside and end of each block, empty and not. Spec: Meowdown lists and keymaps in the Tauri editor (MW = apps/desktop/node_modules/@meowdown/core/dist/index.js), Craft where Tauri is silent.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| RET-01 | Paragraph end `abc\|` + Return | `abc\n\|` (new paragraph; the file keeps one newline, no blank line unless typed twice). Tauri splits the paragraph | unit | `EditorKeysTests.testReturn` | covered |
| RET-02 | Paragraph middle `ab\|c` + Return | `ab\n\|c` | unit | `EditorKeysTests.testReturn` | covered |
| RET-03 | Paragraph start `\|abc` + Return | `\n\|abc` | unit | `EditorKeysTests.testReturn` | covered |
| RET-04 | Empty paragraph `\|` + Return | `\n\|` | unit | `EditorKeysTests.testReturn` | covered |
| RET-05 | Bullet end `- a\|` + Return | `- a\n- \|` (MW list split; NoteEditor continueList) | unit | `PageTests.testReturnOnBullet`, `EditorKeysTests.testReturn` | covered |
| RET-06 | Bullet middle `- a\|b` + Return | `- a\n- \|b` | unit | `EditorKeysTests.testReturn` | covered |
| RET-07 | Bullet start `- \|a` + Return | Tauri inserts an empty item above and keeps the caret on `a`: `- \n- \|a`. Native now matches. | unit | `EditorKeysTests.testReturn` | fixed |
| RET-08 | Empty top-level bullet `- \|` + Return | Exits the list: `\|` (marker removed, paragraph). Tauri lifts the empty item out | unit | `EditorKeysTests.testReturn` | covered |
| RET-09 | Empty nested bullet `- a\n\t- \|` + Return | Goes up a level: `- a\n- \|` (shiftIndent -1, as Tauri) | unit | `EditorKeysTests.testReturn` | covered |
| RET-10 | Bullet with `*` marker `* a\|` + Return | `* a\n* \|` keeps the author's marker | unit | `EditorKeysTests.testReturn` | covered |
| RET-11 | Bullet with `+` marker `+ a\|` + Return | `+ a\n+ \|` | unit | `EditorKeysTests.testReturn` | covered |
| RET-12 | Task end `- [ ] a\|` + Return | `- [ ] a\n- [ ] \|` always unchecked | unit | `EditorKeysTests.testReturn` | covered |
| RET-13 | Done task end `- [x] a\|` + Return | `- [x] a\n- [ ] \|` the new item is unchecked | unit | `EditorKeysTests.testReturn` | covered |
| RET-14 | Empty task `- [ ] \|` + Return | Exits the list: `\|` | unit | `EditorKeysTests.testReturn` | covered |
| RET-15 | Empty nested task `- [ ] a\n\t- [ ] \|` + Return | `- [ ] a\n- [ ] \|` | unit | `EditorKeysTests.testReturn` | covered |
| RET-16 | Recurring task `+ [ ] a\|` + Return | `+ [ ] a\n+ [ ] \|` (continues as a recurring task, NoteEditor.swift:1452) | unit | `EditorKeysTests.testReturn` | covered |
| RET-17 | Numbered end `1. a\|` + Return | `1. a\n2. \|` | unit | `EditorKeysTests.testReturn` | covered |
| RET-18 | Numbered middle of a run `1. a\|\n2. b` + Return | `1. a\n2. \|\n3. b`: Tauri numbers the list by position. Native now matches. | unit | `EditorKeysTests.testReturn` | fixed |
| RET-19 | Numbered start `1. \|a` + Return | `1. \n2. \|a` (the item splits, text moves down), numbers stay sequential | unit | `EditorKeysTests.testReturn` | fixed |
| RET-20 | Empty numbered item `1. a\n2. \|` + Return | Exits the list: `1. a\n\|` | unit | `EditorKeysTests.testReturn` | covered |
| RET-21 | Empty nested numbered item `1. a\n\t1. \|` + Return | Goes up a level: `1. a\n2. \|` | unit | `EditorKeysTests.testReturn` | fixed |
| RET-22 | Numbered with `)` marker `1) a\|` + Return | Not a Kore list (Markdown allows it, Kore writes `.`): plain newline `1) a\n\|`; round trip keeps the bytes | unit | `EditorKeysTests.testReturn` | covered |
| RET-23 | Heading end `## Plan\|` + Return, bullet-after-heading on | `## Plan\n- \|` (MW defineBulletAfterHeading, same pref) | unit | `WritingTests.testBulletAfterHeading`, `EditorKeysTests.testReturn` | covered |
| RET-24 | Heading end `## Plan\|` + Return, bullet-after-heading off | `## Plan\n\|` plain paragraph | unit | `EditorKeysTests.testRET24_headingWithoutBullet` | covered |
| RET-25 | Heading middle `## Pl\|an` + Return | `## Pl\n\|an` second half is a plain paragraph (Tauri splits the heading, the new block is a paragraph), no bullet | unit | `EditorKeysTests.testReturn` | covered |
| RET-26 | Heading start `## \|Plan` + Return | Tauri splits the heading at the caret: an empty heading above, the text below as a paragraph. Pin in the running Tauri app, then assert the native text equals it. Native today: a plain newline after the revealed prefix, giving `## \n\|Plan` | unit | `EditorKeysTests.testReturn` | covered |
| RET-27 | Empty heading `## \|` + Return | Pin the Tauri result (heading turns into an empty paragraph). Native today: plain newline, `## \n\|` | unit | `EditorKeysTests.testReturn` | fixed |
| RET-28 | Heading 1 to 6 end, each level | Same as the H2 row for `#` through `######`; 7 hashes is a paragraph and gets no bullet | unit | `EditorKeysTests.testReturn` | covered |
| RET-29 | Quote end `> a\|` + Return | `> a\n> \|` (Tauri blockquote continues in the quote). Native now matches. | unit | `EditorKeysTests.testReturn` | fixed |
| RET-30 | Empty quote line `> \|` + Return | Exits the quote: `\|` | unit | `EditorKeysTests.testReturn` | fixed |
| RET-31 | Callout title end `> [!note] Title\|` + Return | New line inside the callout: `> [!note] Title\n> \|` (callout-plugin.ts) | unit | `EditorKeysTests.testReturn` | fixed |
| RET-32 | Callout body empty `> [!note]\n> \|` + Return | Exits the callout to a plain paragraph | unit | `EditorKeysTests.testReturn` | fixed |
| RET-33 | Code fence open line ```` ```swift\| ```` + Return | Newline inside the fence body, caret on an empty code line, fence stays open | unit | `EditorKeysTests.testReturn` | covered |
| RET-34 | Inside a code fence `let a = 1\|` + Return | Plain newline, no list/indent continuation, no bullet; markers like `- ` in code never continue | unit | `EditorKeysTests.testReturn` | fixed |
| RET-35 | Three Returns at the end of a code block | The third leaves it: the two empty lines go, caret below the closing fence, as Tauri | unit | `EditorKeysTests.testTyping` | fixed |
| RET-36 | Closing fence line ```` ``` ```` + Return | New paragraph below the fence | unit | `EditorKeysTests.testReturn` | covered |
| RET-37 | Table row `\| a \| b \|` + Return at the end | Tauri: table is a node, Return does not split the row (GFM, gfm-table.test.tsx). Native: plain newline would break the table. Pin and fix | unit | `EditorKeysTests.testRET37_returnInATableRow` | fixed |
| RET-38 | Frontmatter line `tags: [a]\|` + Return | Plain newline inside the properties block; the fence stays closed; note remains valid frontmatter | unit | `EditorKeysTests.testRET38_frontmatterLine` | covered |
| RET-39 | Line after the closing `---` of frontmatter, Return | Plain paragraph behaviour; frontmatter bytes untouched | unit | `EditorKeysTests.testRET39_afterFrontmatter` | covered |
| RET-40 | Divider line `---\|` + Return | New paragraph below the rule | unit | `EditorKeysTests.testReturn` | covered |
| RET-41 | Shift-Return in a bullet `- a\|` | Shift-Return inside a list item inserts a line break indented to the item's text, so it stays the same item | ui | `EditorUIRowsATests.testRET41_shiftReturnInABulletIsASoftBreak` | fixed |
| RET-42 | Return with a selection in a bullet `- [a]b` | The selection is deleted first, then the item splits: `- \n- \|b` | unit | `EditorKeysTests.testReturn` | fixed |
| RET-43 | Return at the very end of the document `- a\|` (no trailing newline) | New item added; the file now ends with `- ` hidden marker and saves as `- a\n` when the new item stays empty (unseeded rule) | unit | `EditorKeysTests.testRET43_returnAtTheEndOfTheDocument` | fixed |
| RET-44 | Return at the end of a long bullet with the keyboard up | New bullet shows above the keyboard, caret visible, never under it | ui | `PageTests.testReturnOnBullet` | covered |
| RET-45 | Return spam: 30 Returns in an empty paragraph | 30 newlines, no hang, typed `\n` reaches the file in order; each Return is one undo-able edit group | ui | `EditorUIRowsATests.testRET45_thirtyReturnsInAnEmptyParagraph` | fixed |

## BSP: Backspace and forward delete

The Tauri rules: Backspace at a block start unsets or lifts the block (MW backspaceUnsetHeading, list lift), hidden runs delete as a unit (MW backspaceUnformat).

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| BSP-01 | Paragraph `ab\|` + Backspace | `a\|` | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-02 | Paragraph start joins up `a\n\|b` + Backspace | `a\|b` | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-03 | Bullet start `- \|a` + Backspace | Removes the marker, text stays: `\|a` (NoteEditor.swift:655-664; Tauri lifts the item to a paragraph) | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-04 | Empty bullet `- \|` + Backspace | `\|` (marker removed) | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-05 | Nested bullet start `- a\n\t- \|b` + Backspace | Tauri lifts the item one level first: `- a\n- \|b`. Native removes the whole marker with its indent. Pin and decide | unit | `EditorKeysTests.testBackspace` | fixed |
| BSP-06 | Task start `- [ ] \|a` + Backspace | Marker `- [ ] ` removed in one step: `\|a` | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-07 | Done task start `- [x] \|a` + Backspace | `\|a` | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-08 | Numbered start `2. \|b` + Backspace | Marker removed: `\|b`. Tauri then renumbers the rest of the list; native leaves later items as written | unit | `EditorKeysTests.testBackspace` | fixed |
| BSP-09 | Numbered middle removal `1. a\n2. \|b\n3. c` + Backspace | `1. a\n\|b\n3. c`; Tauri shows `1. c` for the third item once the list is split. Pin | unit | `EditorKeysTests.testBackspace` | fixed |
| BSP-10 | Heading start `## \|Plan` + Backspace | Tauri: heading becomes a paragraph, `\|Plan` (MW backspaceUnsetHeading). Native now matches. | unit | `EditorKeysTests.testBackspace` | fixed |
| BSP-11 | Heading inside prefix `#\|# Plan` + Backspace | Deletes the `#`: heading level drops by one; no crash | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-12 | Quote start `> \|a` + Backspace | Tauri lifts out of the quote: `\|a`. Native deletes the space only: `>\|a` (a quote without space still parses) | unit | `EditorKeysTests.testBackspace` | fixed |
| BSP-13 | Callout body start `> [!note]\n> \|a` + Backspace | Joins to the callout title line or lifts; pin the Tauri result | unit | `EditorKeysTests.testBackspace` | fixed |
| BSP-14 | Code fence first body char ```` ```\n\|x\n``` ```` + Backspace | Joins into the fence line? Must not delete the opening fence's newline silently producing ```` ```x ````; Tauri keeps the code block and does nothing at its start | unit | `EditorKeysTests.testBackspace` | fixed |
| BSP-15 | Empty code block ```` ```\n\|\n``` ```` + Backspace | Tauri removes the empty code block; native: plain deletion would leave ```` ``` ```` + ```` ``` ```` on adjacent lines. Pin | unit | `EditorKeysTests.testBackspace` | fixed |
| BSP-16 | Delete a closing fence ```` ```\ncode\n``` ```` caret after the closing fence + Backspace x3 | The fence set is rebuilt (styler.needsFullRestyle); lines below stop looking like code at once | unit | `EditorKeysTests.testBSP16_deletingTheClosingFenceRebuildsTheBlocks` | fixed |
| BSP-17 | First body line after frontmatter `---\na: 1\n---\n\|x` + Backspace | Must not merge `x` into the closing fence line. Tauri never exposes the fence to the editor (note-session-frontmatter.ts) | unit | `EditorKeysTests.testBSP17_firstLineAfterFrontmatter` | fixed |
| BSP-18 | First line of the note `\|a` + Backspace | No-op, no crash | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-19 | Table cell start + Backspace | Tauri: no merge across cells (deleteTableOnFullCellSelection only on a full cell selection). Native text model would merge `\|` characters; pin the guard | unit | `EditorKeysTests.testBSP19_tableCellStart` | covered |
| BSP-20 | Hidden bold run `a **\|b** c` + Backspace | Tauri deletes a hidden mark unit; native on the caret line has the stars revealed, so each star deletes one char (the pair loses balance to `a *b** c`) | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-21 | Whole line removal: select a bullet line and Backspace `[- a]\n- b` | `\|\n- b` or `\|- b`: no orphan marker, no stray blank line | unit | `EditorKeysTests.testBSP21_removingAWholeBulletLine` | covered |
| BSP-22 | Backspace over an emoji `a😀\|` | `a\|` removes the whole grapheme (2 UTF-16 units) | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-23 | Backspace over a ZWJ family `👨‍👩‍👧\|` | Removes the whole sequence in one Backspace | unit | `EditorKeysTests.testBackspace` | covered |
| BSP-24 | Backspace over combining accent `e\u0301\|` | iOS deletes the composed unit or the accent alone; assert the result is valid text and the caret equals the new end. Pin the system behaviour | unit | `EditorKeysTests.testBSP24_combiningAccent` | covered |
| BSP-25 | Forward delete at a line end `a\|\n- b` | Tauri joins the item's text to the paragraph: `a\|b`. Native must remove the hidden marker of the next line, not leave `a- b` | unit | `EditorKeysTests.testBSP25_forwardDeleteJoinsTheNextItem` | fixed |
| BSP-26 | Backspace held (key repeat) across a paragraph of 500 characters | No frame over 16 ms from restyling; text and caret consistent at the end | ui | `EditorUIRowsATests.testBSP26_heldBackspaceAcrossAParagraph` | covered |

## TAB: Tab, Shift-Tab and indent controls

Tauri indents and outdents list items with Tab and Shift-Tab. Native has the format bar and Cmd-] / Cmd-[ only; the hardware Tab key is not bound.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| TAB-01 | Tab in a bullet `- a\|` | Tab on the first item `- a\|`: no previous sibling, so nothing sinks and no literal tab is written (`- a\|` unchanged). On a later sibling `- a\n- b\|` Tab sinks it with the note's indent unit (`- a\n\t- b\|`) | unit | `EditorKeysTests.testTab` | covered |
| TAB-02 | Shift-Tab in a nested bullet `- a\n\t- b\|` | Lifts: `- a\n- b` | unit | `EditorKeysTests.testTab` | fixed |
| TAB-03 | Tab in the first item of a list `- a\|` | Tauri refuses to sink the first item (no previous sibling). Native canIndent gate (NoteEditor.swift:1830) has the same rule for the bar | unit | `EditorKeysTests.testTab` | fixed |
| TAB-04 | Tab on the second item `- a\n- b\|` | `- a\n\t- b` | unit | `EditorKeysTests.testTab` | fixed |
| TAB-05 | Tab on an item with children `- a\n- b\n\t- c` caret in b | Children move with it: `- a\n\t- b\n\t\t- c` | unit | `EditorKeysTests.testTab` | fixed |
| TAB-06 | Shift-Tab on a top-level item | No-op (nothing to lift), no stray spaces removed | unit | `EditorKeysTests.testTab` | fixed |
| TAB-07 | Tab in a task `- [ ] a\n- [ ] b\|` | `- [ ] a\n\t- [ ] b` | unit | `EditorKeysTests.testTab` | fixed |
| TAB-08 | Tab in a numbered item `1. a\n2. b\|` | `1. a\n\t1. b`: the nested list restarts at 1 and the parent renumbers | unit | `EditorKeysTests.testTab` | fixed |
| TAB-09 | Tab in a paragraph `abc\|` | Tauri: no-op or nothing sinks. Native: literal tab inserted. Pin (Craft ignores Tab outside lists) | unit | `EditorKeysTests.testTab` | fixed |
| TAB-10 | Tab in a heading | No-op | unit | `EditorKeysTests.testTab` | fixed |
| TAB-11 | Tab in a code fence ```` ```\nlet a\|\n``` ```` | Inserts a tab (or the code indent), not a list op. Shift-Tab removes one indent level | unit | `EditorKeysTests.testTab` | fixed |
| TAB-12 | Tab in a table cell | Tauri moves to the next cell. Native: literal tab breaks the Markdown row. Pin and fix | unit | `EditorKeysTests.testTAB12_tableCell` | fixed |
| TAB-13 | Tab with a multi-line selection of bullets | Every selected item sinks by one level, the selection is kept | unit | `EditorKeysTests.testTab` | fixed |
| TAB-14 | 8-level nested bullets, indent past 8 | Allowed up to the structure's parent chain (an item can sink only under a previous sibling); never produces an indent jump of 2 levels | unit | `EditorKeysTests.testTab` | fixed |
| TAB-15 | Indent via the format bar on `- a\n- b\|` | `- a\n  - b` (the same code as Cmd-]; the note's indent unit, two spaces when it has no nesting yet) | ui | `EditorUIRowsATests.testTAB15_indentFromTheFormatBar` | covered |
| TAB-16 | Indent unit follows the note: note uses 2-space nesting | `  - b` not a tab; a note with tab nesting gets a tab (NoteEditor.swift:1708) | unit | `EditorKeysTests.testTab` | fixed |

## LST: Lists: numbering, conversion, task toggle

Cross-line behaviour of list markers. Tauri owns numbering as a node attribute (MW list node), native writes the numbers into the text.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| LST-01 | Delete an item in the middle of a numbered list `1. a\n2. b\n3. c` remove b | Tauri shows `1. a\n2. c` on the next save. Native text keeps `3. c` until the user edits it. Native now matches. | unit | `EditorKeysTests.testLists` | fixed |
| LST-02 | Move a numbered item with Alt-Down | Numbers follow position after the move | unit | `EditorKeysTests.testLists` | fixed |
| LST-03 | Convert bullet to numbered (bar cycle) `- a\n- b\|` | Cycle changes the caret line only: `- a\n2. b\|`. Pin whether Tauri converts the whole list, and match it | unit | `EditorKeysTests.testLists` | fixed |
| LST-04 | Numbered list starting at 5 `5. a\|` + Return | `5. a\n6. \|` | unit | `EditorKeysTests.testLists` | covered |
| LST-05 | Numbered list with a gap `1. a\n3. b\|` + Return | New item `4. ` (n+1 of the current line); Tauri would renumber to `1.` `2.` `3.` | unit | `EditorKeysTests.testLists` | covered |
| LST-06 | Task toggle by tap `- [ ] a` | `- [x] a`, caret unchanged, one undo step | ui | `EditorUIRowsATests.testLST06_taskToggleByTap` | covered |
| LST-07 | Task toggle by Cmd-Return `- [ ] a\|` | `- [x] a\|` (MW Mod-Enter cycles a checkbox task) | unit | `EditorKeysTests.testLists` | covered |
| LST-08 | Task toggle on a nested done item | Only that line changes; children are untouched | unit | `EditorKeysTests.testLists` | covered |
| LST-09 | Toggle an uppercase `- [X] a` | `- [ ] a`; Round trip keeps `X` if untouched | unit | `EditorKeysTests.testLists` | covered |
| LST-10 | Task with trailing date chip / tag | Toggle leaves text, date and tag unchanged; done tasks get no completion stamp unless the note format defines one (check Tauri note-session-tasks.ts) | unit | `EditorKeysTests.testLists` | covered |
| LST-11 | Convert task to text via the bar cycle `- [ ] a\|` | `a\|` (cycleTask) and back to `- [ ] a\|` | unit | `EditorKeysTests.testLists` | covered |
| LST-12 | Convert a heading line to a bullet via the bar `## a\|` | `- a\|` (heading prefix replaced, not stacked `- ## a`) | unit | `EditorKeysTests.testLists` | covered |
| LST-13 | Convert a paragraph with a selection of 3 lines to bullets | Every line gets `- `; blank lines are skipped | unit | `EditorKeysTests.testLists` | fixed |
| LST-14 | Mixed markers in one list `- a\n* b\n+ c` + Return after c | `+ c\n+ \|`; round trip keeps the three markers (MD-xx) | unit | `EditorKeysTests.testLists` | covered |
| LST-15 | Cmd-Shift-7 / 8 / 9 shortcut meanings | Tauri: 7 = Ordered list, 8 = Bullet list, 9 = Checkbox list (KB keymap.ts). Native now matches. | unit | `InlineFormatTests.testHardwareShortcutsReachTheEditor`, `EditorKeysTests.testLST15_listShortcutsFollowTauri` | fixed |
| LST-16 | Heading shortcuts | Tauri: Mod-1..6 toggle heading levels. Native: Cmd-Opt-1/2/3 and Cmd-Opt-0 for body; H4 to H6 have no shortcut (NoteChrome.swift:722) | unit | `InlineFormatTests.testHardwareShortcutsReachTheEditor`, `EditorKeysTests.testLST16_headingShortcutsFollowTauri` | fixed |
| LST-17 | Fold a bullet with children (Tauri Mod-.) | Tauri keeps the fold in the file: a folded bullet is written `+ ` (MW isCollapsibleBullet, listMarkerChar). Native heading folds live outside the file, by heading key (HeadingFolds.swift) | ui | not built: needs `+ ` read and drawn as folded, and the marker as the toggle | decision |
| LST-18 | Cmd-Shift-Return cycles a circle task | Any line becomes `+ [ ] `, then `+ [x] `, then `- ` (MW rotateCircleTask); a `@repeat` one ticked leaves the next | unit | `InlineFormatTests.testHardwareShortcutsReachTheEditor`, `EditorKeysTests.testLST18_circleTaskShortcutFollowsTauri` | fixed |

## TYP: Typing flow

Plain typing, autocorrect-free behaviours and smart text. Smart quotes and dashes are off on purpose (as Tauri).

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| TYP-01 | Type `hello` into an empty note | File reads `hello` after the debounce; caret at the end; placeholder hidden | ui | `EditorUIRowsATests.testTYP01_typeIntoAnEmptyNote` | covered |
| TYP-02 | Type a space after `-` at line start `-\| ` | Stays plain `- `; the line becomes a bullet by Markdown (drawn as a dot when the caret leaves) | unit | `EditorKeysTests.testTyping` | covered |
| TYP-03 | Type `- ` then text, then move away | Hidden marker, drawn dot, text indented as list | ui | `EditorUIRowsATests.testTYP03_typeABulletThenMoveAway` | covered |
| TYP-04 | Type `# ` at the start of a new note | Heading prefix; load() keeps `# ` as a titled note seed (NoteEditor.swift:524) | unit | `EditorKeysTests.testTyping` | covered |
| TYP-05 | Type `1. ` | Becomes a numbered item; next Return continues `2. ` | unit | `EditorKeysTests.testTyping` | covered |
| TYP-06 | Type `> ` | Quote styling after the space | unit | `EditorKeysTests.testTyping` | covered |
| TYP-07 | Type `---` + Return on an empty line | Divider drawn; no bullet after | unit | `EditorKeysTests.testTyping` | covered |
| TYP-08 | Type three backticks ```` ``` ```` + Return | Fence opens; the styler rebuilds the block cache (needsFullRestyle) so the lines below read as code | unit | `EditorKeysTests.testTYP08_fenceRestylesTheLinesBelow` | covered |
| TYP-09 | Type `"a" -- b` | Quotes stay straight, `--` becomes a long dash at the space (Meowdown substitution, on in Tauri) | unit | `EditorKeysTests.testTyping` | fixed |
| TYP-10 | Typing a tab character via paste `\t` in a paragraph | Kept in the text; shown with width; saved byte exact | unit | `EditorKeysTests.testTYP10_pastedTabIsKeptByteExact` | fixed |
| TYP-11 | Type at 60 keys per second for 5 seconds | No dropped or reordered characters; `keystroke_work` p95 under 8 ms (bench/results.md) | ui | `EditorUIRowsATests.testTYP11_sixtyKeysPerSecondForFiveSeconds` | covered |
| TYP-12 | Type in the title line `# Plan` of a note with an inline title | Title does not flash the old name; rename waits for settle (NoteEditor.swift:505) | ui | `NamingTests.test3_InlineTitleAboveADifferentHeading` | covered |
| TYP-13 | Typing past a tag pill `#atlas ` and a date chip | Every character kept, caret where typed | ui | `EditorParityTests.testTypingPastATagPillAndADateChip` | covered |
| TYP-14 | Type `->`, `<-`, `!=`, `1/2`, `<<`, `>>`, `+/-`, `(c)`, `(r)`, `--`, then a space or Return | Replaced by its sign; Backspace right after puts back what was typed; never in code or the properties (Vault/TypingRules.swift, shared with the Mac) | unit | `EditorKeysTests.testTyping` | fixed |
| TYP-15 | Type `[] ` or `[x] ` at the start of a line or item | A task, `- [ ] ` or `- [x] ` | unit | `EditorKeysTests.testTyping` | fixed |
| TYP-16 | Type `+ ` at the start of a line | A circle task, `+ [ ] ` | unit | `EditorKeysTests.testTyping` | fixed |

## MD: Markdown round trip and file bytes

Native edits the file text directly, so the rule is: load then save with no edit writes the same bytes (compare-before-write, Vault.save). Tauri classifies fidelity exact, normalizing or lossy (RT roundtrip.ts, roundtrip.test.ts).

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| MD-01 | Load then flush a note with no edit | File bytes unchanged, mtime untouched (no write when text == base, NoteEditor.flush) | unit | `EditorContentTests.testMD01_openAndCloseWritesNothing` | covered |
| MD-02 | Round trip: each block type in one fixture (heading 1-6, bullet, task, numbered, quote, callout, fence, table, divider, image, embed, frontmatter) | Byte-exact after open, one keystroke and its undo | unit | `EditorContentTests.testMD02_everyBlockRoundTripsAfterAKeystrokeAndItsUndo` | covered |
| MD-03 | Type a char then Backspace it | The file is byte-identical to the original (no whitespace drift) | unit | `EditorContentTests.testMD03_aCharAndItsBackspaceLeaveTheFileIdentical` | covered |
| MD-04 | Empty file `` | Stays empty; no `\n` appended | unit | `EditorContentTests.testMD04_anEmptyFileStaysEmpty` | covered |
| MD-05 | File without trailing newline `a` | Open and close without edit: still no trailing newline. After an edit at the end the policy is explicit (keep absence) | unit | `EditorContentTests.testMD05_noTrailingNewlineIsKept` | covered |
| MD-06 | File with CRLF line endings `a\r\nb\r\n` | Open without an edit keeps `\r\n`. Typing Return in it writes `\r\n`? Pin; mixed endings must not appear. Tauri session keeps exact header bytes (ARCH frontmatter) | unit | `EditorContentTests.testMD06_crlfIsKeptAndNeverMixed` | fixed |
| MD-07 | Tabs vs spaces indentation `\t- a` vs `    - a` | Both preserved as written; a new nested item uses the note's unit | unit | `EditorContentTests.testMD07_tabsAndSpacesAreKeptAndNewNestingUsesTheNotesUnit` | covered |
| MD-08 | Frontmatter only `---\ntags: [a]\n---\n` | Open and close writes nothing; the body is empty, a seeded bullet is not saved (unseeded) | unit | `EditorContentTests.testMD08_frontmatterOnlyWritesNothing` | covered |
| MD-09 | Frontmatter with CRLF | Bytes preserved; property edits rewrite only the changed key | unit | `EditorContentTests.testMD09_crlfFrontmatterPropertyEditRewritesOnlyThatKey` | fixed |
| MD-10 | 1-character note `a` | Load, edit, save fine; no out-of-range in listMarker/caretLine (text.length - 1 clamps) | unit | `EditorContentTests.testMD10_oneCharacterNote` | covered |
| MD-11 | 10,000-character single line | Typing at the end stays under 16 ms per keystroke; wrap layout bounded; byte-exact save | ui | `EditorUIRowsATests.testMD11_tenThousandCharactersOnOneLine` | covered |
| MD-12 | 5,000-line note | Open under 300 ms to first frame; scroll without gaps; edit mid-document updates only its paragraph (styler restyles one paragraph) | ui | `EditorUIRowsATests.testMD12_fiveThousandLines` | fixed |
| MD-13 | 23 KB note scroll | No jumps or blank gaps while scrolling | ui | `EditorScrollTests.testLongNoteScrollsWithoutJumpsOrGaps` | covered |
| MD-14 | 200 KB note | Opens, scrolls and types within the budgets of the 23 KB note times ~2; memory bounded | ui | `EditorUIRowsATests.testMD14_twoHundredKilobyteNote` | covered |
| MD-15 | Mixed list markers `- a\n* b\n+ c` | Preserved byte-exact on load and after an unrelated edit | unit | `EditorContentTests.testMD15_16_17_18_20_unusualMarkdownIsNeverRewritten` | covered |
| MD-16 | Loose vs tight list `- a\n\n- b` | Preserved: Tauri classifies a loose list as normalizing (roundtrip.test.ts 'tightened loose lists'), native must not change it at all | unit | `EditorContentTests.testMD15_16_17_18_20_unusualMarkdownIsNeverRewritten` | covered |
| MD-17 | Git conflict markers `<<<<<<<` in the file | Tauri gates edits (roundtrip.test.ts). Native: opens editable, markers shown as text; must not be rewritten | unit | `EditorContentTests.testMD15_16_17_18_20_unusualMarkdownIsNeverRewritten` | covered |
| MD-18 | Unknown syntax `{{template}}`, footnotes `[^1]`, HTML `<div>` | Shown as text, saved untouched | unit | `EditorContentTests.testMD15_16_17_18_20_unusualMarkdownIsNeverRewritten` | covered |
| MD-19 | Block id suffix ` ^abc123` | Kept at the end of its line; Writing Tools ignore it (InlineFormatTests.testWritingToolsLeaveTheMarkdownAlone); Return at its end does not split it | unit | `InlineFormatTests.testWritingToolsLeaveTheMarkdownAlone` | covered |
| MD-20 | Wikilink with alias and heading `[[Note#Head\|Alias]]` | Preserved; the table pipe-escaping in a table cell stays escaped | unit | `EditorContentTests.testMD15_16_17_18_20_unusualMarkdownIsNeverRewritten` | covered |
| MD-21 | Seeded empty daily is not written until edited | An empty day stays absent on disk; touching the seed alone writes nothing | ui | `NotePageTests.testDailySeedIsShownButNotWrittenUntilEdited` | covered |

## SYN: Hidden syntax, caret-line reveal and malformed syntax

Away from the caret the syntax is hidden (0.01 pt, clear); on the caret line it shows, muted. Each row also checks the Markdown text itself never changes by revealing.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| SYN-01 | `**bold**` caret away | Stars hidden, text bold | ui | `EditorUIRowsBTests.testSYN01_boldAwayHidesTheStarsAndKeepsTheWeight` | covered |
| SYN-02 | `**bold**` caret on the line | Stars visible, muted, text still bold | ui | `EditorUIRowsBTests.testSYN02_boldOnTheCaretLineShowsMutedStarsAndStaysBold` | covered |
| SYN-03 | `*italic*`, `~~strike~~`, `==highlight==`, `` `code` `` | Same reveal rule per mark; code keeps monospace | ui | `EditorUIRowsBTests.testSYN03_everyMarkFollowsTheSameRevealRule`, `EditorUIRowsBTests.testSYN03b_boldInsideItalicAndItalicInsideBold` | covered |
| SYN-04 | `[[Link]]` and `[[Link\|Alias]]` caret away | Brackets hidden, the alias shows, link coloured | ui | `EditorUIRowsBTests.testSYN04_wikiLinksHideBracketsAndShowTheAlias` | covered |
| SYN-05 | `[text](url)` caret away | `[`, `](url)` hidden, the text shows as a link | ui | `EditorUIRowsBTests.testSYN05_webLinkHidesItsSyntaxAndShowsTheTextAsALink` | covered |
| SYN-06 | `## Heading` caret away | `## ` hidden, heading size; with an inline title the first `#` line is demoted one step (styler.demotesTitleLine) | ui | `NamingTests.test3_InlineTitleAboveADifferentHeading` | covered |
| SYN-07 | List markers caret away | Dot, checkbox or number drawn by MarkerFragment, text in a column one line high | ui | `EditorUIRowsBTests.testSYN07_listMarkersAreDrawnInAColumnOneLineHigh` | covered |
| SYN-08 | Moving the caret between two list lines | Previous line hides its syntax, the new one reveals, no layout shift of the text more than the marker width | ui | `EditorUIRowsBTests.testSYN08_movingTheCaretBetweenListLinesSwapsWhichSyntaxShows` | covered |
| SYN-09 | Reveal when the keyboard is down (caret nil) | The whole note reads clean, all syntax hidden | ui | `EditorUIRowsBTests.testSYN09_keyboardDownReadsClean` | covered |
| SYN-10 | Unclosed `**a b` | Shown as text with no bold; typing the closing `**` bolds it; no run-away bold to the end of the note | unit | `EditorContentTests.testSYN10_anUnclosedBoldIsPlainUntilClosed` | covered |
| SYN-11 | Unclosed `[[Link` (no `]]`) | Plain text; the `[[` picker is active only while the query lasts; accept closes the pair | unit | `EditorContentTests.testSYN11_anUnclosedWikiLinkIsPlainAndAcceptingClosesThePair` | covered |
| SYN-12 | `]]` alone, `[[]]` empty link | Plain text; `[[]]` is not a link, no crash in link resolution | unit | `EditorContentTests.testSYN12_emptyAndLoneBracketsArePlainText` | covered |
| SYN-13 | Lone backtick `a ` b` | Plain text, no code styling bleeding to the next paragraph | unit | `EditorContentTests.testSYN13_aLoneBacktickIsPlain` | covered |
| SYN-14 | Unterminated code fence at the end | Everything to the end styles as code; editing the opening fence updates the whole rest (needsFullRestyle) | unit | `EditorContentTests.testSYN14_anUnterminatedFenceCodesTheRestAndEditingTheOpenerUpdatesIt` | covered |
| SYN-15 | Adjacent formatting `**a***b*` and `**a**==b==` | Each run keeps its own hidden marks; toggling one does not strip the other | unit | `EditorContentTests.testSYN15_adjacentMarksKeepTheirOwnHiddenSyntax` | fixed |
| SYN-16 | Nested `***bold italic***` | Bold and italic both applied; the bar's active states are both on (InlineFormatTests.testBoldAndItalicReadTheRunOfStars) | unit | `InlineFormatTests.testBoldAndItalicReadTheRunOfStars` | covered |
| SYN-17 | Link inside a heading `## See [[Atlas]]` | Heading style plus link colour; tap opens; reveal shows `## ` and brackets on the caret line | ui | `EditorUIRowsBTests.testSYN17_aLinkInAHeadingKeepsTheHeadingSizeAndRevealsOnTheCaretLine` | covered |
| SYN-18 | Link inside a task `- [ ] Call [[Ada]]` | Checkbox, text and link all work; tapping the link opens, tapping the checkbox toggles | ui | `EditorUIRowsBTests.testSYN18_aLinkInATaskOpensAndTheBoxToggles` | covered |
| SYN-19 | Bold inside a link text `[**a** b](u)` | Both marks resolve; no double hiding | unit | `EditorContentTests.testSYN19_boldInsideALinkTextResolvesWithoutDoubleHiding` | fixed |
| SYN-20 | URL with parentheses `[w](https://en.wikipedia.org/wiki/Kore_(film))` | Whole URL taken as the destination (balanced parens); tap opens it; the trailing `)` is not left as text | unit | `EditorContentTests.testSYN20_aUrlWithBalancedParenthesesIsTheWholeDestination` | fixed |
| SYN-21 | Bare URL with parentheses in text `see https://x.io/a_(b) now` | Linkified up to the balanced `)`; a trailing `.` or `,` excluded | unit | `EditorContentTests.testSYN21_aBareUrlWithParenthesesIsLinkedToTheBalancedParen` | fixed |
| SYN-22 | Image `![alt](assets/a.png)` caret away / on line | Drawn picture away from the caret; Markdown shown on the caret line | ui | `EmbedTests.testEmbeddedNotes` | covered |
| SYN-23 | Escapes `\*not bold\*` | Shown without the backslashes hidden incorrectly; text unchanged on disk | unit | `EditorContentTests.testSYN23_escapesAreKeptOnDiskAndDoNotStyle` | fixed |
| SYN-24 | HTML comment `<!-- x -->` | Shown muted or hidden as in Tauri (MW defineHTMLComment); never swallows following text | unit | `EditorContentTests.testSYN24_anHtmlCommentNeverSwallowsFollowingText` | covered |
| SYN-25 | Tag `#atlas` and date `[[2026-12-10]]` | Pill and chip drawn; plain date shown as text while the caret is on it (DC date-chips.test.tsx 'shows the plain date as text') | ui | `EditorParityTests.testTypingPastATagPillAndADateChip` | covered |
| SYN-26 | Callout `> [!note] T` | Card with icon; the syntax hidden away from the caret; fold marker `+` / `-` kept | ui | `EditorUIRowsBTests.testSYN26_calloutHidesItsSyntaxAwayAndKeepsTheFoldSign`, `EditorUIRowsBTests.testSYN26c_calloutTitleHidesItsInlineMarks` | covered |
| SYN-27 | Table drawn from `\|` rows | Rows aligned, separator row hidden, edit on caret line shows raw pipes | ui | `EditorUIRowsBTests.testSYN27_aTableDrawsAlignedCellsAndRevealsPipesOnTheCaretLine` | covered |
| SYN-28 | Frontmatter block | Folded into a properties header away from the caret; raw YAML on the caret | ui | `EditorUIRowsBTests.testSYN28_frontmatterFoldsAwayAndShowsRawYAMLOnTheCaret` | covered |
| SYN-29 | Reveal while a Dynamic Type size changes | Hidden runs keep zero width at every size (0.01 pt font does not scale) | ui | `EditorUIRowsBTests.testSYN29_hiddenRunsKeepZeroWidthAtEveryDynamicTypeSize` | covered |
| SYN-30 | A ` ```math ` fence | Drawn by KaTeX as a card, the source while the caret is in it; an empty one keeps its source (MW CodeBlockView). Inline `$x$` and `$$` blocks still show their source | unit | `EditorContentTests.testSYN30_aMathFenceDrawsItsFormula` | fixed |

## PST: Paste, copy, cut

Paste converts rich text to Markdown (RichText.markdown), URL-on-empty-line becomes a card, URL over a selection becomes a link, images are saved to assets.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| PST-01 | Paste plain text mid-paragraph `a\|c` with `b` | `ab\|c` one undo step | unit | `EditorContentTests.testPST01_pastePlainTextMidParagraph` | covered |
| PST-02 | Paste plain multi-line text in a list item `- a\|` with `x\ny\nz` | `- ax\n  y\n  z`: the lines stay in that item, indented to its text, as Tauri (MW plainTextToSlice; editor-audit-2026-12-16) | unit | `EditorContentTests.testPST02_linesPastedInAListItemStayInIt` | fixed |
| PST-03 | Paste a Markdown list into a paragraph | Text lands as written; styler styles it at once (needsFullRestyle) | unit | `EditorContentTests.testPST03_pasteAMarkdownListStylesAtOnce` | covered |
| PST-04 | Paste a Markdown list into an indented bullet `\t- \|` | Pasted lines are re-indented under the item, or at least do not lose the item's indent; pin Tauri | unit | `EditorContentTests.testPST04_pasteAListIntoAnIndentedBulletKeepsTheIndent` | fixed |
| PST-05 | Paste a URL on an empty line | Becomes a link card per the site's look (LinkLooks.defaultLook) | unit | `EditorContentTests.testPST05_aUrlPastedOnAnEmptyLineTakesTheSitesLook` | covered |
| PST-06 | Paste a URL mid-paragraph with no selection | Plain URL text, no card | unit | `EditorContentTests.testPST06_aUrlPastedMidParagraphStaysPlainText` | covered |
| PST-07 | Paste a URL over selected words `[words]` | `[words](https://x.io)` | ui | `EditorParityTests.testPasteLinkOverWords` | covered |
| PST-08 | Paste a URL over a selection that spans lines or contains `]` | Plain text replaces the selection; no link written (guard in paste(in:)) | unit | `EditorContentTests.testPST08_aUrlOverASelectionThatSpansLinesOrHasABracketIsPlain` | covered |
| PST-09 | Paste rich text from Safari (heading, list, bold, link) | Markdown `## Packing\n\n- **Passport**\n- See [the guide](https://example.com/guide)` | ui | `FormatTests.testRichPasteBecomesMarkdown` | covered |
| PST-10 | Paste rich HTML converted | `# Trip plan`, bold, italic, code, strike, ordered and unordered lists | unit | `RichTextTests.testWebPageBecomesMarkdown` | covered |
| PST-11 | Paste nested lists from HTML | Nested items indented with tabs (`- Fruit\n\t- Apple\n- Bread`) | unit | `RichTextTests.testNestedListsIndentWithTabs` | covered |
| PST-12 | Paste a second-level heading over a list | `## Packing\n\n- ...` | unit | `RichTextTests.testSecondLevelHeadingOverAList` | covered |
| PST-13 | Paste a table from a web page | GFM table Markdown or tab-separated text; never a blob of `<td>` | unit | `EditorContentTests.testPST13_aWebTablePastesAsRowsNotAsCells` | fixed |
| PST-14 | Paste a code snippet from a web page | Fenced block when the source is monospace/pre, otherwise plain | unit | `EditorContentTests.testPST14_aWebCodeSnippetPastesAsAFencedBlock` | fixed |
| PST-15 | Paste Kore's own copy | Pastes as the original Markdown, not re-converted from rich text | unit | `RichTextTests.testPasteboardRoundTrip` | covered |
| PST-16 | Paste an image (PNG) | Saved as `assets/pasted-<ms>.png`, `![](assets/pasted-<ms>.png)` on its own line at the caret (no extra blank lines when already on an empty line) | ui | `EditorUIRowsATests.testPST16_pasteAnImage` | covered |
| PST-17 | Paste an image mid-line `ab\|cd` | Newline inserted before and after the embed; text stays whole | unit | `EditorContentTests.testPST17_anImagePastedMidLineGetsItsOwnLine` | covered |
| PST-18 | Paste an image with spaces in the asset name | Path stored with `%20` | unit | `EditorContentTests.testPST18_anAssetPathWithSpacesIsStoredWithPercent20` | covered |
| PST-19 | Paste when the asset write fails (disk full) | Error haptic, text unchanged, no `![]()` stub | unit | `EditorContentTests.testPST19_aFailedAssetWriteLeavesTheTextAlone` | covered |
| PST-20 | Paste empty pasteboard | No-op, Paste hidden in the edit menu | ui | `EditorUIRowsATests.testPST20_pasteWithAnEmptyPasteboard` | covered |
| PST-21 | Paste 1 MB of text | Completes under 1 s; the note scrolls; save once | ui | `EditorUIRowsATests.testPST21_pasteOneMegabyteOfText` | covered |
| PST-22 | Copy a selection | Clipboard has the Markdown as plain text plus rich HTML (RichText.copy); pasting into Mail reads clean | unit | `RichTextTests.testCopyOutReadsCleanAndRich` | covered |
| PST-23 | Copy a bullet item with children | Includes the children's lines with their indent; pasting elsewhere keeps the nesting | unit | `EditorContentTests.testPST23_aCopiedItemWithChildrenPastesWithItsNesting` | fixed |
| PST-24 | Cut a selection | Text removed, clipboard as Copy, one undo step restores it | unit | `EditorContentTests.testPST24_cutRemovesCopiesAndUndoesInOneStep` | covered |
| PST-25 | Cut across hidden syntax `[a **b** c]` | The Markdown including stars goes to the clipboard (not the visible text only) | unit | `EditorContentTests.testPST25_cutAcrossHiddenSyntaxPutsTheMarkdownOnTheClipboard` | covered |
| PST-26 | Cut the last line of the note | Caret ends at the end of the previous line, no trailing blank growth | unit | `EditorContentTests.testPST26_cuttingTheLastLineAddsNoBlankLines` | covered |
| PST-27 | Paste into a code fence | Plain text, no list or heading conversion, no rich-text Markdown conversion | unit | `EditorContentTests.testPST27_pasteIntoACodeFenceIsPlainText` | fixed |
| PST-28 | Paste inside frontmatter | Plain text; the fence cannot be broken silently (a pasted `---` triggers needsFullRestyle) | unit | `EditorContentTests.testPST28_pasteInsideFrontmatterIsPlainText` | covered |
| PST-29 | Drag text out of the note to another app | Provides plain Markdown text (system default); drop in the note moves the text | ui | `EditorUIRowsATests.testPST29_holdingSelectedTextMovesItsBlockNotATextDrag`: a hold lifts the block (Kore's block drag), so the system text drag stays off; text leaves by Copy or Share | decision |

## UND: Undo and redo

Every editor-made edit goes through UITextView.edit(_:_:) so it registers an undo, as Tauri's history does (EditorUndo.swift). External loads clear the stack by design.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| UND-01 | Undo a typed word | Removes the word (system typing coalescing) | ui | `EditorUIRowsBTests.testUND01_undoATypedWordRemovesTheWholeWord` | covered |
| UND-02 | Undo after Return in a list `- a\|` Return, then Undo | Back to `- a\|`, caret at the end | ui | `EditorParityTests.testUndoAfterListReturn` | covered |
| UND-03 | Undo after leaving an empty bullet (Return on `- \|`) | Restores `- \|` | unit | `EditorContentTests.testUND03_undoAfterLeavingAnEmptyBullet` | covered |
| UND-04 | Undo after Backspace removed a list marker | Marker restored | unit | `EditorContentTests.testUND04_undoAfterBackspaceRemovedAListMarker` | covered |
| UND-05 | Undo after Tab/indent (Cmd-]) | Indent removed, children too, caret back | unit | `EditorContentTests.testUND05_undoAfterIndentTakesTheChildrenBackToo` | covered |
| UND-06 | Undo after block move (bar up/down) | Block back at its place, as one step | unit | `EditorContentTests.testUND06_undoAfterABlockMoveIsOneStep` | covered |
| UND-07 | Undo after drag-moving a block | Block back; text, caret and outline consistent | ui | `EditorUIRowsBTests.testUND07_undoAfterDragMovingABlockPutsItBack` | covered |
| UND-08 | Undo after a slash command | Command text and its result gone together | ui | `EditorParityTests.testUndoSlashCommand` | covered |
| UND-09 | Undo after a picked `[[` link | The pick undone, the typed query remains or goes per Tauri | ui | `EditorParityTests.testUndoPickedLink` | covered |
| UND-10 | Undo after a tag pick `#` | Back to the typed query | unit | `EditorContentTests.testUND10_undoAfterATagPickGoesBackToTheTypedQuery` | covered |
| UND-11 | Undo after the format bar Bold | Stars removed, selection restored | unit | `EditorContentTests.testUND11_undoAfterTheBarsBoldRestoresTheSelection` | covered |
| UND-12 | Undo after Link selection | Link removed, plain words back | unit | `EditorUIRowsBTests.testUND12_undoAfterLinkSelectionBringsThePlainWordsBack` | covered |
| UND-13 | Undo after find and replace | Replace undone | ui | `EditorUIRowsBTests.testUND13_undoAfterReplaceAllInFind` | covered |
| UND-14 | Undo after a paste of rich text | Whole paste removed in one step | unit | `EditorContentTests.testUND14_undoAfterARichPasteRemovesItInOneStep` | covered |
| UND-15 | Undo after pasting an image | Embed line removed; the asset file may remain (Tauri keeps assets) | unit | `EditorContentTests.testUND15_undoAfterPastingAnImageRemovesTheEmbedLine` | covered |
| UND-16 | Undo after toggling a task by tap | `[x]` back to `[ ]` | ui | `EditorUIRowsBTests.testUND16_undoAfterTickingATaskByTap` | covered |
| UND-17 | Undo after cut | Text back with selection | unit | `EditorContentTests.testUND17_undoAfterCutBringsTheTextBackWithItsSelection` | covered |
| UND-18 | Undo past the note open | Stack is empty at load (removeAllActions); Undo does nothing and does not blank the note or change the title | ui | `EditorUIRowsBTests.testUND18_undoPastTheNoteOpenDoesNothing` | covered |
| UND-19 | Undo after an external reload | The stack is cleared (another writer's lines are not typing); Undo does nothing; documented difference from a Tauri applyContent | unit | `EditorContentTests.testUND19_undoAfterAnExternalReloadDoesNothing` | covered |
| UND-20 | Redo after Undo | Reapplies exactly; caret placed as the redo target | unit | `EditorContentTests.testUND20_21_redoReappliesAndANewEditClearsIt` | covered |
| UND-21 | Redo cleared by a new edit | Standard behaviour; no stale redo of a list op | unit | `EditorContentTests.testUND20_21_redoReappliesAndANewEditClearsIt` | covered |
| UND-22 | Undo shake gesture and the Edit menu | Both present Undo/Redo and work (hardware Cmd-Z, Cmd-Shift-Z) | ui | `EditorUIRowsBTests.testUND22_shakeAndTheEditMenuOfferUndoAndRedo` | covered |
| UND-23 | Undo of an agent-ink line via the mark | The line is removed and the file is saved | ui | `AgentInkTests.testUndoOnTheMarkTakesTheLineOut` | covered |
| UND-24 | Undo restores the Writing Tools rewrite | One Undo returns the original text | ui | needs the real Writing Tools sheet | manual |
| UND-25 | Undo in a 5,000-line note | Under 100 ms, caret scrolls into view | ui | `EditorUIRowsBTests.testUND25_undoInA5000LineNoteIsFastAndScrollsTheCaretIntoView` | covered |
| UND-30 | Return then two Backspaces on `- abc\|` (marker removed, newline joined), then Undo until the stack is empty | UIKit's own Undo puts text back through the editor delegate and the Return/Backspace list rules must not run on it: undo returns the exact original `- abc`, never `- - abc` | unit | `EditorUndoRegressionTests.testUND30_undoOfAJoinAfterAMarkerRemovalRestoresExactly` | fixed |

## PCK: Pickers, format bar, links, find

Slash menu, `#` and `@` and `[[` pickers, the format bar, Link selection and Find.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| PCK-01 | Slash menu opens on `/` at line start | Menu above the keyboard, filter by typing, `Esc` closes | ui | `EditorParityTests.testSlashToDoAndEscapeClose` | covered |
| PCK-02 | Slash after text `a /` | Opens only where Tauri opens it (word boundary); mid-word `a/b` does not open | unit | `EditorContentTests.testPCK02_slashOpensAtAWordBoundaryOnly` | covered |
| PCK-03 | Slash "Heading 1" then typing | `# ` line with the caret after, typing continues on it | ui | `EditorParityTests.testSlashHeadingThenTyping` | covered |
| PCK-04 | Slash "To-do" | `- [ ] ` | ui | `EditorParityTests.testSlashToDoAndEscapeClose` | covered |
| PCK-05 | Slash on a non-empty line with a block command `abc /todo` | The prefix is applied to the line (setBlockPrefix) and `/todo` removed, text kept | unit | `EditorContentTests.testPCK05_aBlockCommandAfterTextAppliesToTheLine` | covered |
| PCK-06 | Slash numbered after an existing numbered line | Uses the next number (nextNumber) | unit | `EditorContentTests.testPCK06_slashNumberedUsesTheNextNumber` | covered |
| PCK-07 | Slash "Code block" | Fence with the caret inside; closing fence present | unit | `EditorContentTests.testPCK07_slashCodeBlockOpensAFenceWithTheCaretInside` | covered |
| PCK-08 | Slash "Table" | GFM table inserted (gfm-table.test.tsx 'inserts a table from the slash menu'), caret in the first cell | unit | `EditorContentTests.testPCK08_slashTableInsertsAGFMTableWithTheCaretInTheFirstCell` | covered |
| PCK-09 | Slash "Callout" kinds | `> [!kind] ` template inserted (use-callout-slash-items.ts) | unit | `EditorContentTests.testPCK09_slashCalloutWritesTheKindTemplate` | covered |
| PCK-10 | Slash "Date", "Now" | Inserts today's date as Tauri formats it | unit | `EditorContentTests.testPCK10_slashDateAndNowInsertTodayAndTheTime` | covered |
| PCK-11 | Slash "Image from Photos" | Picker, asset saved, embed on its own line | ui | needs the real Photos picker | manual |
| PCK-12 | Slash "Embed a link" / "Embed HTML" | Inserts the embed block | ui | `EmbedTests.testSlashEmbeds` | covered |
| PCK-13 | Slash template | Inserts the template's text | ui | `NotePageTests.testSlashTemplate` | covered |
| PCK-14 | Slash menu scrolls with the page / closes on blur | Menu follows or closes (autocomplete-blur-dismiss.test.tsx) | ui | `EditorUIRowsBTests.testPCK14_slashMenuClosesOnBlurAndFollowsTheScroll` | covered |
| PCK-15 | Slash filter with no result | Menu hides; the typed text stays | unit | `EditorContentTests.testPCK15_aSlashFilterWithNoResultHidesTheMenuAndKeepsTheText` | covered |
| PCK-16 | `[[` picker opens | Suggestion chips in the bar; pick writes `[[Note]]` and the caret after `]]` | ui | `EditorParityTests.testWikiLinkPicker` | covered |
| PCK-17 | `[[` with query `[[At` | Chips filter by title and alias; Return in the picker is not a list Return | unit | `EditorContentTests.testPCK17_returnWhileTheLinkPickerOffersANoteIsNotAListReturn` | fixed |
| PCK-18 | `[[` pick when a same-name note exists in two folders | Writes the unambiguous path form (ambiguous-note-feedback.ts) | unit | `EditorContentTests.testPCK18_aPickFromTwoFoldersWritesTheUnambiguousPath` | fixed |
| PCK-19 | `[[` pick that creates a new note | "New note named X" chip creates the file and writes the link | ui | `EditorUIRowsBTests.testPCK19_aLinkQueryWithNoMatchOffersANewNoteChip` | fixed |
| PCK-20 | `[[` closed with Escape | Text stays as typed | ui | `EditorUIRowsBTests.testPCK20_escapeOnALinkQueryKeepsTheTypedText` | covered |
| PCK-21 | `#` picker | Tag chips; pick writes `#tag ` | ui | `EditorParityTests.testTagPicker` | covered |
| PCK-22 | `#` at the start of a line `#\|` | Heading prefix is only valid with a space; the tag picker must not hijack `# ` | unit | `EditorContentTests.testPCK22_aHeadingHashIsNotATagQuery` | covered |
| PCK-23 | `@` picker | Shows the note type and folder; pick writes the wikilink in place of `@gr` | ui | `FormatTests.testAtPickerShowsTypeAndFolder` | covered |
| PCK-24 | `@` in an email address `a@b.io` | No picker (needs a word boundary) | unit | `EditorContentTests.testPCK24_anAtInAnEmailAddressOpensNoPicker` | covered |
| PCK-25 | Format bar tools with a selection | Bold, italic, strike, code, highlight, Link selection | ui | `FormatTests.testTheBarFormatsTheSelection` | covered |
| PCK-26 | Format bar without a selection | Slash, list, task, link, tag, indent, move, image tools, capability states from updateCapabilities | ui | `EditorUIRowsBTests.testPCK26_theBarWithoutASelectionShowsTheLineTools` | covered |
| PCK-27 | Format bar actions read as on/off | `format-bold` isSelected while the words are bold | ui | `FormatTests.testTheBarFormatsTheSelection` | covered |
| PCK-28 | Format bar on a heading line with Bold | Writes `## **Title**` (stars after the prefix) | unit | `EditorContentTests.testPCK28_boldOnAHeadingWritesTheStarsAfterThePrefix` | covered |
| PCK-29 | Format bar Bold with the caret in a word and no selection | Takes the word, or opens a pair when on whitespace | unit | `InlineFormatTests.testAnEmptySelectionTakesTheWordOrOpensAPair` | covered |
| PCK-30 | Format bar wraps with spaces in the selection | Spaces stay outside the marks | unit | `InlineFormatTests.testSpacesStayOutsideTheMarks` | covered |
| PCK-31 | Link selection to a note | `[[Ada Lovelace\|beta]]` | ui | `FormatTests.testLinkSelectionToANote` | covered |
| PCK-32 | Link selection to a web page | `[beta](https://example.com)` | ui | `FormatTests.testLinkSelectionToAWebPage` | covered |
| PCK-33 | Link selection with no address | `[docs]()` with the caret inside the parens | unit | `InlineFormatTests.testLinkWrapsTheWords` | covered |
| PCK-34 | Edit an existing link | Tauri has link edit UI (MW defineLinkEditKeymap, Mod-k on a link). Native: no edit-link UI, pin the gap | ui | `EditorUIRowsBTests.testPCK34_aLinkCommandInsideAnExistingLinkDoesNotNestAnotherLink` | fixed |
| PCK-35 | Hold a mention to change its look | Look menu: link, mention, card | ui | `LinkLookTests.testHoldAMentionToChangeItsLook` | covered |
| PCK-36 | Find in Note, replace one | Replaces one match, the file saves | ui | `FormatTests.testFindAndReplaceSaves` | covered |
| PCK-37 | Find next/previous and Replace All | Count updates, hidden syntax does not count as a match (`**` not found), the selection scrolls into view | ui | `EditorUIRowsBTests.testPCK37_findCountsVisibleTextNotHiddenSyntax` | fixed |
| PCK-38 | Find with the keyboard hidden / dismissed | Highlights cleared on close; the caret returns where it was | ui | `EditorUIRowsBTests.testPCK38_closingFindClearsTheHighlightsAndKeepsTheCaretPlace` | fixed |
| PCK-39 | Cmd-Shift-K inserts a wiki link | `[[` before the selected words (their marks gone), the caret after them, the suggestions open; nothing in code or across lines (MW openWikilinkMenu) | unit | `InlineFormatTests.testHardwareShortcutsReachTheEditor`, `EditorKeysTests.testPCK39_wikiLinkShortcutFollowsTauri` | fixed |
| PCK-40 | Slash "Math" | A ` ```math ` fence with the caret inside (MW slash menu) | unit | `EditorContentTests.testPCK40_slashMathOpensAFormulaWithTheCaretInside` | fixed |
| PCK-41 | Slash "Attach file" | Files from the picker go to the vault, one embed a line where the slash was (MW slash menu) | unit | `EditorContentTests.testPCK41_slashAttachFileEmbedsTheFilesWhereTheSlashWas` | fixed |

## IME: IME, dictation, Writing Tools, autocorrect, spell-check

Marked text must never be rewritten or restyled until committed (styler.composing, NoteEditor.swift:646-653).

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| IME-01 | Japanese kana composition `にほん` -> `日本` | No restyle or list continuation fires on marked text; the committed text is intact; one undo group | unit | `EditorIMETests.testIME01_kanaCompositionCommitsIntactAndUndoesInOne` | covered |
| IME-02 | Chinese Pinyin composition with a candidate bar | Same; Return that commits a candidate is not a list Return (no new bullet) | unit | `EditorIMETests.testIME04_returnThatCommitsACandidateIsNotAListReturn` | covered |
| IME-03 | Korean Hangul composition in a bullet | Syllables compose; list marker unaffected; no stray hidden marker caret jump | unit | `EditorIMETests.testIME03_hangulInABulletKeepsTheMarker` | covered |
| IME-04 | CJK composition with Space/Return while the caret is on an empty bullet | Return commits the composition only | unit | `EditorIMETests.testIME04_returnThatCommitsACandidateIsNotAListReturn` | covered |
| IME-05 | IME composition at the end of a heading | Heading style stays; finishComposing restyles once at the end | unit | `EditorIMETests.testIME05_compositionAtTheEndOfAHeadingKeepsItsStyle` | covered |
| IME-06 | Composition at a `[[` position | Link picker waits until composition ends | ui | `EditorUIRowsBTests.testIME06_theLinkPickerWaitsForTheCompositionAtABracketPair` | fixed |
| IME-07 | External file change arrives mid-composition | Reload/merge is deferred until the composition commits, never inserted into marked text | unit | `EditorIMETests.testIME07_aFileChangeMidCompositionWaitsForTheCommit` | fixed |
| IME-08 | Dictation into a paragraph | Text flows in; the styler holds until dictation ends; no duplicate words | ui | `EditorUIRowsBTests.testIME08_dictationFlowsInWithoutDuplicatesAndStylesAfterItEnds` | covered |
| IME-09 | Dictation "new line" / "new paragraph" at a bullet end | Behaves as Return: continues the list once | ui | `EditorUIRowsBTests.testIME09_dictatedNewLineAtABulletEndContinuesTheListOnce` | covered |
| IME-10 | Dictation while the autosave fires | Save writes committed text only; the file never holds a half-composed state | unit | `EditorIMETests.testIME10_aSaveDuringCompositionWritesNoHalfComposedText` | fixed |
| IME-11 | Autocorrect fixes a word `teh ` -> `the ` | Corrected, one undo step; hidden syntax around it unaffected | unit | `EditorIMETests.testIME11_autocorrectIsOneUndoStep` | covered |
| IME-12 | Autocorrect inside `**bo\|ld**` and `[[Li\|nk]]` | Does not rewrite inside link and code runs (spellcheck/autocorrect follow prefs, NoteEditor.swift:275-276) | ui | needs the real keyboard's autocorrect | manual |
| IME-13 | Spell-check underline on a misspelled word in a heading | Underline drawn; hidden syntax never underlined | ui | needs the real keyboard's spell-check | manual |
| IME-14 | Spell-check does not flag URLs, tags, wikilinks, code | No red underlines inside `https://`, `#tag`, `[[Link]]`, code | ui | needs the real keyboard's spell-check | manual |
| IME-15 | Writing Tools rewrite of a paragraph | Result plain text Markdown; hidden `**` and `[[` ranges protected (WritingToolsGuard); saves paused during the session | ui | `InlineFormatTests.testWritingToolsLeaveTheMarkdownAlone` | covered |
| IME-16 | Writing Tools rewrite of a selection spanning a list | Bullets come back as Markdown lines, not as attributed lists | ui | needs the real Writing Tools sheet | manual |
| IME-17 | Writing Tools in a private note | Disabled (writingToolsBehavior .none) | ui | `EditorUIRowsBTests.testIME17_writingToolsAreOffInAPrivateNoteAndOnInAnyOther` | covered |
| IME-18 | Writing Tools Undo | One Undo restores the original | ui | needs the real Writing Tools sheet | manual |
| IME-19 | Genmoji / adaptive image glyph typed from the keyboard | Not supported today (no `supportsAdaptiveImageGlyph`); must not crash or corrupt the text (bench/editor-sota.md) | ui | `EditorUIRowsBTests.testIME19_adaptiveImageGlyphsAreNotSupportedAndTheTextStaysIntact` | fixed |
| IME-20 | Smart punctuation and predictive text bar | QuickType suggestions stay in sync after a list Return (textWillChange/textDidChange gap, EditorUndo.swift) | ui | `EditorUIRowsBTests.testIME20_everyEditTellsTheTextInputBeforeAndAfter` | covered |

## KBD: Keyboard, scroll, layout and chrome

Keyboard show/hide, scroll to caret, Daily header and meetings, properties, Dynamic Type, appearance, rotation, iPad.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| KBD-01 | Keyboard appears on tap at the page bottom | Caret line scrolls above the keyboard with a margin; no jump to top | ui | simulator has a hardware keyboard, no software keyboard | manual |
| KBD-02 | Keyboard dismiss by drag / Done | Syntax of the caret line hides, scroll offset unchanged | ui | `EditorUIRowsATests.testKBD02_dismissingTheKeyboardHidesTheCaretLineSyntax` | covered |
| KBD-03 | Typing on the last line of a long note | Caret kept visible above the keyboard and format bar after each Return | ui | `PageTests.testReturnOnBullet` | covered |
| KBD-04 | Select a block with the keyboard up | Keyboard closes and the page does not move; the block stays under the finger | ui | `DailyHeaderTests.testSelectWithKeyboardKeepsBlockStill` | covered |
| KBD-05 | Hardware keyboard attached, software keyboard hidden | Format bar shown in the hardware-keyboard accessory; shortcuts work | ui | `EditorUIRowsATests.testKBD05_hardwareKeyboardFormatBarAndShortcuts` | covered |
| KBD-06 | Daily note header and Meetings section | Empty day shows the placeholder under the title, never over it | ui | `DailyHeaderTests.testEmptyDayPlaceholderUnderTitle` | covered |
| KBD-07 | Daily: tap below the Meetings list | Caret on the empty line after the list (the CAR-01 case on the daily page) | ui | `CaretTests.testCaretOnATrailingBlankLineUnderAList` | covered |
| KBD-08 | Daily header with an X post card | Header and card draw; links folded | ui | `DailyHeaderTests.testHeaderAndXCard` | covered |
| KBD-09 | Daily pager: swipe to the next day mid-edit | Current note flushed first, caret not carried to the other day, no text lost | ui | `EditorGestureATests.testKBD09_swipingTheDailyPagerMidEditFlushesTheNote` | covered |
| KBD-10 | Page opens with an inline title | Title above the text, body caret placement under it | ui | `NamingTests.test4_InlineTitleForANoteWithNoTitleLine` | covered |
| KBD-11 | Properties panel: edit a property | Frontmatter changes via transformText; body bytes untouched; undo clears | ui | `NotePageTests.testPrivateAndProperties` | covered |
| KBD-12 | Properties panel while the editor holds unsaved typing | Merge, no loss of either (compare-before-write) | ui | `EditorUIRowsATests.testKBD12_propertiesWrittenWhileTypingIsNotSaved` | covered |
| KBD-13 | Icon, cover and tags | Header updates, text unaffected | ui | `NotePageTests.testIconCoverAndTags` | covered |
| KBD-14 | Dynamic Type: Accessibility sizes | Today the text size is a fixed pref (editor.textSize), not UIFontMetrics (bench/editor-sota.md). Pin the target: body scales, markers stay aligned, caret height tracks | ui | target not pinned yet: Dynamic Type accessibility sizes | decision |
| KBD-15 | Dynamic Type: smallest size | Layout does not collapse; hidden runs still zero width | ui | `EditorUIRowsATests.testKBD15_smallestDynamicTypeSizeKeepsTheLayout` | covered |
| KBD-16 | Text size pref 14 / 17 / 22 | Keylines, list columns and checkbox sizes scale together | ui | `EditorUIRowsATests.testKBD16_textSizePrefScalesKeylinesAndColumns` | covered |
| KBD-17 | Light and dark mode switch while editing | Colours update without losing caret or selection; contrast AA (pnpm lint:colors parity) | ui | `EditorUIRowsATests.testKBD17_lightAndDarkSwitchWhileEditing` | covered |
| KBD-18 | Rotation mid-edit (portrait to landscape) | Text width change relayouts embeds (textWidthChanged); caret and scroll position kept on the same line | ui | `EditorUIRowsATests.testKBD18_rotationMidEditKeepsTheCaretLine` | fixed |
| KBD-19 | iPad full screen, Split View and Slide Over | Editor width follows the scene; embeds resize; caret kept | ui | `EditorUIRowsATests.testKBD19_editorWidthFollowsTheScene` | covered |
| KBD-20 | iPad Stage Manager window resize while typing | No text loss, no layout gaps | ui | Stage Manager cannot run on the iPhone simulator | manual |
| KBD-21 | Pull to search while editing | Dragging a block down never opens search | ui | `DailyHeaderTests.testBlockDragDownDoesNotOpenSearch` | covered |
| KBD-22 | Tab bar hides while the editor is focused | Tab bar returns on blur | ui | `PageTests.testTabBarHides` | covered |
| KBD-23 | Outline rail | Jump to heading scrolls and keeps the caret out of hidden runs | ui | `EditorUIRowsATests.testKBD23_outlineJumpScrollsToTheHeading` | covered |
| KBD-24 | Heading fold | Folding hides the section; unfolds when the caret moves into it (HF heading-fold-plugin.test.ts) | ui | `EditorUIRowsATests.testKBD24_headingFoldHidesTheSectionAndUnfoldsWhenTheCaretEntersIt` | fixed |
| KBD-25 | Zoom into a block | Only its lines show; edits inside keep the Markdown of the whole note | ui | `EditorUIRowsATests.testKBD25_zoomIntoABlockKeepsTheWholeNote` | covered |
| KBD-26 | Reduce Motion on | Gliding caret and block spring respect it | ui | Reduce Motion is a system setting | manual |
| KBD-27 | VoiceOver on a hidden-syntax line | Hidden 0.01 pt markers are not read aloud (known unverified, bench/editor-sota.md) | ui | VoiceOver speech cannot be checked | manual |

## BLK: Blocks: select, drag, swipe, hold to link, drag to day

Block-level gestures, outside of the text caret.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| BLK-01 | Swipe a block to select it | Block selected with the action bar; swipe again or tap deselects | ui | `BlockTests.testTapAndSwipeDeselect` | covered |
| BLK-02 | Tap outside clears the block selection | Selection cleared, keyboard stays off | ui | `BlockTests.testTapOutsideClears` | covered |
| BLK-03 | Select a block and Turn into / Date | Applies to the whole block and its children (BlockSelection) | ui | `BlockTests.testSelectTurnIntoAndDate` | covered |
| BLK-04 | Quick action and Delete on a block | Removes the block and its children; one undo restores | ui | `BlockTests.testQuickActionAndDelete` | covered |
| BLK-05 | Select several blocks | Group action applies to all; the order of lines is kept | ui | `EditorUIRowsBTests.testBLK05_aGroupActionAppliesToEverySelectedBlockAndKeepsTheOrder`, `EditorUIRowsBTests.testBLK05b_theSelectionStillPointsAtItsBlocksAfterTurnInto` | fixed |
| BLK-06 | Hold-and-drag a paragraph in the left margin while typing | Block lifts, neighbours spring, drop saves; the text changes once on drop | ui | `EditorUIRowsBTests.testBLK06_holdAndDragInTheMarginWhileTypingMovesTheBlockOnceOnDrop` | covered |
| BLK-07 | Drag a list item with children | Children go with it; indent normalises under a new parent (BM block-move.test.ts 'nests an item dropped among another item's children') | ui | `EditorUIRowsBTests.testBLK07_aListItemTakesItsChildrenAlong`, `EditorUIRowsBTests.testBLK07b_anItemDroppedAmongAnotherItemsChildrenNestsUnderIt` | fixed |
| BLK-08 | Drag a code fence | Whole fence moves, closing fence included | ui | `EditorUIRowsBTests.testBLK08_aCodeFenceMovesWhole` | covered |
| BLK-09 | Frontmatter never moves | Dragging it is refused | ui | `EditorUIRowsBTests.testBLK09_frontmatterNeverMoves` | covered |
| BLK-10 | Drag to the top / bottom of a long note | Auto-scrolls; drop lands in the correct gap; no blank gaps | ui | `EditorUIRowsBTests.testBLK10_dragToTheEdgeOfALongNoteScrollsAndDropsInTheRightGap` | fixed |
| BLK-11 | Drag cancelled (drop outside) | Block returns; nothing changes on disk | ui | `EditorUIRowsBTests.testBLK11_aCancelledDragChangesNothingAndWritesNothing` | covered |
| BLK-12 | Move with Cmd-Opt-Up / Down (Tauri Alt-Arrow) | Swaps with the sibling; stops at edges (BM 'stops at the edges of the parent') | unit | `InlineFormatTests.testHardwareShortcutsReachTheEditor` | covered |
| BLK-13 | Hold a word, pick Link in the block menu | Lens opens; tap a note: the word links, no brackets typed | ui | `HoldLinkTests.testTheMenusLinkRowLinksTheHeldWord` | covered |
| BLK-14 | With the lens open, slide along the line to take more words | The range grows by words | ui | `HoldLinkTests.testSlideAlongTheLineTakesInMoreWords` | covered |
| BLK-15 | Hold on a link, tag, code or frontmatter | Lens does not open (allows) | ui | `EditorUIRowsBTests.testBLK15_aHoldOnALinkTagCodeOrFrontmatterIsNotLinkable` | covered |
| BLK-16 | Drag a task onto a day | Task moves to the day's note (DayDrop) | ui | `DayDropTests.testDragTaskOntoADay` | covered |
| BLK-17 | Drag a paragraph onto a day | Paragraph appended to that day; removed from the source | ui | `DayDropTests.testDragAParagraphOntoADay` | covered |
| BLK-18 | Drop a block onto the same day | No-op | ui | `EditorUIRowsBTests.testBLK18_droppingABlockOnTheSameDayChangesNothing` | covered |
| BLK-19 | Move a section to another note (move branch) | Text removed here, appended there, both saved | ui | `EditorUIRowsBTests.testBLK19_movingASectionToAnotherNoteRemovesItHereAndAppendsThere` | covered |
| BLK-20 | Embedded note, diagram, frame, video, link cards | Draw, resize, tap actions | ui | `EmbedTests.testDiagramsAndFrames` | covered |
| BLK-21 | Page block zoom and actions | Open, zoom, close | ui | `EmbedTests.testPagesZoomAndActions` | covered |

## CON: Concurrency, save and external changes

Save debounce is 800 ms, as Tauri (ARCH), compare-before-write, merge of disk changes line by line.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| CON-01 | Very fast typing | Every character in the final file in order | ui | `EditorUIRowsBTests.testCON01_veryFastTypingKeepsEveryCharacterInOrder` | covered |
| CON-02 | Typing during a save | A keystroke while `io.async` writes: the next flush carries it; the file never has a half text (flush computes base before async) | unit | `EditorContentTests.testCON02_typingDuringASaveNeverLeavesAHalfText` | covered |
| CON-03 | Save under 50 ms on a 23 KB note | `save` metric (Perf) under 50 ms, p95 | ui | `EditorUIRowsBTests.testCON03_savingA23KBNoteTakesUnder50ms` | covered |
| CON-04 | Save 5,000-line note | Under 50 ms off the main thread; typing not blocked | ui | `EditorUIRowsBTests.testCON04_savingA5000LineNoteStaysOffTheMainThread` | covered |
| CON-05 | Typing while a Cloud change for the same note arrives | Disk merge line by line, both lands; caret keeps its place (mergeFromDisk) | unit | `EditorContentTests.testCON05_aCloudChangeWhileTypingLandsBoth` | covered |
| CON-06 | Cloud change to the same line as the typed edit | Native keeps both versions in the note, mine first (a deliberate difference from Tauri, which parks the conflict and asks, NS 'a clash keeps saving mine and parks theirs') | unit | `EditorContentTests.testCON06_aCloudChangeOnTheTypedLineKeepsBothVersions` | covered |
| CON-07 | Cloud change arrives, no unsaved typing | Page reloads in place, caret and scroll kept (reloadKeepingPlace) | unit | `EditorContentTests.testCON07_aChangeWithNoTypingReloadsInPlace` | covered |
| CON-08 | Cloud touch with identical content | Ignored; no reload, no scroll jump (disk == base) | unit | `EditorContentTests.testCON08_aTouchWithIdenticalContentIsIgnored` | covered |
| CON-09 | External file change mid-composition | Deferred until commit | ui | `EditorUIRowsBTests.testCON09_anExternalChangeMidCompositionWaitsForTheCommitThenLands` | covered |
| CON-10 | External deletion of the open file | Reads as empty, page leaves the note; typing does not write the file back on other devices (note in NoteEditor.swift:572) | unit | `EditorContentTests.testCON10_anExternalDeletionDoesNotWriteTheFileBack` | covered |
| CON-11 | External rename or move while editing | Retire notification flushes first and stops writing to the old path; revive on failure | unit | `EditorContentTests.testCON11_aRetiredEditorSavesFirstAndStopsWriting` | covered |
| CON-12 | Delete the whole note's contents (select all, delete) | Empty file saved once; no re-seed on next open unless start-with-bullet; undo restores everything | unit | `EditorContentTests.testCON12_selectAllDeleteSavesEmptyOnceAndUndoRestores` | covered |
| CON-13 | Empty note stays empty after open and close | No file written for an untouched seed | ui | `WritingTests.testUntouchedStaysEmpty` | covered |
| CON-14 | Two devices edit the same note offline | Sync keeps this device's bytes when both changed (CloudFileSyncTests.testChangedHereAndThereKeepsThisDevicesBytes) and the editor shows them after reload | ui | `EditorUIRowsBTests.testCON14_afterBothDevicesChangedTheEditorShowsThisDevicesBytes` | covered |
| CON-15 | Agent writes to the file while the owner types | Merge; ink mark appears for the added lines | ui | `EditorUIRowsBTests.testCON15_anAgentWritingWhileTheOwnerTypesMergesAndInksTheAddedLines` | covered |
| CON-16 | Sync page connect and disconnect while a note is open | Editor stays usable, no lost text | ui | `SyncTests.testConnectSyncDisconnect` | covered |
| CON-17 | Autosave at 800 ms after the last key, not per key | Burst typing yields one write | unit | `EditorContentTests.testCON17_aBurstOfKeysIsOneWrite` | covered |

## SHP: Content shapes

Edge files for load, edit and save. Each: opens, caret works, one edit round trips, no crash.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| SHP-01 | Empty file | See MD; caret at 0, placeholder | ui | `EditorUIRowsATests.testSHP01_emptyFile` | covered |
| SHP-02 | Only a newline `\n` | Caret at 0 on the first empty line; second line empty after Return | unit | `EditorContentTests.testSHP02_onlyANewline` | covered |
| SHP-03 | Only whitespace `   ` | Treated as empty for seeding (unseeded regex) but never rewritten on open | unit | `EditorContentTests.testSHP03_onlyWhitespaceIsNeverRewrittenOnOpen` | fixed |
| SHP-04 | File without a trailing newline | Open, type at the end, save: no newline invented | unit | `EditorContentTests.testSHP04_aFileWithoutATrailingNewlineGetsNoneInvented` | covered |
| SHP-05 | CRLF file | Edit one line: all other line endings stay `\r\n` | unit | `EditorContentTests.testSHP05_crlfEditKeepsTheOtherEndings` | fixed |
| SHP-06 | Tabs-indented lists | New nested items use tabs | unit | `EditorContentTests.testSHP06_07_newNestedItemsUseTheNotesIndent` | covered |
| SHP-07 | Spaces-indented lists (2 and 4) | New nested items use the note's width (indentUnit) | unit | `EditorContentTests.testSHP06_07_newNestedItemsUseTheNotesIndent` | covered |
| SHP-08 | Frontmatter only | Properties panel shows; body caret below | ui | `EditorUIRowsATests.testSHP08_frontmatterOnly` | covered |
| SHP-09 | Frontmatter with unknown YAML (anchors, multiline) | Preserved byte-exact when only the body changes | unit | `EditorContentTests.testSHP09_unknownYamlSurvivesABodyEdit` | covered |
| SHP-10 | 1-character note | Backspace to empty, retype | unit | `EditorContentTests.testSHP10_backspaceToEmptyAndRetype` | covered |
| SHP-11 | 10,000-character single line | See MD | ui | `EditorUIRowsATests.testSHP11_tenThousandCharactersOnOneLine` | covered |
| SHP-12 | 5,000-line note | See MD | ui | `EditorUIRowsATests.testSHP12_fiveThousandLines` | fixed |
| SHP-13 | 8-level nested lists `- a\n\t- b\n\t\t- c ...` | Marker column per level is stable; Shift-Tab climbs back one at a time; Return on an empty item at level 8 goes up to 7 | unit | `EditorContentTests.testSHP13_eightLevelsNestAndClimbBackOneAtATime` | covered |
| SHP-14 | Mixed markers `-`, `*`, `+` | Each Return keeps its own marker | unit | `EditorContentTests.testSHP14_eachReturnKeepsItsOwnMarker` | covered |
| SHP-14b | Return at the end of a folded bullet (`+ `) | The new bullet goes under the lines it hides, which stay its own | unit | `EditorContentTests.testSHP14b_returnAfterAFoldedBulletLeavesItItsChildren` | fixed |
| SHP-15 | Very long word with no spaces (URL, 500 chars) | Wraps by character; caret movement works | ui | `EditorUIRowsATests.testSHP15_aVeryLongWordWrapsByCharacter` | covered |
| SHP-16 | Lines of only `---` / `***` / `___` | Rendered as dividers; frontmatter detection only at the very top | unit | `EditorContentTests.testSHP16_dividersAndFrontmatterOnlyAtTheTop`, `EditorUIRowsBTests.testSHP16b_aDividerDrawsAHairlineAndShowsItsMarksOnTheCaretLine` | covered |
| SHP-17 | Note starting with a blank line then `# Title` | Inline title logic finds the title (IT hasTitleLine 'behind blank paragraphs only') | unit | `EditorContentTests.testSHP17_aTitleBehindBlankLinesIsFound` | covered |
| SHP-18 | Note with a leading BOM | Loaded without a visible char; saved without doubling | unit | `EditorContentTests.testSHP18_aLeadingBomIsNotShownOrDoubled` | covered |
| SHP-19 | Non-UTF-8 file | Vault.read returns empty or fails safe: the editor does not overwrite it with an empty save | unit | `EditorContentTests.testSHP19_aNonUtf8FileIsNotOverwrittenByAnEmptySave` | covered |

## TXT: Text content: emoji, accents, scripts

Offsets are UTF-16; grapheme operations must not split.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| TXT-01 | Emoji in a bullet `- 😀\|` + Return | `- 😀\n- \|` | unit | `EditorContentTests.testTXT01_to04_graphemesSurviveReturnAndBackspace` | covered |
| TXT-02 | ZWJ sequence at a line end + Return | Sequence intact; new item starts clean | unit | `EditorContentTests.testTXT01_to04_graphemesSurviveReturnAndBackspace` | covered |
| TXT-03 | Skin tone emoji `👍🏽\|` + Backspace | Whole emoji deleted | unit | `EditorContentTests.testTXT01_to04_graphemesSurviveReturnAndBackspace` | covered |
| TXT-04 | Flag emoji `🇮🇹\|` + Backspace | Whole flag deleted | unit | `EditorContentTests.testTXT01_to04_graphemesSurviveReturnAndBackspace` | covered |
| TXT-05 | Combining accents `é` in a heading | Heading prefix reveal and selection ranges stay aligned (no off-by-one with the composed width) | unit | `EditorContentTests.testTXT05_aCombiningAccentInAHeadingKeepsRangesAligned` | covered |
| TXT-06 | Precomposed vs decomposed `é` vs `é` | Saved exactly as typed; find matches both | unit | `EditorContentTests.testTXT06_precomposedAndDecomposedAreSavedAsTyped` | covered |
| TXT-07 | Arabic paragraph, Return and bullets `- مرحبا\|` | Bullet marker mirrored to the right; Return continues; caret right | ui | `EditorUIRowsATests.testTXT07_arabicBulletReturnAndCaret` | covered |
| TXT-08 | Hebrew with numbers and punctuation | Bidi order stable; selection handles correct | ui | `EditorUIRowsATests.testTXT08_hebrewWithNumbersAndPunctuation` | covered |
| TXT-09 | Mixed Latin and Arabic in a link `[[Café مرحبا]]` | Picker and caret ok | ui | `EditorUIRowsATests.testTXT09_wikiLinkWithLatinAndArabic` | covered |
| TXT-10 | CJK text in a heading and task | Line height right; wrap by character | ui | `EditorUIRowsATests.testTXT10_cjkInAHeadingAndATask` | covered |
| TXT-11 | CJK composition (IME) in a task | See IME | ui | `EditorUIRowsATests.testTXT11_cjkCompositionInATask` | covered |
| TXT-12 | Tag and wikilink with non-ASCII `#città`, `[[Zürich]]` | Pill and link detected | unit | `EditorContentTests.testTXT12_nonAsciiTagsAndLinksOpenTheirPickers` | covered |
| TXT-13 | Zero-width space and NBSP in text | Kept, not stripped; `- ` with an NBSP is not a list marker | unit | `EditorContentTests.testTXT13_zeroWidthAndNbspAreKeptAndNbspIsNotAMarker` | covered |
| TXT-14 | Right-to-left override characters | Not interpreted; shown inline; no layout bleed | ui | `EditorUIRowsATests.testTXT14_rightToLeftOverrideCharacters` | covered |

## LIF: Lifecycle and no lost text

The note must be on disk after any exit. flush() runs on blur/disappear; the 800 ms debounce is the only gap.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| LIF-01 | Background the app 100 ms after typing | Flush on scene-phase change; text on disk | ui | `EditorUIRowsBTests.testLIF01_backgroundingTheAppFlushesTypedTextAtOnce` | fixed |
| LIF-02 | App killed 100 ms after typing (force quit) | At most the last 800 ms may be lost; document and measure; a flush at keyboard dismiss and on background narrows it | ui | `EditorUIRowsBTests.testLIF02_theLossWindowOfAKillIsTheAutosaveDelay`, `EditorUIRowsBTests.testLIF02b_dismissingTheKeyboardFlushesTypedText` | fixed |
| LIF-03 | Low-memory termination while editing | Same as kill; relaunch opens the note with the saved text and no corruption (atomic write) | ui | `EditorUIRowsBTests.testLIF03_aKillMidEditLeavesTheSavedTextWholeAndNoTempFile` | covered |
| LIF-04 | Navigate back right after typing | dismantleUIView flushes (NoteEditor.swift:403) | ui | `EditorUIRowsBTests.testLIF04_leavingTheNoteRightAfterTypingFlushes` | covered |
| LIF-05 | Switch note via link right after typing | Previous note flushed first | ui | `EditorUIRowsBTests.testLIF05_openingALinkRightAfterTypingFlushesThePreviousNoteFirst` | covered |
| LIF-06 | Rename while editing | Retire then flush, then write at the new path | unit | `EditorContentTests.testLIF06_aRenameFlushesThenStopsWritingToTheOldPath` | covered |
| LIF-07 | Phone call interruption mid-edit | State intact on return | ui | `EditorUIRowsBTests.testLIF07_aPhoneCallInterruptionKeepsTheEditAsItWas` | covered |
| LIF-08 | Lock the screen with the keyboard up | Caret and text restored on unlock | ui | `EditorUIRowsBTests.testLIF08_lockingTheScreenWithTheKeyboardUpRestoresCaretAndText` | covered |
| LIF-09 | Share extension writes while the app is backgrounded | Change merged on foreground | ui | `EditorUIRowsBTests.testLIF09_aShareWrittenWhileBackgroundedMergesOnForeground` (the extension's write and App Group signal, drained on foreground) | covered |
| LIF-10 | Disk full during save | Save fails safely; text stays in the editor; retried on the next edit (Tauri retains the edit, NS 'keeps newer typing when a body transform write fails') | unit | `EditorContentTests.testLIF10_aFailedSaveKeepsTheTextAndTheNextEditWritesAll` | fixed |
| LIF-11 | Crash recovery: temp file left by an atomic write | Never opened as a note; cleaned | unit | `EditorContentTests.testLIF11_anAtomicWriteLeavesNoTempFileAndATempFileIsNotANote` | covered |

## AGT: Agent ink and performance budget

What agents wrote while away, plus the budgets this matrix is held to.

| ID | Case | Expected (spec ref) | Test kind | Test | Status |
|---|---|---|---|---|---|
| AGT-01 | Away card on today | "While you were away" card with the run; mark under the lines the run wrote | ui | `AgentInkTests.testAwayCardAndMarkWhy` | covered |
| AGT-02 | Keep an agent mark | Mark disappears, text stays | ui | `EditorUIRowsBTests.testAGT02_keepingAnAgentMarkRemovesTheMarkAndKeepsTheText` | covered |
| AGT-03 | Typing in an inked line | Mark tracks the edited line or disappears when the line no longer matches; room under the line is kept | ui | `EditorUIRowsBTests.testAGT03_typingInAnInkedLineDropsOrTracksTheMarkAndKeepsRoomConsistent` | covered |
| AGT-04 | Agent line deleted by the owner | Mark removed, no stray room | unit | `EditorContentTests.testAGT04_deletingAnAgentLineRemovesItsMarkAndRoom` | covered |
| AGT-05 | Ink room under a line with the caret on it | Caret and reveal do not collide with the mark (room 48 pt) | ui | `EditorUIRowsBTests.testAGT05_theInkRoomKeepsTheCaretLineClearOfTheMark` | covered |
| AGT-06 | keystroke_work p95 under 8 ms | bench/results.md budget; fails the matrix when above | ui | `EditorUIRowsBTests.testAGT06_keystrokeWorkP95IsUnder8ms` | covered |
| AGT-07 | Note open to first frame under 300 ms | `note_open` metric | ui | `EditorUIRowsBTests.testAGT07_aNoteOpensToItsFirstFrameInUnder300ms` | covered |
| AGT-08 | Scroll hitches on a 23 KB and a 200 KB note | No dropped frames over 2 in a pass | ui | `EditorScrollTests.testLongNoteScrollsWithoutJumpsOrGaps` | covered |

## Spec conflicts found (Tauri vs native)

1. Hardware Tab and Shift-Tab: Tauri indents and lifts list items; native has no Tab binding (only Cmd-] and Cmd-[, `NoteChrome.swift` shortcuts), so Tab inserts a literal tab. Rows TAB-01, TAB-12 (table).
2. Numbered lists: Tauri numbers by position; native writes numbers into the text and `continueList` only emits n+1 without renumbering (`NoteEditor.swift:1449-1457`). Rows RET-18, BSP-09, LST-01.
3. Return at the start of a non-empty list item: native compares the text before the caret to the bare marker and takes the "empty item" branch, deleting the marker (`NoteEditor.swift:1440-1447`); Tauri adds an empty item above. Row RET-07.
4. Return in a quote or callout: native has no continuation branch (`continueList` knows lists and headings only); Tauri keeps the new line in the quote. Rows RET-29, RET-31, RET-32.
5. Backspace at the start of a heading or quote: Tauri unsets the block (MW `backspaceUnsetHeading`); native deletes one character of the revealed prefix. Rows BSP-10, BSP-12.
6. Shift-Return in a list: Tauri inserts a soft break (KB `Shift-Enter`); UIKit sends a plain newline, so native continues the list. Row RET-41.
7. Shortcuts differ: Tauri Cmd-Shift-7/8/9 are ordered, bullet and checkbox lists, native binds 7 bullets, 9 numbered, Cmd-Shift-L checklist; Tauri Mod-1..6 headings vs native Cmd-Opt-1/2/3/0; Tauri Alt-Arrow moves blocks vs native Cmd-Opt-Arrow; Mod-. fold has no native binding. Rows LST-15, LST-16.
8. External change on the same line as unsaved typing: Tauri parks a conflict and asks (keep mine, load theirs, keep both, NS); native `mergeFromDisk` merges with `newer: .ours` silently. Row CON-06.
9. Save debounce: 800 ms on both (`scheduleSave`).
10. Table Return, Tab and Backspace: Tauri tables are nodes (cell navigation with Tab, no row splitting); native edits the GFM text, so Return and Tab can break a table. Rows RET-37, TAB-12, BSP-19.
