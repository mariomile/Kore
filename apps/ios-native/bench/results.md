# Kore on iPhone: Tauri app vs native SwiftUI prototype

Measured 2026-12-03 on the iOS Simulator only (iPhone 17 Pro, iOS 27.2,
Xcode 27.2, Apple Silicon Mac). Simulator numbers are not device numbers:
read them as a ratio between the two apps, not as absolute iPhone timings.

## Builds

| | Tauri (current app) | Native prototype |
|---|---|---|
| Source | `master` at dd09fa12 | this branch (`apps/ios-native`) |
| Build | `tauri ios build --target aarch64-sim` (release Rust, fat LTO, production frontend) | `xcodebuild -configuration Release`, iOS 27.2 SDK, deployment target 27.0 |
| Local changes for the bench | tao patched (see "Tauri release crash"), timing probe added to the frontend (`patches/bench-probe.ts`); share/widget extensions stripped from the installed copy (their bundle ids collide with the Kore Dev build already installed) | none beyond the iOS 27 toolbar APIs below |
| App bundle (simulator, unthinned) | 26 MB (24 MB main binary, 1.1 MB extensions) | 2.3 MB |

## Bench vault

APFS clone of the real vault (the original was never written):
`/tmp/kore-bench-vault` (with the Mac's `.kore/index.sqlite`, 425 MB + 175 MB WAL)
and `/tmp/kore-bench-vault-noindex` (same, without `.kore/`).
4,793 visible `.md` files (41,671 counting hidden folders such as
`.claude/worktrees`). The index holds 4,749 notes; both note lists show the
same 3,798 (kind `note`, no daily notes), in the same order.

The native app reads the vault in place via `-KoreVaultPath`. The Tauri app
cannot be pointed at a path on iOS, so the vault was cloned into its sandbox
`Documents/`, with `settings.json` set to `mobileStorage: "local"`.

Screenshots use a separate synthetic vault (12 notes), so no personal content
ends up in this public repo. For the same reason no screen recordings of the
bench vault are committed; they stay on the Mac in `/tmp/kbench/video/`.

## Results

| Metric | Tauri | Native | Method | n | Notes |
|---|---|---|---|---|---|
| Cold launch → first content, in-app timer | 856 ms median (580–883), "first note editor" | 748 ms median (744–1,717), `launch_to_list` | each app's own timer | 5 | Different zero: Tauri's timer starts when the webview starts loading, after the native shell is up; native's at process start |
| Cold launch, wall clock from `simctl launch` | **3,819 ms** (3,532–3,942) to the first-editor log line | **896 ms** (891–1,865) to the list line | host clock vs app log timestamps | 5 | Tauri opens on Today (daily editor), native on the note list |
| Cold launch, video (launch animation start → screen settled) | **3,958 ms** (3,743–4,873) | **1,525 ms** (803–2,380) | 60 fps screen recording, frame diff | 3 | Tauri shows its logo splash ~3 s. Native shows the empty "Notes" header first; rows land later than its in-app timer says |
| Cold launch without index | first editor 4,054 ms wall; full index rebuild done ≈17 s after launch; later launches 3,817 ms median | 992 ms `launch_to_list` (974–1,133), walking 4,791 files | as above | 1 + 4 / 5 | Tauri's UI is not blocked by the rebuild; the new index is 127 MB |
| Index work on launch | reconcile 130 ms (4,749 files) | `list_load` ≈95 ms warm (read-only SQLite query) | app logs | 5 | |
| Note open, small notes (4–41 KB, 5 notes) | 92–171 ms | 69–152 ms | in-app: tap → first frame showing the note | 1 each | Tauri: `click` → new ProseMirror document in the DOM → next frame. Native: tap → first frame of the note page |
| Note open, large notes (109–303 KB, 5 notes) | 504–1,682 ms | 143–407 ms (1,184 ms once: first open after launch) | same | 1 each | Tauri opened the 3 largest from search results, native via `korenative://open` from the list |
| Note open, all 10 notes, median | 338 ms | 167 ms | same | 10 | per-note table below |
| Note open, same 109 KB note, video | 530 ms | 437 ms | tap onset → screen settled, 60 fps | 1 | includes the push/zoom transition (~350 ms of the native number) |
| Keystroke, 23 KB note | median **16 ms**, p95 60, max 143 | median **7–9 ms**, p95 485–1,090, max 857–1,189 | 200 chars typed through the simulator keyboard; input event → first turn after the next frame | 198 / 2×200 | See "Typing": the native editor falls behind a fast burst |
| Typing throughput (same 200 chars) | 5.6 s (≈36 keys/s accepted) | 2.2 s (≈90 keys/s) | first to last keystroke timestamp | 1 / 1 | |
| Save | not measured | 36 ms, 7 ms | native `save` timer (disk write) | 2 | Tauri saves asynchronously over IPC; no probe |
| Memory, idle after launch | **219 MB** (app 40 + WebContent 156 + GPU 15 + Networking 9) | **28 MB** | `footprint` (phys_footprint), every process of the app | 1 / 5 | |
| Memory after opening the 10 notes and typing | **497 MB** (app 56 + WebContent 363 + GPU 66 + Networking 11) | **38–41 MB** | `footprint` | 1 | |
| Fast scroll of the note list (5 flings, ~4 s) | 59 fps, 3 gaps > 25 ms, 0 > 50 ms, longest 48 ms | 81 fps, 6 gaps > 25 ms, 0 > 50 ms, longest 45 ms | screen-recording frame intervals | 1 | WKWebView renders at 60 Hz; native follows ProMotion. Instruments "Animation Hitches" refuses to run on the simulator ("not supported on this platform") |

### Note open per note (ms)

| Note (size) | Tauri | Native |
|---|---|---|
| A, log (109 KB) | 510 | 1,184 (first open after launch); 143 in a second run |
| B (41 KB) | 171 | 152; 70 in a second run |
| C (22 KB) | 121 | 98 |
| D (5 KB) | 119 | 107 |
| E, project note (181 KB) | 967 | 182 |
| F (4 KB) | 92 | 69 (second run) |
| G (23 KB) | 146 | 90 |
| H, largest (303 KB) | 1,471 (first open of the session) | 356 |
| I, book highlights (289 KB) | 504 | 196 |
| J, daily note (282 KB) / K (259 KB) | 1,682 (J) | 407 (K: the native list leaves out daily notes, so K stood in) |

## Typing

Keys were sent with the simulator's text injection, which types as fast as
the app accepts input, not at human speed. Both timers measure from the input
event the editor receives to the first turn after the next frame, so neither
counts the time a key waits in the queue before the editor sees it.

- Tauri: steady 16 ms median, p95 60 ms, but it only accepted ~36 keys/s.
- Native: 6–7 ms median when keeping up (p95 12 ms over the steady tail).
  In a burst it handles many keys in one main-thread turn and the backlog
  shows in the timer (first run: 81 of 200 keys over 50 ms, up to 1.2 s,
  right after the editor took focus).

Follow-up (same day): a second timer, `keystroke_work`, measures only the
main-thread work for each key (the edit plus restyling its paragraph), which
a burst cannot inflate. Over 200 keys in the same 23 KB note: **median
4.9 ms, p95 7.7 ms, max 15 ms**. The styler already restyled only the edited
paragraph; it also rescanned the whole note for code fences and frontmatter
on every key, which now happens only on whole-note passes (the known blocks
move with each edit instead). The injected text arrives at 100–160 keys/s,
faster than ~5 ms of work plus a frame per key, so the queue in the
next-frame timer is an artifact of the injection rate: at human speed
(5–10 keys/s) nothing queues. The Tauri app throttled the same injection to
~36 keys/s, so the two burst numbers are not comparable; `keystroke_work`
is the native number to compare against device testing.

| Run | next-frame timer (median / p95 / max) | `keystroke_work` (median / p95 / max) |
|---|---|---|
| Native, after the block-scan change | 8.5 / 588 / 677 ms | 4.9 / 7.7 / 15.5 ms |
| Native v2 editor (hidden Markdown, caret-line reveal, gutter markers) | 8.9 / 299 / 470 ms | 6.1 / 10.0 / 59 ms |

The v2 editor costs about 1 ms more per key (it restyles the caret's old and
new line as the caret moves); one 59 ms key was the first one, when the
caret line switched to revealed Markdown.

### v2 editor screenshots

`screenshots/v2-native-note-{light,dark}.png` (keyboard down) and
`screenshots/v2-native-caret-task-{light,dark}.png` (caret on a task line,
its `- [ ]` revealed). Compare with `tauri-note-light.png`. Checked by hand
in the simulator: checkboxes and dots centred on the first line, list
indents (one level; nested lists not checked), heading spacing, links, done tasks (struck and muted, links
included), blank lines, frontmatter hidden on a real vault note, the caret's
line showing its Markdown, and a tap in a task's gutter toggling it without
the keyboard and saving `- [x]` to the file.

## iOS 27 APIs (checked in the iPhoneSimulator27.2 SDK first)

- `toolbarMinimizationBehavior(_:for:)` exists (the name is not
  `toolbarMinimizeBehavior`). Added
  `.toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)` to the
  note page. Verified in the simulator: the back button and folder title slide
  away while reading down a long note.
- `ToolbarItemPlacement.topBarPinnedTrailing` exists (iOS 27); the timings
  button on the list uses it.
- `UINavigationItem.barMinimizationBehavior` does not exist; the iOS 27
  property is `navigationBarMinimization` (`UIBarMinimization`). Skipped: the
  SwiftUI modifier above covers it.

No compile fixes were needed: the prototype built clean in Release for
iOS 27.2 at each of the three commits.

## Tauri release crash (iOS 27 SDK)

The release Tauri build of `master` crashes at launch on the iOS 27.2
simulator: `EXC_BAD_ACCESS` in `objc_retain` under
`-[UIApplication _connectUISceneFromFBSScene:transitionContext:]`
(`raw/tauri_release_crash_summary.txt`). Debug builds launch.

Cause: tao 0.35.3 `configuration_for_connecting_scene_session`
(`platform_impl/ios/view.rs`) returns `Retained::as_ptr(&config)` and then
drops `config`, so UIKit receives a freed `UISceneConfiguration`; fat LTO in
release removes the autorelease that keeps it alive in debug. The method is
only registered when the Info.plist has `UIApplicationSupportsMultipleScenes`,
which `adopt-scene-lifecycle.sh` adds on the iOS 27 SDK only, so TestFlight
(iOS 26 SDK) is not affected today. Returning
`Retained::autorelease_return(config)` fixes it
(`patches/tao-0.35.3-autorelease.diff`); the bench build used that patch
through a local `[patch.crates-io]` that is not committed anywhere.

## Caveats

- Simulator on a Mac: CPU, GPU and disk are the Mac's. Launch runs were taken
  with the Mac idle (load ≈2.5); exploratory runs taken during builds were
  discarded.
- The two apps start on different screens (Tauri: Today; native: note list).
- Single runs for note open and memory; launch is n=5 (video n=3).

## Raw data

`raw/`: launch logs (`*_launch_*.txt`), note-open logs, typing logs,
`footprint` output, video frame analysis (`video_frames.txt`,
`video_scroll.txt`) and the scripts that produced them (`native_launch.sh`,
`tauri_launch.sh`, `recbg.sh`, `frames.py`, `scroll.py`).

`screenshots/`: both apps, light and dark: note list, list with search
active, open note, open note with the keyboard up (native: the Liquid Glass
format bar; Tauri: its keyboard toolbar).

## v4: link taps and full-text search (native)

Release build on the iOS 27.2 simulator, run on `/tmp/kore-bench-vault`
(a copy of the real vault: 3,798 notes, Mac-built `.kore/index.sqlite`).
Screenshots come from the synthetic vault, with an index Kore built for it.

- Links: a tap on `[[link]]` opens the target in the same tab, and a link to a
  daily note (`[[2026-12-01]]`) resolves. Fixed: with the caret elsewhere on
  the link's line, a tap still navigated away mid-edit; now any tap on the
  line being edited only places the caret. Screenshot:
  `v4-native-link-opened-light.png`.
- Search (FTS5 over the index's `search_fts`, best match first, snippet as
  the preview): ranks title hits first and shows the matching words; clearing
  the query returns the dated list. Screenshots: `v4-native-search-{light,dark}.png`.
- Without `.kore/` the same field filters the list by title and preview
  (4,791 walked notes, ~22 ms), still under a "Best matches" header although
  the results are not ranked.

| Search, 10 queries typed one after another | median | p95 / max | n |
|---|---|---|---|
| Index (FTS5, 425 MB index) | **42 ms** | 1,675 ms | 10 |
| No index (list filter) | 22 ms | 23 ms | 2 |

The slow tail is the first three queries (1,675, 532 and 788 ms): a cold,
425 MB index being paged in, with every keystroke starting a query that the
next one cancels in Swift but not inside SQLite. After that, 2 to 55 ms.
Raw: `raw/native_search_v4_*.txt`.

### v4 rerun after e5ee16e (120 ms keystroke coalescing, index warmed after launch)

Same Release build setup, same `/tmp/kore-bench-vault` copy and 425 MB index,
cold launch, then about 3 s or more on the list before the first query (as a
user would). Ten words typed one after another, each replacing the last:
product, agent, design, meeting, voice, pricing, roadmap, kore, memory,
search. Numbers from `korenative://report`.

| Search, 10 queries typed one after another | median | p95 / max | n |
|---|---|---|---|
| Index (FTS5, 425 MB index), e5ee16e | **591 ms** (true median of 10: 496 ms) | 1,562 ms | 10 |
| Index, v4 (for reference) | 42 ms | 1,675 ms | 10 |
| No index (list filter), e5ee16e | 12 ms | 12 ms | 1 |

Per query: 1,562, 1,519, 1,284, 400, 826, 286, 340, 127, 394, 591 ms.
`korenative://report` takes the upper middle value as the median.

Worse, not better. What the numbers say:

- The warm-up did not remove the cold first query: 1.4 to 1.6 s on the first
  word in three separate launches, each started well after the warm-up ran.
  It warms with `"a"* LIMIT 1`, which does not touch the pages a real word
  needs.
- The cost is not opening the index: a word with no matches (`zqxw`) took
  29 ms in the app. On the Mac, the same full query for a whole word takes
  10 to 20 ms (`sqlite3` CLI, warm), while one-letter prefixes are the
  expensive ones: `"d"*` 2.0 s, `"p"*` and `"a"*` 0.17 s.
- So the likely cause is that keystrokes still start prefix queries: the
  simulator's text input (and a person) types slower than one key per
  120 ms, so `p`, `pr`, `pro`… each start a query that runs to the end
  inside SQLite, and the final word waits behind them. Not verified inside
  the app (it logs only the query that wins). Measuring the gap between
  keystrokes, or interrupting SQLite on cancel (`sqlite3_interrupt`), is the
  next step.

Without `.kore/`: the field filters the 4,791 walked notes (12 ms) and the
header now reads "Matching notes". Raw: `raw/native_search_v5_*.txt`.

## v5: Tasks tab (native)

Release build on the iOS 27.2 simulator, run on copies of the synthetic
vault (with its Kore-built index, and without `.kore/`). Screenshots:
`v5-native-tasks-{light,dark}.png`.

| | tasks_load | tasks_open |
|---|---|---|
| Index (tasks table), 4 notes, 7 open | 19 to 32 ms | 19 to 51 ms |
| No index (walk, 14 files), 6 notes, 9 open | 20 ms | 18 ms |

Checked by hand:

- Open to-dos grouped by note, newest note first (index `mtime` order),
  file order inside a note. Checked ones are left out.
- Tapping the circle: checkmark and strike-through, gone after about 1 s.
  The file then has `[x]` on exactly that line and nothing else changed
  (`diff` against the original copy, for every tick).
- Tapping again inside that second undoes it: the file is byte-identical to
  before.
- Tapping the text or the section header opens the note.
- Ticking the last one shows "Nothing left to do".
- Without `.kore/` the walk finds every open task, including the daily note
  and a nested child task, and a tick writes `[x]` the same way.

Fixed: a tick saves the note, which makes it the newest, and the reload
right after moved its whole group to the top of the list under the finger.
The undo tap then landed on another row and opened a note instead of
undoing. The screen now keeps group order while it is showing and re-sorts
when it appears again.

Not fixed, worth knowing:

- With an index, notes added after the index was built are invisible to
  the tab (here `Nested.md` and today's daily note, 4 open tasks missing).
  The tab trusts the index for every note this app has not written itself;
  on iPhone, files that arrive by sync without the Mac reindexing them will
  be missed the same way.
- A daily note's group header is its file name (`2026-12-03`), and a child
  task is listed flat under its parent.

Raw: `raw/native_tasks_v5_*.txt`.

## v6: interruptible search, Tasks read notes newer than the index (native)

3b1a29d: one persistent search connection, `sqlite3_interrupt` on every new
keystroke, prefix matching only on the last word and only from 3 letters,
the in-memory filter under 3 letters. Same bench as the v4 rerun (Release,
iOS 27.2 simulator, `/tmp/kore-bench-vault` with the 425 MB index, cold
launch, at least 3 s before the first query, same 10 words).

| Search, 10 queries typed one after another | median | p95 / max | n |
|---|---|---|---|
| Index, 3b1a29d | **40 ms** | 1,546 ms | 10 |
| Index, e5ee16e (v4 rerun) | 591 ms | 1,562 ms | 10 |
| Index, v4 | 42 ms | 1,675 ms | 10 |

Per query: 1,546 (product), 390, 64, 39, 28, 40, 41, 16, 28, 25 ms.

- The first word is still slow: 1.5 s, and 1.8 s on a second cold launch.
  This time it was the only query of that word (no partial query ran
  before it), so the cost is the index's first pages being read from disk,
  not queries piling up. The second word pays a smaller share (390 ms); from
  the third on it is 16 to 64 ms.
- The simulator types a word in one burst, faster than the 80 ms pause,
  so none of the 10 queries were interrupted. To check the interrupt I typed
  "meeting" in pieces with a pause between them: the query for "meeti" was
  stopped after 93 ms and returned nothing, and "meeting" ran right after it
  (808 ms, cold). Measured with a temporary log line, removed before commit.
  Raw: `raw/native_search_v6_*.txt`.

### Tasks

Copy of the synthetic vault with its index, file dates preserved (`cp -p`).

- As pulled, `Nested.md` and today's daily note were still missing. The
  check compared each file's date with the index file's own date, and the
  index file was written after those notes were created, without them.
  Fixed: a note is read from disk when the index has no row for it, or when
  the file is newer than that note's indexed `mtime`. Both now appear (7
  open tasks become 11), and ticking one still writes `[x]` on its line
  only.
- Fixed a hang: the task scanner looped forever on a file with no final
  newline, so with the real vault copy the tab never finished loading.
  The one file that triggered it had been changed after the index.
- tasks_load: 19 ms on the synthetic vault; 223 to 323 ms on the real vault
  copy (3 launches: 4,791 files walked, 43 of them read from disk).
  Raw: `raw/native_tasks_v6_*.txt`.

## v7: first search word, cause found (native)

f8709b8 added a warm-up after launch (a background read of the FTS5
inverted index, `search_fts_data`) and mmap on both connections. Same
bench as v6, but colder: each launch runs on a fresh APFS clone of
`/tmp/kore-bench-vault` (new files, so nothing of the index is in the
Mac's page cache; reading the 425 MB index cold takes 0.98 s against
0.43 s cached). v6 only relaunched the app, so its index was warm in the
OS cache. Wait at least 3 s on the list, then the same 10 words.

| First word ("product"), cold launch | run 1 | run 2 | run 3 |
|---|---|---|---|
| f8709b8 as pulled (warm-up on) | 1,569 ms | 1,634 ms | |
| Fixed query, warm-up on | **116 ms** | **122 ms** | **121 ms** |
| Fixed query, warm-up off (kept) | **121 ms** | **125 ms** | |
| Fixed query, typed about 5 s after launch | 116 ms | | |

| Search, 10 words | median | p95 / max | n |
|---|---|---|---|
| f8709b8 as pulled | 42 ms | 1,569 ms | 10 |
| Fixed query (warm-up on) | 69 ms | 116 ms | 10 |

- The warm-up did not help: 1.6 s first word with it, and it costs 1.3 to
  1.7 s of background reading (`search_warm`). The index's inverted lists
  were never the cost.
- The cost was the snippet. With `ORDER BY bm25(...)` SQLite builds the
  snippet for every match before sorting (2,767 notes for "product*"),
  reading each note's text from disk, and only then keeps 100. Fixed: the
  query lets FTS5 sort by rank itself (`rank MATCH 'bm25(0.0, 8.0, 1.0)'
  ORDER BY rank`), so snippets are built only for the rows returned. Same
  100 notes in the same order (checked on product, agent, kore and a
  two-word query). On the Mac CLI, cold: 1.47 s before, 0.09 s after.
- With that fix the warm-up makes no difference (116 to 122 ms with it,
  121 to 125 ms without), so it is removed: no 1.4 s of reading at every
  launch. mmap stays on the search connection.
- Reading `search_fts_content` at launch (step 3 of the brief) was not
  tried: it was for a first word still above 300 ms.
- Later words are 37 to 81 ms (v6: 16 to 64 ms). FTS5's own rank sort
  costs a little more on warm queries; still well under a frame budget
  for typing, and the worst case is now 125 ms instead of 1.6 s.
- Launch is not slowed: `launch_to_list` 563 to 713 ms on these cold
  clones (v1: 748 ms median), `list_load` 164 to 168 ms. First note open
  after the queries: 212 ms (v1 small notes: 69 to 152 ms, the first open
  after launch 1,184 ms once). Memory after 10 queries: 49 MB.
  Raw: `raw/native_search_v7_*.txt`.

## v8: design pass on Apple materials (native)

6c3b99f plus the fixes below, Release on the iOS 27.2 simulator, synthetic
vault only. Every screen walked in light and dark, and with Reduce Motion
on.

Screenshots (`screenshots/`, each `-light` and `-dark`):
`v8-native-today`, `v8-native-tasks`, `v8-native-tasks-undo` (glass Undo
toast), `v8-native-notes` (accent compose button), `v8-native-notes-preview`
(long-press preview and menu), `v8-native-search-recent`,
`v8-native-search-results`, `v8-native-search-empty`, `v8-native-note`,
`v8-native-note-menu` (••• Copy Link, Share). Recording:
`v8-native-today-tasks.mp4` (10 s: switching days on Today, then a tick on
Tasks, the Undo toast, Undo).

It compiled as pulled. Fixed after walking it:

- Long-pressing a note row crashed the app: the preview is hosted outside
  the view's environment and could not find the vault. The store is now
  passed in to the preview and the menu.
- Today, selected day: the glass drop was drawn above the label (a
  `GlassEffectContainer` puts its glass on top), so the day number was
  invisible. Replaced by the brief's fallback: a solid `accentFill` circle
  that slides between days (`matchedGeometryEffect`), white number on it.
- Today, switching days: the title morphed letter by letter
  (`numericText`) and the two days' pages crossfaded, so both dates and
  both texts overlapped mid-way. Now the title and page swap at once while
  the circle slides. With Reduce Motion the circle moves with a short ease
  instead of a spring.
- Search tab: with the default placement the field was hidden under the
  title until a pull, so the tab opened with no field at all. It is now
  always shown (glass field under the title). Putting `.searchable` on the
  TabView instead, Apple's pattern for a search tab, added a search field
  to every tab, so it stays on the Search screen.
- Search results: the snippet repeated the note's title (its H1) right
  under the title; the title is now dropped from the start of the snippet.
  No "Best matches" header above the "No results" state.
- Tasks: a daily note's group was headed by its file name
  (`2026-12-03`); it now reads "Today", "Yesterday" or the weekday and date.
- Long-press preview: headings keep their weight and full ink instead of
  reading like body text.
- Undo toast: with Reduce Motion it fades instead of sliding and scaling.

Checked and fine: Undo toast after a tick (the file is back to `[ ]`),
glass ••• menu on the note page, compose button on accent glass, empty
states, dark mode contrast on every screen above.

Still weak:

- The search tab sits inside the tab bar as a fourth tab, not as the
  separate glass circle at the bar's end that iOS 26 shows. `Tab(role:
  .search)` alone did not separate it on the iOS 27.2 simulator, and the
  documented way (`.searchable` on the TabView) leaked a field into every
  tab.
- The selected day is solid, not Liquid Glass (readability won).
- The long-press preview of a daily note is titled by its file name.
- Child tasks are still listed flat under their parent.
- The conflict toast was not triggered (it needs two writers on one file).
- The Notes toolbar still shows the perf (timer) button, a bench tool.

## v9: backlinks, link suggestions, pins, tags, Shortcuts (native)

2cda4fb plus the fixes below, Release on the iOS 27.2 simulator. Tested on
copies of the synthetic vault, made richer for this round
(`raw/v9_enrich_synthetic_vault.py`: links between notes, `#tags`, two
pinned notes; the same rows written into the copy's index the way Kore's
indexer stores them, since the CLI here cannot rebuild an index). Timings
on the real vault copy (`/tmp/kore-bench-vault`). It compiled as pulled.

