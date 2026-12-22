# Tutto istantaneo: Kore Native's speed targets and the gate that keeps them

Goal: every gesture in Kore Native feels instant, and stays that way build
after build. This page names each target, says exactly what starts and stops
its clock, gives today's numbers next to Kore Tauri's, and points at the
budgets the release gate enforces (`bench/perf-budgets.json`).

## Read this first: simulator numbers

Everything here is measured on the iOS Simulator (iPhone 17 Pro, iOS 27.2,
UDID `9C39DD6E-A4E2-4167-AF0B-FF90F3026110`, Apple Silicon Mac), Release
build, synthetic 5k vault (`bench/make-bench-vault.py`). These are **ratios, not iPhone timings**: they
compare one build with the next, and Native with Tauri on the same simulator.
Three things on the simulator differ from a phone:

- **Pre-main is about 1.4 s.** Before `main()` the simulator's dyld loads
  about 2,000 images, 0.75 ms each with no single slow one (traced with
  `DYLD_PRINT_LIBRARIES`). A phone loads from the shared cache in a fraction
  of that. So cold launch has two rows: process start (what the simulator
  shows) and `main()` to first frame (the part the app runs, the same work on
  a phone).
- **The display runs at 60 Hz.** The simulator's display link never goes
  past 60 fps, even with `CADisableMinimumFrameDurationOnPhone` (now set in
  `project.yml`, so a ProMotion iPhone gets 120 Hz frames). A 95th
  percentile frame of 16.7 ms means every frame was on time; the 120 fps
  target (8.4 ms frames) can only be checked on a device.
- **Absolute numbers move with the Mac's load.** The gate always uses the
  same device, the same Release configuration and the same vault, holds the
  machine lock (`scripts/heavy`) for the whole run, and refuses a run during
  which another build of the app got installed.

## Targets and how each is measured

The app prints `[kore-native] <name> <ms>` lines; with the launch argument
`-KorePerfBench YES` it also prints the bench-only lines below
(`KoreNative/Perf/PerfBench.swift`). `korenative://` links drive each step.

| Target | Clock starts | Clock stops | Probe |
|---|---|---|---|
| Cold launch < 0.5 s | process start (`Perf.msSinceProcessStart`, the kernel's start time) | first frame after the root view appears (one-shot display link) | `launch_first_frame`; `launch_main` marks `main()`; `launch_first_note` is Today's note loaded |
| Note open < 50 ms | the open request (`OpenNote`, the tap or `korenative://open?path=`) | the display refresh after the frame that shows the note | `note_open_frame` (`note_open` stops when the editor is filled, before the frame) |
| Search < 30 ms | the words change in global search (`korenative://search?q=`) | the frame after the results are set | `search_results` |
| Scrolling at 120 fps, no main-thread task > 50 ms | `korenative://bench?do=scroll&secs=4`: 40 pt per frame down then up the 300 KB note | end of the drive | `scroll_frame_p95`, `scroll_fps`, `scroll_stall_max` |
| Typing at 120 fps, no main-thread task > 50 ms | `korenative://bench?do=type&n=120`: 120 characters typed then deleted, one per frame, mid 300 KB note, through the text view's delegate as a keyboard would | end of the drive | `type_frame_p95`, `type_stall_max`, `keystroke_work` (main-thread work per key) |
| Main-thread stalls | a run-loop observer: every stretch between waking and sleeping | | `main_stall <ms>` for stretches over 50 ms |
| CPU and RAM vs Tauri | see "Native vs Tauri" | | `footprint`, `ps` CPU time |

## The gate

```bash
scripts/heavy apps/ios-native/scripts/perf-gate.sh            # build Release, measure, compare
scripts/heavy apps/ios-native/scripts/perf-gate.sh --lower    # same, then lower any budget it beat
```

`scripts/release-gate.sh` runs it as step 6 (`bench/release-gate.md`). It
builds Release into `build-perf` (incremental), reuses a cached copy of the
5k vault, installs the app, clears the app's saved settings (a UI test run
on the same simulator leaves its choices behind; Tasks left on Projects
made every note open 300 ms slower) and measures:

1. Launch 0 warms the install and waits for the meaning index to be complete
   (the app keeps it per vault path and note date, so after the first run it
   is seconds). Launches 1 to 5 are timed.
