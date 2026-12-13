# Kore Native vs Kore Tauri on iPhone: repeatable bench

Run 2026-12-13 on the iOS Simulator (iPhone 17 Pro, iOS 27.2, Xcode 27.2, Apple
Silicon Mac). Simulator numbers are ratios between the two apps, not iPhone
timings. Earlier comparison (2026-12-03, different vault and builds): `results.md`.

## Result in one line

Native wins memory (3x to 4x less) and list scrolling, ties 300 KB scrolling,
is about 15% faster to launch, and **loses note open (1.3x to 2.2x slower) and
search (about 3.5x slower)**. Typing is mixed. Goal "Native beats Tauri" is not
met yet. Ranked list of what to fix at the end.

## Builds

| | Tauri | Native |
|---|---|---|
| Source | `origin/master` 665a1825d, app version 0.212.0 | branch `kn-scroll`, HEAD 0fca0fbc2, app version 0.3.14 (0.3.15-dev: only HEAD commits after 0.3.14 on top) |
| Bundle id | `app.kore.ios` | `app.kore.native.proto` |
| Build | `pnpm tauri ios build --target aarch64-sim --ci` (release Rust, production frontend) | `xcodebuild -configuration Release` for the simulator, built from a clean `git archive HEAD` copy so other people's uncommitted edits are not in it |
| Local changes | bench probe only (below). The tao `UISceneConfiguration` crash of 2026-12-03 is **already fixed on master** (`crates/vendor/tao/.../view.rs` returns `autorelease_return`), so no tao patch was needed | none |
| Binary | 35 MB main binary (+2 extensions) | 87 MB `.app` as built (unthinned, includes fonts and extensions) |

Tauri bench patches live only in the scratch copy and are committed here as diffs:
`patches/bench-probe.ts` (the probe), `patches/bench-probe-main.diff` (installs
it in `main.tsx`), `patches/bench-deeplink-hook.diff` (starts the note-open timer
when a `kore://note/...` link arrives, in `deep-links/intake.ts`). The probe logs
`[kore-tauri] keystroke <ms>` (input event to first turn after the next frame)
and `[kore-tauri] note_open#<n> chars=<N> <ms>` (click or deep link to the first
frame showing a different note). Lines land in the app's log file.

## Procedure

All commands from `apps/ios-native/bench`. `perf-vs-tauri.sh` has the measuring
commands (`perf-vs-tauri.sh help`). Heavy steps go through `scripts/heavy`; hold
the machine lock for the whole measuring session (a long `scripts/heavy sleep N`
works) so nobody else runs a build or test on the simulator meanwhile. On
2026-12-13 another session's `xcodebuild test` was using the same simulator; the
runs below started after it finished.

1. **Vault.** `python3 make-bench-vault.py <empty dir>`: 5,000 notes (4,600
   notes, 365 daily, 30 types, 5 long notes in `Long/`, 20 to 300 KB), synthetic,
   seeded. No real vault anywhere.
2. **Native build.**
   ```
   git archive HEAD | tar -x -C <scratch>/native-head
   cd <scratch>/native-head/apps/ios-native && xcodegen generate
   scripts/heavy xcodebuild -project KoreNative.xcodeproj -scheme KoreNative \
     -configuration Release -destination 'platform=iOS Simulator,id=<UDID>' \
     -derivedDataPath <scratch>/native-dd CODE_SIGNING_ALLOWED=NO build
   ```
3. **Tauri build.**
   ```
   git fetch origin master && git archive origin/master | tar -x -C <scratch>/tauri-master
   cd <scratch>/tauri-master && scripts/heavy pnpm install --frozen-lockfile
   cd apps/desktop && (apply the three patches) && scripts/heavy pnpm tauri ios build --target aarch64-sim --ci
   ```
   The installable app is in `~/Library/Developer/Xcode/DerivedData/kore-open-*/Build/Products/release-iphonesimulator/Kore.app`
   (the copy under `gen/apple/build/arm64-sim` is not refreshed by a second build).
4. **Install.** `simctl uninstall` both ids, `simctl install` both.
5. **Point Tauri at the vault.** Launch it once, tap "Or, use this device only"
   (storage `local`), terminate, replace the container's `Documents/` with the
   generated vault, launch again: it indexes (about 15 s, index 21 MB) and every
   later launch finds `.kore/index.sqlite`. The `kore://` scheme is also claimed
   by the Kore Dev app on this simulator, so deep links to Tauri cannot be used
   (`simctl openurl` opens the Dev app); Tauri is driven by taps.
6. **Point Native at the vault.** `perf-vs-tauri.sh setup-vaults <generated dir>`
   makes `vault-native` (no index) and `vault-native-idx` (a copy of the vault
   Tauri indexed, with its `.kore/index.sqlite`). Launch argument
   `-KoreVaultPath <dir>`. All numbers below use the indexed copy unless said.