What each feature does, and the screenshots (`screenshots/`, `-light` and
`-dark` unless noted):

- **Pinned notes** (`v9-native-notes-pinned`). Notes with `pinned: true`
  sit in a Pinned group on top of Notes. Long-press a row: Pin or Unpin
  (`v9-native-pin-menu`). Pin writes `pinned: true` into the file's
  frontmatter (so the Mac app agrees); Unpin removes it, and the whole
  frontmatter block when nothing else is in it. Checked in the file both
  ways.
- **Tags** (`v9-native-tags`, `v9-native-tag-notes`). The `#` button on
  Notes opens every tag with its note count, most used first, with a
  filter field. A tag opens its notes; a note opens it. From the index;
  without an index the notes are read for `#tags` and frontmatter `tags:`
  (added this round, it returned nothing before).
- **Backlinks** (`v9-native-backlinks`). The note page shows how many
  notes link to it; tap for a half-height "Linked from" sheet with the line
  each one says it in. Tap one to open it.
- **`[[` suggestions** (`v9-native-link-suggestions`, recording
  `v9-native-link-suggestions.mp4`). Typing `[[` turns the glass keyboard
  bar into note chips that narrow as you type (`[[sha` shows Shape Up).
  Tap one: `[[Shape Up]]` is written, brackets closed.