2. One session: 8 s settle, idle memory and 10 s of idle CPU, then 5 rounds of
   opening a small note, the 20 KB note and the 300 KB note, the scroll and
   typing drives in the 300 KB note (with the CPU seconds of typing), 8
   searches (the first, which opens the sheet, is dropped), peak memory over
   the session.
3. Medians against `bench/perf-budgets.json`. Over budget, it measures once
   more and keeps the better median per metric.

It refuses a run during which another build of the app was installed over
its own, or the settings came back, and measures again. Run time: about 130
s of measuring for a pass, 255 s when a budget is missed and it measures a
second time, plus the build: 265 s in all for the example pass below.
`--lower` sets a budget to the target where the median meets it, else to
the median plus the file's `noise` allowance (15%, so a rerun of the same
build passes), and only ever writes a lower number. Never raise a budget to
get green.

The Tauri comparison takes longer (a Tauri install with its own vault and
WebKit processes) and needs one tap in Tauri, so it is a separate script.
Run it once per Native build:

```bash
scripts/heavy apps/ios-native/bench/perf-compare-tauri.sh [Kore Native.app] [runs]
```

## Today's numbers (2026-12-22)

82d6eac5d (0.3.44 and the speed log), two runs of `perf-gate.sh --lower` on
the same build. The Mac was still loaded during run 1's cold launches.

| Metric | Target | Run 1 | Run 2 | Budget |
|---|---|---|---|---|
| Cold launch, process start to first frame | 500 ms | 1,850 ms | 1,767 ms | 2032.0 |
| Cold launch, `main()` to first frame | 500 ms | 437 ms | 422 ms | 500 |
| Cold launch, process start to the note list |  | 1,716 ms | 1,615 ms | 1856.7 |
| First open of the 5,000 note vault |  | 2,814 ms | 2,362 ms | 2715.8 |
| Note open, small note | 50 ms | 104 ms | 95 ms | 109.8 |
| Note open, 20 KB | 50 ms | 99 ms | 101 ms | 113.8 |
| Note open, 300 KB | 50 ms | 106 ms | 110 ms | 122.5 |
| **Search, words to results on screen** | 30 ms | 42 ms | 43 ms | 30 |
| Scroll 300 KB, longest main-thread stretch | 50 ms | 12 ms | 7 ms | 50 |
| Typing 300 KB, 95th percentile frame | 8.4 ms | 16.7 ms | 16.7 ms | 19.2 |
| Typing 300 KB, longest main-thread stretch | 50 ms | 74 ms | 35 ms | 50 |
| Typing 300 KB, main-thread work per key, p95 | 8.4 ms | 1.9 ms | 1.9 ms | 8.4 |
| Daily: swipes, scroll and typing, frames missed | 0 | 0 | 0 | 0 |
| Memory, idle after launch |  | 56 MB | 58 MB | 64.4 |
| Memory, peak in the session |  | 91 MB | 90 MB | 103.5 |
| CPU seconds, typing 120 keys and deleting them |  | 1.7 s | 1.7 s | 2.0 |
| Tap to caret, short note, first keyboard |  | 125 ms | 125 ms | 143.3 |
| Tap to caret, short note, later keyboards |  | 103 ms | 42 ms | 107 |
| Tap to caret, 300 KB, first keyboard |  | 148 ms | 161 ms | 169.8 |
| **Tap to caret, 300 KB, later keyboards** |  | 41 ms | 39 ms | 30 |
| **Kore's part of the first tap, short note** |  | 23.9 ms | 24.7 ms | 12.5 |
| **Kore's part of a later tap, short note** |  | 0.68 ms | 0.69 ms | 0.6 |
| **Kore's part of the first tap, 300 KB** |  | 18.0 ms | 18.8 ms | 14.5 |

The rows in bold are over budget. The speed log is not why: on a CI machine the
build without it (6a3035311) and with it took turns, twice each, and came out
alike on all five (search 75 to 78 ms without, 74 to 82 with). A bench run
records but writes no file, so the log's write, off the main thread and at most
every 30 s, is not in that comparison. The later taps in a short note fall in two
groups, about 40 and about 110 ms, so their median says little: that budget
stays at 107, by hand, where `--lower` proposed 47.9.

## The first pass (2026-12-14)