7. **Input.** `simctl` cannot tap, swipe or type. Those steps use the simulator
   control tool: taps at fixed coordinates, `text` for typing, `swipe` for
   flings (0.25 s, from y 1200 to y 300). Native opens notes with
   `korenative://open?path=...` (`perf-vs-tauri.sh open-native`).

### How each metric is measured

| Metric | Method | n |
|---|---|---|
| Cold launch, wall clock | `simctl launch` timestamp to the app's own first-content line. Native: `launch_to_list` console line (host clock, `perf-vs-tauri.sh launch-native <vault> 5 <out>`). Tauri: `launch:` log line (`launch-tauri 5 <out>`). App terminated 3 s before each run | 5 each |
| Cold launch, in-app | Native `launch_to_list` (process start to list on screen). Tauri "first note editor" (window start to first editor; different zero, after the native shell is up) | 5 each |
| Note open | Native: `korenative://open` then `note_open` console timer (tap or link to first frame), alternating 20 KB and 300 KB with a return to the list between. Tauri: tap on a search result, `note_open` probe plus the app's own `lag: a note took N ms to open (chars)` log line | Native 5+5, Tauri 4+4 (see caveats) |
| Typing | Caret in the 300 KB note, 188 characters sent as 6 bursts of about 30 (`text`). Native `keystroke` (next-frame timer) and `keystroke_work` (main-thread work per key) from `korenative://report` and the console; Tauri probe `keystroke` | 188 each |
| Scroll fps | `perf-vs-tauri.sh rec-start/rec-stop` records the screen (`simctl io recordVideo`), 5 flings, `raw/scroll.py` counts frame intervals | 1 recording each (5 flings) |
| Search | Field focused, recording started, `design` typed; `chg.py` lists frame-change times: first character visible to results settled. Native also logs `search` and `semantic_query` | 1 each |
| Memory | `footprint -p` of every process of the app (Tauri: app, WebContent, GPU, Networking, found as children of the device's `launchd_sim`); `memory_*.txt`. Peak: `memwatch` samples the total every second while typing | idle: 1 each |
| CPU | `top -l` on the same pids, 1 s samples of the summed %CPU, first sample dropped (`cpu <app> <secs>`) | 20 s idle, 25 s typing |

Read medians with the range in brackets. A Tauri vs Native cell is only
comparable inside its row; rows with a different zero say so.

## Results (2026-12-13)

Mac load average 2 to 5 during the runs (`raw/2026-12-13/load-before-launch.txt`).

| Metric | Tauri (0.212.0) | Native (0.3.14, HEAD 0fca0fbc2) | Verdict |
|---|---|---|---|
| Cold launch, wall clock to first content | 2,462 ms median (2,384 to 3,426), first editor on Today | 2,095 ms median (2,019 to 2,853), list on screen; 2,440 ms without index | Native 15% faster |
| Cold launch, in-app | 406 ms (380 to 738), different zero | 1,976 ms (1,899 to 2,729), process start to list | not comparable |
| Note open, 20 KB | 95 ms median (82 to 116) | 210 ms (203 to 283) | **Native 2.2x slower** |
| Note open, 300 KB | about 700 ms (531 to 820) | 923 ms (913 to 944) | **Native 1.3x slower** |
| Typing, next-frame timer (300 KB note) | p50 16 ms, p95 24, max 41 | p50 12 ms, p95 472, max 561 | Native faster median, **slower p95 under burst** |
| Typing, main-thread work per key | not measurable from JS | p50 1.31 ms, p95 1.54, max 1.77 | Native fine |
| Scroll, 300 KB note, 5 flings | 60.1 fps, 2 gaps over 25 ms, longest 50 ms | 58.7 fps, 6 gaps over 25 ms, longest 33 ms | tie |
| Scroll, All notes list, 5 flings | 60.1 fps, 1 gap over 25 ms, longest 45 ms | 97.2 fps, 4 gaps over 25 ms, longest 35 ms | Native (ProMotion vs 60 Hz webview) |
| Search "design", first character to results | about 80 ms | about 280 ms (in-app: `search` 48 ms plus `semantic_query` 73 ms, 80 ms debounce) | **Native 3.5x slower** |
| RAM, idle 15 to 20 s after launch | 206 MB (app 39, WebContent 143, GPU 15, Networking 9) | 71 MB | Native 2.9x less |
| RAM, peak while typing 300 KB | 304 MB | 78 MB | Native 3.9x less |
| RAM, end of session | 239 MB | 88 MB | Native 2.7x less |
| CPU, idle (20 s) | 0.1% mean | 0.0% | tie |
| CPU, 25 s window with typing | 5.5% mean (1.37 CPU-seconds, peak 72%) | 7.7% mean (1.92 CPU-seconds, peak 140%) | Native uses more |

Not measured, and why: no frame-hitch counts from Instruments (the "Animation
Hitches" template refuses the simulator); human-speed typing (the control tool
can only send bursts, so the next-frame p95 mixes queueing with latency, see
`results.md`, "Typing"); Native save time (one sample, 14 ms).

### Caveats that change how to read it

- **Tauri note open has n=4 per size, not 5.** Driving Tauri through taps was
  unreliable: after a 300 KB open the webview froze for about 400 ms several
  times and queued the following taps; opens that did not log a `chars=` value
  were discarded. Tauri 300 KB values: probe 819 and 531 ms, the app's own log
  820, 737 and 653 ms for the same opens (the log's timer starts a little
  later). Small: 82, 91, 99 ms probe, 116 ms log.
- **Native launch looks slower than on 2026-12-03** (0.9 s wall then, 2.1 s now)
  and so does Tauri's first editor in absolute terms; the Mac was busier today.
  The ratio between the apps is the reading, not the absolute number.
- Native opens on the Today tab; `launch_to_list` times the All notes list, which
  is built in the background of that screen.
- Native "peak" is the highest of 25 one-second samples, not a true peak.
- Tauri launches: run 1 (3,426 ms) is the first launch after reinstall.

## Ranked: where Native loses or is closest to losing

1. **Note open (20 KB: 210 vs 95 ms, 300 KB: 923 vs about 700 ms).** Worse than
   2026-12-03 (143 to 407 ms for 109 to 303 KB). Every open is followed by a
   `backlinks_load` of about 165 to 190 ms (`raw/2026-12-13/native_note_open_20k_300k.txt`);
   if that runs before the first frame it is most of the 20 KB number. Not
   verified. The 300 KB cost is the editor laying out a note that size.
2. **Search (280 vs 80 ms).** Three steps in series: 80 ms debounce, FTS5 query
   48 ms, then a semantic query 73 ms. The Tauri index query returns in one step.
3. **Cold launch (2.1 s vs 2.46 s, in-app 2.0 s, was 0.6 s on 2026-12-03).** The
   lead over Tauri is thin and the regression against itself is 3x. About 1.4 s
   pass between process start and `vault_open`, then list load, and at the same
   time `backlinks_load` (430 to 800 ms), `tasks_load` (620 to 1,100 ms) and a
   `semantic_index` pass of 5.8 s start on launch. Not profiled.
4. **Typing p95 under a burst (472 vs 24 ms next-frame).** Per-key work is 1.3 ms,
   so this is keys queueing behind each other when text arrives in bursts of 30;
   a person typing does not queue. Worth a real-device check, not a fix.
5. **CPU in the typing window (1.92 vs 1.37 CPU-seconds).** A 140% sample right
   after the burst points at background work (semantic index, backlinks) running
   during typing.
6. **300 KB note scroll (58.7 vs 60.1 fps).** Tie, but Native had 6 gaps over
   25 ms against 2.

Native wins: memory (every row), All notes list scroll.

## Raw data

`raw/2026-12-13/`: launch logs (`*_launch_*.txt`), Native note-open console
logs, Tauri typing and open log lines, `cpu_*.txt`, `memory_*.txt`,
`memwatch_*.txt`, scroll and search JSON, the Tauri app log
(`tauri_log_after_note_open.txt`), `chg.py` (frame-change lister used for
search). Screen recordings (14 to 25 MB each) stay out of the repo.

## After the fixes (2026-12-13, same bench, same simulator)

Native rebuilt from this branch (Release), same vault, same probes. Raw files in
`raw/2026-12-13-after/`.

| Metric | Tauri (0.212.0) | Native before | Native after | Verdict now |
|---|---|---|---|---|
| Note open, 20 KB | 95 ms | 210 ms | 106 to 118 ms warm, about 182 first | close to a tie |
| Note open, 300 KB | about 700 ms | 923 ms | 298 to 365 ms | Native 2x faster |
| Search "design", first character to results | about 80 ms | about 280 ms | about 48 ms warm, about 137 cold | Native faster warm |
| CPU, 25 s window with typing (300 KB) | 1.37 CPU-seconds, peak 72% | 1.92, peak 140% | 1.22, peak 101% | Native uses less |
| Typing, next-frame timer under burst | p50 16, p95 24 | p50 12, p95 472 | p50 10, p95 585 | Native faster median, burst p95 still higher |
| Typing, main-thread work per key | n/a | p50 1.31 ms | p50 1.6 ms, p95 1.9 | fine |

What changed: type counts and daily-note dates cached; note opens kept in their
own defaults so a write wakes no view; the Notes home and Tasks screen no longer
redraw with their parents; the title-line check is linear (it was quadratic on
long notes); search lost its debounce and the semantic half runs alongside;
the fence and properties scan no longer copies every line of the note on each
key. The burst p95 is the simulator injecting keys faster than a person types
(per-key work stays under 2 ms); it needs a real-device check, not a fix.