- **Add to Today shortcut** (`v9-native-shortcut-spotlight`, `-prompt-light`,
  `-done-light`). In Spotlight (and Shortcuts, Siri, the Action button) as
  "Add to Today". Asks for the text and appends `- text` (or `- [ ] text`)
  to today's daily note without opening Kore. Ran it from Spotlight: the
  line was in the file; with Today open in the background, the editor
  showed the new line when the app came back, no conflict copy.
- **New Note shortcut** (`v9-native-shortcut-newnote-light`). Opens Kore
  on a fresh note with the caret in it.

Fixed:

- New Note while a note was open showed the old note's text under the new
  note's path, so typing would have saved the old text into the new file.
  The note page is now rebuilt per path, everywhere it is opened.
- Backlinks missed notes the index has not caught up with (here today's
  daily note): the index results are now joined with a read of the notes
  that are newer than their indexed version or unknown to it (same rule as
  Tasks).
- Tags without an index showed nothing: now read from the notes.
- A note with frontmatter (any pinned note) opened with a blank gap above
  its title: the collapsed frontmatter lines still took line height.
- Long-press preview: fits the note instead of a fixed tall card with an
  empty half.
- Tags list rows were tall (74 pt); now about 52 pt, still 44 pt targets.
- A daily note in "Linked from" was titled by its file name; it now reads
  "Yesterday" or the weekday and date, like Tasks.