"Before" is HEAD 610e32545 with only the probes added; "after" is the same
plus the fixes below. Both from clean `git archive HEAD` copies (no other
session's edits), measured through `perf-gate.sh` on the same simulator
with fresh settings. Medians of 5 launches, 5 opens of each note, 8
searches; "after" is the example pass run below.

| Metric | Target | Before | After | Budget then |
|---|---|---|---|---|
| Cold launch, process start to first frame | 500 ms | 1,949 ms | 1,890 ms | 2143.1 |
| Cold launch, `main()` to first frame | 500 ms | 527 ms | 479 ms | 500 |
| Cold launch, process start to Today's note | 500 ms | 1,949 ms | 1,890 ms | 2143.2 |
| Cold launch, process start to the note list |  | 1,961 ms | 1,918 ms | 2173.6 |
| Note open, small note | 50 ms | 177 ms | 126 ms | 144.8 |
| Note open, 20 KB | 50 ms | 140 ms | 126 ms | 137.1 |
| Note open, 300 KB | 50 ms | 557 ms | 521 ms | 594.0 |
| Search, words to results on screen | 30 ms | 158 ms | 23 ms | 30 |
| Scroll 300 KB, 95th percentile frame (fps) | 8.4 ms | 16.7 ms (59.5) | 16.7 ms (59.5) | 19.2 |
| Scroll 300 KB, longest main-thread stretch | 50 ms | 27 ms | 21 ms | 50 |
| Typing 300 KB, 95th percentile frame (fps) | 8.4 ms | 49.2 ms (29.1) | 39.1 ms (30.0) | 45.0 |
| Typing 300 KB, longest main-thread stretch | 50 ms | 43 ms | 28 ms | 50 |
| Typing 300 KB, main-thread work per key, p95 | 8.4 ms | 25 ms | 16.0 ms | 18.4 |
| Memory, idle after launch |  | 71 MB | 71 MB | 80.5 |
| Memory, peak in the session |  | 101 MB | 99 MB | 111.6 |
| CPU, 10 s idle | 1% | 0.0% | 0.1% | 1 |
| CPU seconds, typing 120 keys and deleting them |  | 7.7 s | 5.3 s | 6.1 |

With Tasks left on its Projects view (a user's choice, or what a UI test
leaves behind), opening a note cost about 440 ms before and about 280 ms
after (12 opens each, small and 20 KB notes alternating), against about
125 ms with Tasks on Today. Idle memory with Tasks on Projects is about
186 MB.

The first open of a session (cold caches, the first editor) is about 200 ms
for the small note; the median leaves it out.

## What changed, and why

Each fix was found by timing laps inside the open (`lap_*` lines, with
`-KorePerfBench YES`) and attributing the main thread with `sample` on a
Release build.

1. **Search waited 120 ms before it searched.** Global search slept 120 ms
   after each keystroke before querying. A newer keystroke already cancels
   the task, and SQLite's query is interrupted with it, as All notes' search
   does. The sleep is gone: 158 to 21 ms. (`UI/GlobalSearch.swift`)
2. **Every redraw of the app's root redrew every tab.** All three tabs
   stay alive, and each root redraw (opening a note switches tab and pushes
   on the Notes stack) handed them a new `openNote` and `openSearch` action.
   Every screen that reads them redrew, the Tasks list with all its rows.
   Actions from the same stack now compare equal. Tasks on Projects: 440
   to 280 ms a note open. (`UI/OpenNote.swift`, `UI/GlobalSearch.swift`,
   `App/KoreNativeApp.swift`)
3. **Leaving a note scanned all of it for its title.** `TitleRename.title`
   split the whole body into lines to find the first non-blank one, on the
   main thread as the previous note left. It walks lines from the top now
   and stops at the first non-blank one, same result. (`UI/TitleRename.swift`)
4. **Every date in a list made a new DateFormatter.** `DatePrefs` built one
   per call, and a result list or note list asks for dozens per redraw. One
   formatter per pattern now, made once, behind a lock, on the current time
   zone as it changes. (`Vault/DatePrefs.swift`)

## Still over target on 2026-12-14, and why

- **Note open (126 ms small, 126 ms 20 KB, 521 ms 300 KB; target 50 ms).**
  Laps for a small note: about 45 ms from the request to the editor view
  being made (SwiftUI pushing the note screen inside the root view), 5 to
  20 ms to read, style and fill it, 15 ms to the screen's `onAppear`, 40 to
  55 ms to the next run-loop turn (header, fields and footer hosting
  controllers laid out), then the frame. For the 300 KB note, styling the
  whole note (`MarkdownStyler.restyleAll`, about 115 ms), TextKit
  processing that edit (about 100 ms) and laying out the whole note (about
  200 ms) all come before the first frame.
  The whole-note layout is there on purpose: it settles the page height
  before anyone scrolls. Tried and reverted today: judging "near the end"
  by characters instead of laid-out height skipped it (300 KB open 557 to
  353 ms) but let the page height grow while scrolling; running it on the
  frame after the first kept 516 ms and let it land under a finger already
  dragging (`EditorScrollTests`: 7,747 to 12,141 pt at the first drag). The
  way through is laying out the rest of the note in slices across frames
  with the height kept stable meanwhile, which is a change to how the page
  is measured, not a tweak.
  Also next: style only what the first screen shows before the frame, and
  find what else redraws the Tasks list on a note open (280 ms with Tasks
  on Projects, against 125 ms with Tasks on Today).
- **Cold launch (1.89 s on the simulator, 479 ms from `main()`).** Pre-main
  is the simulator's dyld (see above). From `main()`: 7 ms app init, 31 ms
  to the vault open, 217 ms to the first editor (the root and Today screen
  built), 22 ms to fill Today's note, 215 ms for the first frame's layout
  and commit, in one main-thread stretch of about 500 ms.
- **Typing in the middle of the 300 KB note (18 ms of work per key, 30
  fps).** Each key makes UIKit scroll to the caret, which relays out the
  viewport and recreates its layout fragments (`EditorLayout`'s fragment
  factory copying attributed substrings), about two thirds of the work; the
  edit itself is the rest. Short notes are unaffected.
- **120 fps.** Cannot be shown on the simulator (60 Hz). Every scroll frame
  is on time at 60 Hz.

## Native vs Tauri

Run `bench/perf-compare-tauri.sh <Kore Native.app> 3` once per build,
holding the heavy lock (about 6 minutes, so it is not in the gate). It
installs Native and the Tauri 0.212.0 simulator build (built from a
scratch `git archive origin/master`, as `perf-vs-tauri.md` describes) on
the same simulator and the same synthetic 5k vault, launches each 3 times
cold and reads the processes' memory and CPU from the host (Tauri's count
includes its WebKit processes).

