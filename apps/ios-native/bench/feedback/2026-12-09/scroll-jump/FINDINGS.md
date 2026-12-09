# Editor scroll: blank gaps and jumps to the top (0.2.3 device feedback)

Mario's recording (`native-023-editor-scroll.mp4`, stills `strip_01..05.png`):
scrolling a long project note (properties panel, long bullet lists with date
pills, numbered lists, headings, links), blank stretches open inside the text
and the blocks under them are drawn too low, then snap into place; several
times the page goes back up to the title and properties by itself.

## How it was debugged

- Synthetic note of the same shape: `bench/make-scroll-vault.py` (14
  properties, 154 lines, six `##` sections, bullets with two date pills and a
  wiki link each, nested bullets, numbered sub-lists, a link card, prose).
- A scroll probe in the editor, on with `-KoreScrollProbe YES`
  (`KoreNative/Perf/ScrollProbe.swift`), printing `[kore-native] scroll_*`:
  every frame's offset, content size, TextKit's laid-out extent, viewport and
  the tallest blank stretch on screen; every offset jump nobody's finger made
  (with the caller); content size, inset and exclusion-path changes; whole-note
  `ensureLayout` passes; note loads and editor rebuilds.
- `-KoreScrollProbeSyncPath <path>` posts "this note changed on disk" every
  2 s, which is what Kore Cloud sends after every run, and a server answering
  500 makes it run (and retry) often.
- UI test `KoreNativeUITests/EditorScrollTests`: slow drags down, a real change
  to the file mid-note, flings down, flings and drags back to the top; it reads
  the probe log and fails on jumps, extra reloads or rebuilds, blank stretches
  and content-size swings.

## Causes

### 1. Every "note changed" notice reloaded the whole note (the jumps)

`NoteEditor.Coordinator` reloaded on every `koreNoteChangedOnDisk` for its
path when nothing was waiting to be saved, without checking that the file
actually differed from what the page shows. Sync posts that notice for notes it
only touched or rewrote with the same text (a pull of our own push, a retried
run). Each reload replaced the whole text storage: TextKit 2 threw away its
layout (everything off screen back to estimates, hence the blank stretches and
late-placed blocks) and the page moved under the finger.

Before, in the test run (one real change, sync notices every 2 s):

```
[kore-native] scroll_note_load Projects/Flat Hunt.md offset=2512.0   (x45 in one run)
[kore-native] scroll_offset_jump 314 -> 613 tracking=0 decel=0 by=… UITextView
```

### 2. The room under the title flapped between 68.76 and 68.7599999

The properties panel sits in an exclusion path under the title line. Its top
was recomputed from the laid-out title on every layout pass and compared
exactly, and floating-point noise made it "change". Every new exclusion path
invalidates the layout of the whole note, mid-scroll:

```
[kore-native] scroll_exclusion Optional((0.0, 68.75999999999999, 380.0, 695.67)) -> Optional((0.0, 68.76, 380.0, 695.67)) offset=87.67
[kore-native] scroll_content_size 12711 -> 12412 offset=88 tracking=1
[kore-native] scroll_ensure_layout edits=0 usage_before=12280
```

The page's height dropped by 300 pt in one frame while the finger was on it.

### 3. Every frame of scrolling re-measured the SwiftUI header and footer

UIKit lays a scroll view out on every frame of a scroll. `NoteTextView`'s
`layoutSubviews` measured the header (properties panel) and the footer
(backlinks, On this day) with `sizeThatFits`, walked TextKit to the text's
end, set the insets and the exclusion again, and queued one more async check,
every frame. On a phone that costs frames; TextKit then lays the lines
entering the viewport out late, at their estimated place, which is the
"drawn low, then snaps" in the recording. (The simulator is fast enough to
hide the visual gap: its probe never saw a blank stretch over 8 pt, before or
after. The causes above show in its log either way.)

### Ruled out

- The representable being recreated: `scroll_make_view` once per open, before
  and after.
- The tab bar hiding on scroll: the editor ignores the bottom safe area, its
  bounds never change while scrolling (no inset or size lines mid-scroll).
- Custom fragments (date pills, list markers, link cards) measured late: they
  take their height from paragraph styles set when the line is styled;
  `MarkerFragment` only draws, and no `scroll_content_size` change lines up
  with one coming on screen.
- Opening the note: the two `0 -> -62 -> 0` lines at open are UIKit settling
  the inset under the navigation bar before the first frame.

## Fixes

1. A notice for a file whose text equals what the page shows is ignored
   (`scroll_disk_change_ignored`). A real change reloads and puts the page back
   where the reader was (`reloadKeepingPlace`).
2. The room under the title is on whole pixels before it is compared and set.
3. `layoutSubviews` measures the header and footer only when something they
   depend on changed (size, an edit, the content height, or `chromeChanged()`
   from the header's own geometry change, backlinks, embeds, the title line);
   a frame of scrolling only moves the outline rail, the zoom bar and the caret.

After, same test: 1 open + 1 reload for the real change (offset kept at 2512),
43 notices ignored, 1 exclusion set, no whole-note relayout while scrolling,
no jump after the first drag, no blank stretch, no content-size swing.

Videos: `bench/video/v30-scroll-before.mp4`, `bench/video/v30-scroll-after.mp4`
(the same test run, fixes off and on). Probe logs: run the test, the log is
`<vault>/.scroll-probe.log`.

## Not fixed here

- The test run also reports `Critical process KoreWidgets crashed`: the widget
  extension asserts in `AddToTodayControl.body` on the iOS 27.2 simulator
  (crash reports since 2026-12-07). Unrelated to the editor; every assertion
  of the scroll test passes.