- Added `backlinks_load` and `tags_load` timings.

| On the real vault copy | ms |
|---|---|
| backlinks_load, the most linked note (≈1,000 link rows), 3 launches | 802, 428, 432 |
| tags_load (138 tags), first open, then again | 325, 77 |
| note_open of that note | 208, 161, 156 |

Raw: `raw/native_graph_v9_bench_vault.txt`.

Still weak:

- With a hardware keyboard (the simulator default, an iPad keyboard) the
  glass keyboard bar sits on top of the tab bar instead of replacing it.
  With the on-screen keyboard it is right.
- Backlinks on a heavily linked note take 0.4 to 0.8 s: every linking note
  is read from disk for its context line, and the vault is walked to find
  notes newer than the index. Fine for a sheet; not instant.
- Suggestions show two chips at a time in the bar (the rest scroll); there
  is no "create note" chip when nothing matches.
- New Note leaves an empty "Untitled" file if you back out without
  typing (as the compose button already did).
- Add to Today appends right after whatever ends the note (here a quote),
  without a blank line or a heading of its own.

## v10: Kore's own icons (5aa0689)

Release build on the iPhone 17 Pro simulator (iOS 27.2), synthetic vault,
every screen walked in light and dark.

Checked, all fine in both appearances:

- Tab bar: Today, Tasks, Notes in the accent when selected, label colour
  otherwise. Search stays the system tab glyph (heavier stroke), by design
  of the search role.