2026-12-14, final build, medians of 3:

| Metric | Native | Tauri 0.212.0 | Native / Tauri |
|---|---|---|---|
| RAM 15 s after launch | 72 MB | 210 MB | 0.34x |
| CPU seconds, first 15 s | 8.2 s | 3.7 s | 2.2x |
| CPU idle, the 20 s after that | 0.10% | 0.05% | both near zero |

Native's first 15 s CPU is higher because it does more in them: it loads
the note list (125 ms), the meaning index (199 ms, nothing to embed),
backlinks (432 ms) and tasks (588 ms) on a warm launch, in the background,
where Tauri loads those when their screens open.

Note open and search, from `perf-vs-tauri.md` (2026-12-13, same simulator,
same vault; Tauri timed in its webview):

| Metric | Native, after | Tauri |
|---|---|---|
| Note open, 20 KB | 126 ms | 95 ms |
| Note open, 300 KB | 521 ms | about 700 ms |
| Search to results | 23 ms | about 80 ms |
| Cold launch, process start to first frame | 1,890 ms | 2,462 ms (wall clock) |

## Example pass

`scripts/perf-gate.sh 9C39DD6E-A4E2-4167-AF0B-FF90F3026110` on the final
build, 2026-12-14 (before the budgets were lowered to this run):

```
perf: device iPhone 17 Pro, iOS 27.2, Release
perf: measure (attempt 1)
| Note open, small note | 125.8 ms | 148.9 | 50 | ok |
| Note open, 300 KB | 520.8 ms | 594.0 | 50 | ok |
| Search, words changed to results on screen | 22.8 ms | 30 | 30 | ok |
| Typing 300 KB note, main-thread work per key, 95th percentile | 16.0 ms | 20.7 | 8.4 | ok |
perf: green in 129 s
```

(Four of its 17 rows; the full table is the "after" column above.) Its
wall clock, build included, was 265 s.