- Notes toolbar: NotePlus on the accent glass button, Hash on plain glass.
  Pinned header pin and the folder glyph in rows sit on the text baseline.
- Long-press menu: Open, Pin / Unpin, Copy Link, Share, all accent tinted.
- Note page toolbar: WikiLink with the backlink count, MoreHorizontal.
- Keyboard bar: Checklist, List, Heading, Bold, WikiLink, ChevronDown and
  the `[[` suggestion chips, crisp at both sizes.
- Editor checkboxes: Circle and CheckCircle centred on the first line;
  Tasks rows pop on tick, Undo toast with CheckCircle.
- Empty states (Search, Tasks, Backlinks, Tags), Tags sheet rows, close and
  Done buttons.

No icon was black, untinted, blurry or off size; touch targets stay 44 pt.

Fixed:

- The build failed at the asset catalog step looking for an `AppIcon` set
  the prototype does not have. `project.yml` now sets
  `ASSETCATALOG_COMPILER_APPICON_NAME: ""`; the build is warning free.

Still weak:

- The List glyph is Solar's left-aligned lines, the same as on the Mac,
  not a bulleted list; it reads as "list" but less literally than Checklist.
- The hardware-keyboard bar overlap from v9 is unchanged.

Screenshots: `v10-native-{today-keyboard,notes,menu,note,tasks,empty}-{light,dark}.png`,
`v10-native-backlinks-light.png`, `v10-native-tags-dark.png`.

## v11: Kore's iPhone layout (669211f)

Release build on the iPhone 17 Pro simulator (iOS 27.2), synthetic vault,
light and dark, compared with the Tauri iPhone screenshots.

669211f compiled as written: no compile fixes, no warnings.

Checked and working:

- Floating tab bar: Daily, All notes, Tasks in a glass capsule with the
  sliding tone; Chat and the solid New circle in a second capsule.
- Daily: gear opens Settings, the month title opens the calendar, W49 pill,
  "Today" pill when on another day, week strip with dots, accent day title,
  a swipe on the title changes day.
- All notes: search pill (typing searches, clear button), sort menu,
  list/cards toggle with the sliding thumb (the choice is kept), Folders,
  Pinned and Tags chips with their pickers and the active tone, rows with
  the day on the right and one line of preview, two-column cards of equal
  height with the fade, long-press menu, zoom into a note.
- Tasks: search pill and grouped rows.
- New: Daily, Task (appends to today's daily and shows at once, with the
  dot in the week strip), Note. Chat sheet says plainly it is coming.
- Note page: folder breadcrumb, backlink count, more menu.

Fixed:

- The tab bar stayed up while typing with a hardware keyboard (the
  simulator default), sitting on top of the format bar: no keyboard
  notification is posted when only the format bar rises. It now hides
  while any text is being edited, so the format bar sits alone, as in
  Kore. This also ends the overlap noted since v9.
- Rows, cards and chips were a size or two larger than Kore's (17/15 pt
  rows against Kore's 14/13): rows now 16/14, cards 15/14, chips 15, the
  search field 16. Closer to Kore's density, still easy to read.
- Search results mark the matched words in the title and preview with the
  accent's soft tone, as Kore's do.
- New sheet: the tiles sat at the top of a sheet with an empty band under
  them; shorter and centred now.
- Settings had divider lines between rows; removed (house rule).

Still differs from Kore:

- Chat is a placeholder: Kore's chat runs on the TypeScript core.
- No File type chip (the native app lists only Markdown notes).
- The note's breadcrumb sits in the toolbar's centre, not above the title.
- No "Incoming backlinks" section at the foot of a note (the count in the
  toolbar opens them).
- A deep link opens the note under an open sheet instead of closing it.

Screenshots: `v11-native-{daily,all-list,all-cards,picker,tasks,new,note}-{light,dark}.png`;
side by side with Tauri: `v11-compare-list-light.png`, `v11-compare-note-light.png`.

## v12: Siri, Spotlight, widgets and controls (iOS 27)

Release build, iPhone 17 Pro simulator (iOS 27.2), synthetic vault. Every
iOS 27 API below was read from the 27.2 SDK's `.swiftinterface`, not from
memory; the App Intents macros told us each schema's required fields.

Works, verified by hand:

- **Spotlight**: notes are `NoteEntity` (an `IndexedEntity`) in Spotlight's
  semantic index. "Roadmap" on the Home Screen search shows a Kore Native
  section with Roadmap Q1 and its preview, once; a tap opens it in Kore.
- **Shortcuts**: Kore Native shows Add to Today, New Note, Open Note,
  Complete Task, Find Notes. Complete Task offers today's open tasks first
  (daily notes named by their day) and ticked the chosen one in the file;
  Find Notes "design" answered with three notes; Add to Today wrote the line.
- **Today widget**: today's open tasks in Kore's type and tokens, light and
  dark, with a + that opens the task field. A tap on a task ticks it in the
  file; the widget redraws, and the app shows it on return, also when it
  was suspended (the change queue is drained when the app comes to the
  front, since a sleeping app gets no Darwin ping).
- **Control Center**: Add to Today and New Note controls. Add to Today opens
  Kore on the task field.
- The vault moved to the App Group `group.app.kore.native.proto`, shared by
  the app and the widget extension (a Documents vault from earlier builds is
  moved in, without seeding over it). `-KoreVaultPath` still wins and is
  passed on to the widget.

iOS 27 APIs used:

- `@AppEntity(schema: .notes.note)`, `.notes.folder`, `.notes.account`
  (the Notes domain is new in 27; a note needs name, content, attachments,
  folder, isPinned, creation and modification dates).
- `@AppIntent(schema: .notes.createNote)` and `.notes.appendText` (Create
  Note, Append to Note), `.system.open` (Open Note, also what a Spotlight tap
  runs) and `.system.searchInApp` (Search in Kore, opens All notes on the
  query).
- `IndexedEntity` + `CSSearchableIndex.indexAppEntities` for the semantic
  index (replaces the old plain Spotlight items).
- `.appEntityIdentifier(EntityIdentifier(for:identifier:))` on the open note
  and the list rows, so "this note" means what is on screen.
- WidgetKit `Button(intent:)`, `ControlWidgetButton`.

In the WWDC26 guide but not in the SDK as named:

- "View Annotations": no API by that name. The on-screen entity API is
  `appEntityIdentifier`, available since iOS 18.4; used.
- WidgetKit "customised through App Intents and dynamic styling": nothing
  new in 27's WidgetKit for that (App Intent configuration dates from iOS
  17); the Today widget stays a static configuration. 27 adds only
  `systemExtraLargePortrait` and `isDynamicIslandLimitedInWidth`.

Not verifiable on the simulator:

- Siri by voice; the same intents run from Shortcuts.
- Lock Screen widgets: the simulator does not offer Lock Screen
  customisation. The rectangular and circular families are built.

An independent review of the diff found four real bugs, fixed: Complete
Task could reopen a task already done elsewhere (it now only ticks); a
widget tick was lost while the app slept; a capture made before the first
launch could hide the old Documents vault; notes written by Siri or the
widget did not reach Spotlight until the next launch.

Still weak:

- Controls use SF Symbols: Control Center draws only symbols, and Kore's
  icons are SVG image sets, not symbol sets.
- The vault in the App Group is no longer visible in the Files app.
- Small widget titles cut at one line.

Screenshots: `v12-native-spotlight`, `-shortcuts`, `-complete-pick`,
`-complete-done`, `-find-notes`, `-widget-light`, `-widget-ticked`,
`-widget-dark`, `-app-after-widget`, `-controls-gallery`, `-control-center`,
`-control-opens-capture`.

## v13: chat, parity screens, design (iOS 27.2 SDK)

The cloud wrote the chat and the parity screens (fc28584, compiled on the
iOS 26 SDK only). Here: built on the iOS 27.2 SDK (no errors), run on the
iPhone 17 Pro simulator with the synthetic vault from `ci/make-vault.py`,
light and dark, against Mario's reference stills.

Works, checked by hand:

- Chat: centred greeting, glass composer with the model pill and mic, the
  history drawer (recents, search, settings, new chat), a saved
  conversation rendered with tool rows ("Read today's note", "Searched")
  and Markdown, and a tap on a [[link]] in an answer opens that note.
- Model picker: Apple Intelligence plus Claude Opus, Sonnet and Haiku, with
  the API key field; Claude needs a key.
- Private notes: the vault tools give a cloud model "This note is private
  and stays on the device" for `Journal.md` (`private: true`) and leave it
  out of searches; the on-device model reads it (run against the tools on
  the Mac).
- Rename from the note's ••• menu renames the file and its title and
  rewrites `[[Project Atlas]]` in the daily note and in Ada Lovelace's note.
- Tasks: Inbox, Today, Upcoming and project chips; the edit sheet moves a
  task to tomorrow (`[[2026-12-06]]` written into the line).
- New sheet with Voice; rows slide open to Pin, Move and Delete.

Fixed here:

- Row swipe never opened (the row's Button kept every touch as a tap), and
  a SwiftUI drag on rows stopped the list from scrolling: now a sideways-only
  UIKit pan (`UIGestureRecognizerRepresentable`), list scrolls, row opens.
- The last rows of All notes and Tasks sat under the floating bar at the
  end of the list: content margin for the bar.
- Apple's model showed a raw "Model Catalog error" on the simulator (the
  system reports it available, its assets are missing): plain message now.
- Chat greeting calmer, as in the reference (smaller, regular weight),
  suggestion chips 44 pt, air between a list and the paragraph after it.
- Synthetic vault: daily notes in `daily/`, where Kore looks for them.

An independent review of the whole diff since 507b298 found, and I fixed:
on-device answers (which may quote private notes) were sent on to Claude
when switching model mid-chat; the private check failed open on unreadable
files, CRLF frontmatter and quoted values; the composer stayed locked after
New chat during a reply; rename rewrote links meant for a same-named note
in another folder and allowed `|#[]^` in names; case-only rename failed on
APFS; the voice memo dropped its last words; Claude's tool loop could end
without a word.

Not verified:

- Claude end to end: no Anthropic key on this Mac.
- Apple's on-device model: "modelNotReady" on this Mac, so the simulator
  can't run it either.
- Calendar events and the voice memo need permissions and a microphone the
  simulator session didn't grant.

Fixed after the report: moving a note now rewrites `[[OldFolder/Name]]`
to the new folder (bare links keep working), and `list_tags` leaves out
tags that live only in private notes for a cloud model (both checked
against the vault code on the Mac).

Still weak:

- Two iOS 27 deprecations left on purpose (`GenerationError`,
  `installTap`), since CI also builds on the iOS 26 SDK.

Screenshots: `v13-{today,all,tasks,task-edit,chat-greeting,chat-answer,chat-model,chat-drawer,note-menu}-{light,dark}.png`, `v13-all-swipe-light.png`.

## v14: Kore Cloud sync (iOS 27.2 SDK)

The Swift port of Kore's sync, tested only against a local test Cloud
(`wrangler dev` on 127.0.0.1, its own owner key, a seeded synthetic vault).
Never Mario's Cloud, keys, vault or Mac app. Debug builds accept a loopback
http Cloud; Release accepts https only.

**Merge parity.** `bench/sync/fixtures.json`: 934 cases recorded from the TS
`mergeNoteText` (614 from every `note-merge.test.ts` call, 320 fuzzed:
frontmatter, CRLF, NFC/NFD, clashes, appends, conflict markers, seed
1234567). Swift agrees on **934/934**:

```
swiftc -O KoreNative/Sync/NoteMerge.swift bench/sync/merge-check.swift -o /tmp/merge-check
/tmp/merge-check bench/sync/fixtures.json
```

The first run had 7 mismatches. All 7 came from the frontmatter-validity
check: TS's YAML parse also rejects a plain line with no `key:` and a
`- item` after a key that already has a value, not only duplicate keys.
The Swift check now covers both.

**End to end** (simulator iPhone 17 Pro, iOS 27.2, test Cloud):

| | Check | Result |
|---|---|---|
| a | Pair from a `korenative://pair` link | In sync ~2 s after the link opened, 39 notes. The untouched starter notes are removed and never uploaded; the Cloud refuses the private note |
| b | Phone edit reaches the Cloud | Byte-exact in `/sync/changes` 2.72 s after the last keystroke (includes the 400 ms save debounce) |
| c | Cloud edit reaches the phone | 0.11 s over the live channel; the open editor reloads and keeps the caret |
| d | Both sides edit while the Worker is down | Worker back in 1.6 s; both edits merged on both sides 0.65 s later |
| e | Cloud deletion | Note in the phone's `.trash` in 0.11 s |
| f | `private: true` note | Never uploaded, nor its empty draft |
| g | Cloud deletes 30 of 38 | Phone untouched after 4 s, Settings shows Paused with the card; "Delete them" then "Delete" applied it in 0.77 s, all 30 in `.trash` |
| h | Disconnect | Cloud pushes stop reaching the phone, notes stay |

Fixed during the run:

- A pairing link opened while Settings was up did nothing (a sheet can't
  open over another): every sheet now closes first, then Kore Cloud opens.
- The same link twice (a double tap) restarted the claim after its one-time
  code was spent: a link already showing is ignored.
- Frontmatter check, from the review: a list after `tags: # comment` or
  `tags: &anchor`, and `key:<tab>value`, were wrongly flagged broken;
  `title: a: b` was missed. Checked against the `yaml` package.
- Settings kept counting the starter notes that pairing had removed.
- Divider lines between rows in Settings and Sync: `listRowSeparator` set on
  the List didn't reach the rows; it is now set on each section.

Not done:

- Disconnect does not revoke the device on the server (the Worker has no
  revoke for a device key); the iPhone stays in the Mac's device list until
  it is removed there. The disconnect copy says so.
- The QR scanner row needs a camera, so the simulator doesn't show it.

Screenshots: `v14-{settings,cloud-off,cloud-synced,cloud-paused}-{light,dark}.png`.

## v15: chat photos, tab shortcuts, Open on folders, share, meaning search (iOS 27.2 SDK)

Checked on the iPhone 17 Pro and iPad Pro 11 simulators (iOS 27.2) with a
synthetic vault (`ci/make-vault.py`), light and dark, driven by XCUITest
(taps, long presses, swipes, Safari and Photos share sheets).

| Area | Result |
|---|---|
| Chat greeting | Kore logo and "Good evening, Mario" once the name is set in Settings, AI |
| + sheet | Camera, recent photos (after access), Photos, Files, Attach a note, Attach today, New chat |
| Photo | A recent photo lands in the composer and in the sent bubble |
| Made with AI | Drawer row opens it; empty state shown (no tool write without Claude) |
| Tab long press | Daily: recent days, jumps to Yesterday. All notes: recent notes, opens one. Chat: recent chats |
| Open on folders | Tab becomes Folder/Folders and opens on the folder page; back arrow reaches All notes; Folders chip returns; Reset stays on folders; off goes back to All notes |
| Day swipe | Left/right anywhere on the page moves a day; vertical scroll and text selection don't |
| Editor settings | Largest text size applies to the next note opened; toggles; Version 1.0 (1) |
| Share extension | Safari link: `- [Example Domain](https://example.com/)` under `## [[Links]]` in today's daily, shown by the app. Photos: saved to `attachments/` and embedded at the end of the day |
| Meaning search | "growing vegetables" (no word match) shows Related by meaning |
| iPad | Rail on the left, beside the pages |
| Home Screen | Kore icon |

Meaning search (simulator, `sentence-en` fallback: the contextual model has
no assets on the simulator):

| Vault | First index | Warm launch | Query |
|---|---|---|---|
| 12 notes | 0.3-0.5 s | ~0 | 34 ms |
| 2000 synthetic notes | 24 s | 0.4-1.2 s (cache read) | 37-39 ms |

A query sent while the index is still building waits for it (1.2 s seen).

Fixed during the run:

- The day swipe never started outside a checkbox or a link: the editor's
  gesture gate only let taps through. It now starts anywhere, but not while
  text is selected.
- The iPad rail never showed: the size class was read in the App, where it
  is always empty. Read in a view, with the rail beside the pages, not over
  them.
- Search showed "No results" over the Related by meaning list, which is
  exactly the case it exists for.
- The second tab kept its old VoiceOver name after "Open on folders" changed.
- Share extension: photos keep their real type (a HEIC stays .heic, was
  named .jpg); thumbnails decoded once off the main thread instead of full
  photos on every redraw; page titles on one line and `(` `)` escaped in the
  link; text shared as styled text or bytes is read too; deprecated item
  loading replaced.
- Chat photos are scaled and encoded off the main thread; only the latest 20
  go back to Claude on each turn (older ones become "(a photo)").
- Meaning index: an update arriving during a build runs after it instead of
  being dropped; the log names the model and the build time.
- Greeting logo: token radius, no shadow.

Not verifiable on the simulator:

- Claude replies (no key): the image block shape was read in code,
  `{"type":"image","source":{"type":"base64","media_type":"image/jpeg",...}}`,
  always JPEG bytes.
- Apple's model (no assets): the chat shows its error with Retry.
- Camera (no camera; the picker falls back to the library).
- Sharing plain text: Safari's edit menu on iOS 27.2 has no Share, and no
  other stock app shares bare text; the path was read and fixed in code.
- The contextual embedding model; ranking with the English fallback is weak
  (Garden is not in the top five for "growing vegetables").
- Simulator builds signed with `CODE_SIGNING_ALLOWED=NO` have no App Group,
  so the share extension writes into its own container there; ad-hoc signing
  with the entitlements was needed for the test.

Screenshots: `v15-{chat-greeting,chat-plus,chat-photo,made-with-ai,tab-longpress-daily,tab-longpress-all,folders-home,settings,share-sheet,share-sheet-photo,search-related,daily-swipe-before,daily-swipe-after,editor-large-text,ipad,app-icon}-{light,dark}.png`.

## v16: native motion pass (iOS 27.2 SDK)

Checked on the iPhone 17 Pro simulator (iOS 27.2) with a synthetic vault,
light and dark, Reduce Motion on and off, driven by XCUITest. The chat runs
on a canned reply (`-KoreDemoChat YES`, harness only) because the simulator
has no key and no Apple model.

| Effect | What it does |
|---|---|
| Chat zoom | The chat opens as a zoom out of the Chat tab button and folds back into it (`navigationTransition(.zoom)`) |
| Thinking glow | Before the first words, the accent glow turns around the composer; it fades out when the reply starts. Still under Reduce Motion |
| Streaming words | New words fade, sharpen and rise into place, one after another; only the young tail runs a timeline, settled text is a plain `Text` |
| + menu | Its pieces come out of the + in Liquid Glass, nearest first, on springs; the + turns into a close; the photo strip stays |
| Daily pager | Days are a horizontal pager that follows the finger with the neighbouring day visible and snaps on a spring; week strip and month picker drive it. Vertical scroll and text selection stay |
| Task tick | Spring overshoot on the box, success haptic, strikethrough sweeping left to right; in Tasks and in the editor checkbox |
| Lists | Rows and cards in All notes, related results and Made with AI ease to 0.95 scale and 0.6 opacity at the scroll edges |
| Free pass | Send/Stop button morphs, the + scrim fades, empty states fade in |

Timings, Release build on the synthetic vault, base = 507544e1:

| Measure | Before | After |
|---|---|---|
| note_open median (n=25/24) | 59.11 ms | 59.23 ms |
| note_open p95 | 63.77 ms | 64.08 ms |
| keystroke_work median, note page, A/B alternating | 1.36 / 1.55 ms | 1.48 / 1.68 ms |
| keystroke_work median, daily, A/B alternating | 1.11 ms | 0.97 ms |

The note page difference (about 0.1 ms) is inside run-to-run drift: a
first single pass read 1.02 vs 1.23 ms, the alternating A/B narrowed it.

Fixed during the run:

- Opening the keyboard on Daily looped layout at 99% CPU: the pager pages
  were sized on both axes; horizontal only now.
- The editor tick crashed on first use: stored properties of the text view
  never get their default values (TextKit 2 init), so the tick table is
  optional.
- A streaming reply grew under the composer instead of keeping the last
  line in view; the transcript now stays pinned to the bottom as it grows.
- The checkbox overshoot left a stripe: the marker's drawing bounds were
  too tight.
- The + menu scrim lightened the screen in dark mode; it uses the black
  `--scrim` token now.

Not done: none of the eight effects was dropped.

Videos: `bench/video/v16-{chat-zoom,thinking-stream,plus-menu,daily-pager,task-tick,lists,dark}.mp4`.
Screenshots: `v16-{plus-menu,thinking-glow}-{light,dark}.png`, `v16-{streaming-words,daily-pager,task-tick,list-edge-fade}-light.png`.

## 0.3.3: keystroke budget (Release build, simulator)

Method: `bench/make-typing-vault.py` builds `Bench/Long 23k.md` (24 KB) and
`Bench/Long 200k.md` (201 KB). Release build, caret placed at the end of a
line near the top of the note, 151 characters typed through the simulator
keyboard, `keystroke_work` read from the console.

| Note | Before (median / p95 / max) | After (median / p95 / max) |
|---|---|---|
| 23 KB | 7.1 / 9.7 / 13.4 ms | 3.0 / 3.2 / 3.6 ms |
| 200 KB | 16.6 / 19.8 / 204 ms | 3.6 / 4.0 / 4.2 ms |

What changed, by measured cost:

- **The headings rail laid out the whole note.** Working out the current
  section placed every heading (`caretRect` per heading), which made TextKit
  build all ~2,300 paragraphs of the 200 KB note. TextKit then renumbers every
  paragraph after the caret on each key: 4.3 ms a key in isolation
  (`NSTextContentStorage updateRangesForTextElement`), against 0.09 ms when
  only the screen is laid out. The rail now reads the section from the line
  drawn at the top third of the screen. Paragraphs built at open: 2,303 → 160.
- **The footer laid out the whole note** on open and after each edit to sit
  under the last line. It now does that only when the page is within two
  screens of the end.
- **Heading folds rescanned the whole note** on any `#` (a tag included); now
  only when the caret is on a heading or a fold is closed.
- **The timer started too early.** `textView(_:shouldChangeTextIn:)` is called
  by the keyboard when the key arrives, before UIKit inserts it; the time in
  between (2.5 ms median, 7 ms p95, the same with autocorrect off) is the
  system keyboard's own bookkeeping, with 12 of ~266 profiler samples in Kore
  code. `keystroke_work` now starts when the text storage begins processing
  a typed key's edit (`willProcessEditing`), which is what it was meant to
  count (edit plus styling). With the old start the
  200 KB note read 7.5 / 11 ms after the fixes above.

The next-frame timer still reads a long p95 under injected bursts (~100+
keys/s queue behind the frame); see "Typing" above.
