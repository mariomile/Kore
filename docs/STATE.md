# Kore working state

## 2026-12-18: Kore Native 0.3.28 on TestFlight (branch claude/project-thread-8mb9ds, not master)

- Shipped: 0.3.26 (202612181155), 0.3.27 (202612181800) and 0.3.28 (202612181907) on TestFlight. The Public beta group went from 0.3.25 to 0.3.29.
- 0.3.27 passed the full gate at 18:57: 944 unit tests (3 skipped, 0 failures), screens in light and dark, perf in 1064 s. Search passed on the 5% rule (40.6 ms against a budget of 30; the last green build measured 40.2 in the same run).
- 0.3.27: X posts as Tauri's card (`Vault/PostSnapshot.swift`), math blocks drawn, Tauri's typing rules and toolbar, sharing an X post keeps it, the caret no longer cuts the first letter of a list item, motion tokens from claude/project-thread-95ndvb applied.
- Found by hand on 2026-12-18 and fixed in d78785228: the first tap after launch sent the caret to the note's end, because the first keyboard takes longer than the 0.6 s hold (test CAR-31). A jump to a heading far down a long note landed a third of a screen off about one time in three, 0.3.26 included: TextKit re-guesses the heights above and UIKit moves the page only about right. The landing is now held until the reader scrolls or types.
- The release gate runs every `KoreNativeTests` suite (33 were never run by it), so it takes about 85 minutes.
- 0.3.28 passed the quick gate (198 unit tests, 2 skipped, 0 failures; screens in light and dark) on top of 0.3.27's full pass, so its speed was not measured; the next full gate is due by 18:57 on 2026-12-19.
- 0.3.28: private link, Export as HTML, who wrote each line, Needs review, pairing over another Kore Cloud, emoji icons removed, and Tauri's own share sheet (claude/project-thread-1lexds). Checked by hand on a stand-in Kore Cloud: pairing in all four cases, Needs review, the HTML export, type icons, an HTML file shared back into Kore. Not checked by hand: the private link on real GitHub and the line authors.
- A shared HTML file: iOS's copy is gone when the share sheet reads it, so `SharedItems` falls back to the file itself and saves its plain words, on one line like every shared text.
- 0.3.28 measured on its own on 2026-12-18 at 20:28: green on every budget. The caret timings (`focus*`) have budgets since then.
- On TestFlight: 0.3.32 (202612191254), uploaded 2026-12-19 14:05, full gate and sixteen end-to-end flows green on 2c168c5af; in Public beta, waiting for Beta App Review (as are 0.3.30 and 0.3.29). 0.3.31 (202612190640) reached internal testers only: 0.3.32 holds all of it. In 0.3.32: the blocks work (claude/project-thread-d128e3, merged at cc4e04e0) plus what its end-to-end flows found: Move up and down step over the next block across a blank line as on Tauri (shared EditorCore/BlockModel.swift), the zoom bar no longer covers the first line, a swipe back leaves the zoom before the note. Known and left: a paragraph of several lines is not stepped over. In 0.3.30: the one X post card, and a deleted vault drops its sync records. No build uploads without `scripts/e2e-gate.sh`: twelve flows on the Release app with TestFlight's rights, the real share sheet included, with the vault out of its reach as on an iPhone (`EndToEndTests`). 0.3.31: the Today widget reads a copy the app leaves in the App Group (`TodayDigest`) and queues its ticks there, each for its own vault. iCloud Drive shows only where its container answers: no signing profile has it yet. Silent push (claude/project-thread-2h6hj7) is merged: its upload turns Push Notifications on for the App ID (Mario's OK, 2026-12-19, for that capability only). An X post's card is found and drawn at any list depth (`EditorSyntax.xCard`), and an X link pasted in an empty bullet takes its place. Vaults stay in Documents, as in Tauri: moving them to the App Group was built, tested and taken out on 2026-12-18 (it is in git at 380dd2ff9), since the share sheet needs only the group inbox and `share-targets.json`, which 0.3.29 has. Next, 0.3.31: the widgets read a small digest the app writes to the App Group, as Tauri's daily widget does, and ticks go through the group inbox. Block selection as Tauri's (no page slide, no circles, cards on the text column, VoiceOver marks; `bench/feedback/2026-12-18/block-select-align`). Sharing a video or an article into a folder keeps the whole text, checked on the simulator (`bench/feedback/2026-12-18/share-full-content`), without a wiki's notice boxes. A table or a code block is one block to the selection. With "Start with a bullet" off an empty day no longer lays itself out for ever (also in 0.3.28). Share sheet (`bench/feedback/2026-12-18/x-post-share`): every TestFlight build up to 0.3.28 was signed without the App Group, so the sheet, its note list and the widgets reached no shared storage. `testflight.sh` now signs the archive with it and refuses to upload without it. Vaults made before stay in the app's Documents and open from there (`VaultLibrary.deviceRoot`): the sheet and the widgets cannot read those, so a share lands when Kore opens and the widgets stay empty for them. X's public endpoint answers 403 to everybody since 2026-12-18 (Tauri's `post-embed.ts` reads the same one): native reads FxEmbed's next. The TextKit 1 editor belongs to claude/project-thread-sxwqdu. Next, 0.3.33: the note header shows tag-only lines' tags, a round back button, no empty properties card.
- On TestFlight and in Public beta on 2026-12-20, each with its CHANGELOG notes and waiting for Beta App Review: 0.3.36 (202612201136), 0.3.37 (202612201555) and 0.3.38 (202612201609). 0.3.36 holds 0.3.33, 0.3.34 and 0.3.35, which were never uploaded.
- 0.3.39 (202612202015) on TestFlight and in Public beta on 2026-12-20 at 21:28, waiting for Beta App Review: bullets fold and open from their chevron (the `+ ` marker, as Tauri), a zoom swipes back one level, the TextKit 1 engine is gone, and Return after a folded bullet follows the shared `BlockModel.returnAfterFoldedBullet`. It passed the full gate at 21:15 (1135 unit tests, fuzz, screens, speed, 28 end-to-end flows in light and dark), so a quick gate can lean on it until 21:00 on 2026-12-21. Three speeds passed on the 5% rule against 0.3.38: search 35.0 ms (budget 30) and Kore's part of a later tap 0.7 and 0.8 ms (budgets 0.6 and 0.7).
- 0.3.40 (202612202313) on TestFlight and in Public beta on 2026-12-21 at 00:27, waiting for Beta App Review: the Astra round 2 fixes (safe writes through `Vault.change`, `NoteWrites` keeps each file's last result, `BlockLanding`, `TypeSource.values`, newest task scan wins), a block moved to a day leaves its page only once it landed there and Undo takes back exactly those lines, and `removeBlock(String, from:)` is gone. Full gate green at 00:13 (1144 unit tests, fuzz, screens, speed, 28 flows light and dark), so quick gates can lean on it until 00:00 on 2026-12-22. Search 35.4 ms and the later-tap parts passed on the 5% rule against 0.3.39.
- 0.3.41 (202612210041, b68c47c18) in Public beta on 2026-12-21 at 10:10, waiting for Beta App Review: the new iPhone chat, search snippets without property lines, the outline handle inset.
- 0.3.42 (202612211213, a5612ec3e) on TestFlight on 2026-12-21 at 13:23: faster typing in long notes, the hold menu on blocks, hold a tab, swipes on note rows, empty lines between blocks, the crash on deleting over a line of tags alone (8252513e6). Full gate green at 11:14 on d7042a51e (1173 unit tests, fuzz, screens, speed), then 28 flows and the gesture, selection and block flows in light and dark, so a quick gate can lean on it until 11:00 on 2026-12-22.
- The simulator can decide a hardware keyboard is attached and keep the on-screen one away: `test22ThePageGoesOnBehindTheKeyboard` then fails on a missing keyboard edge. Set `AutomaticMinimizationEnabled` and `HardwareKeyboardLastSeen` to NO in the simulator's `com.apple.keyboard.preferences` before the flows.
- Beta App Review takes only two builds a day: 0.3.42 was refused at 13:40 on 2026-12-21 and is retried every hour.
- Search is as fast in 0.3.40, 0.3.41 and 0.3.43 (41.8, 41.7 and 42.0 ms, 48 searches each, interleaved in the simulator): the 35 to 40 ms differences between gates are the Mac, not the app. The index lookup is about a third of it.
- 0.3.43 next: a selection lit from each line's text column (`UI/SelectionRects.swift`, one `selectionRects` override in `UI/NoteChrome.swift`), and handles that keep off the letters they hold (`UI/SelectionHandles.swift`, from claude/project-thread-sxwqdu).
- Also in 0.3.43, on 8mb9ds: PR 1061's task states, `%%comments%%` and footnotes, and the Mermaid/KaTeX pages in `UI/WebEmbedPage.swift`. `TaskMarks` (`Vault/Tasks.swift`) is the one definition of a task's box: `[/]` and `[>]` are open, `[-]` closed, in the editor, Tasks, widgets and chat. Core (Tauri, CLI) still reads those three as plain words; `VaultIndexParityTests` names that difference. The full gate runs on all of it from 2026-12-21 at 15:30.
- 0.3.38 passed the full gate on 2026-12-20 at 16:31 (1141 unit tests, fuzz, screens, speed, 25 end-to-end flows in light and dark), so a quick gate can lean on it until 16:00 on 2026-12-21. Two speeds were over budget and passed on the 5% rule against 0.3.37: search 35.2 ms (budget 30) and Kore's part of a later tap 0.7 ms (budget 0.6).
- In 0.3.38: `NoteEditor.Coordinator` is split by subject (`UI/NoteEditor*.swift`), and every rename, move and delete of a note or folder goes through `VaultStore.taking`, which waits for queued saves (`Vault/NoteWrites.swift`) off the main thread; a note open in another tab follows its file. The Mac shares the store but its editor does not report its saves there yet.
- The editor stays on TextKit 2 (Mario, 2026-12-20). The editor thread (claude/project-thread-sxwqdu) removes the TextKit 1 engine on top of 0.3.38; its bench is not needed any more.
- Not done: the APNs key (Mario: later); the same flows on a real iPhone.

## 2026-12-17 (afternoon): Kore Native iPhone sync as quick as Tauri, for 0.3.26 (branch claude/project-thread-8mb9ds, not master)

- Mario: Native iPhone sync felt slower than Tauri ("Preparing notes", then the spinner). Causes: the list waited for a full folder check before showing and sync started after it; "Preparing notes" showed on every big re-read (every update); the foreground pass turned the pill every time.
- Landed: launch shows the list the index stored (`Vault.storedNotes`, `VaultStore.showStored`) and pulls at once; "Preparing notes" only for a first listing that never finished (meta `listed`); the return-to-app pass is quiet and turns the pill only after a second; the pill keeps offline or error through a short retry; coming back during a backoff keeps its retry time; launch passes run once per vault. Space used is Tauri's meter (notes, history, trash, PDFs and images, plan, GB) from the Mac's `CloudDevices` decode (95ndvb 220ea359).
- Measured on the simulator, 5,000 notes: warm launch on Today with no Preparing; after every file changed it still opens straight away and reads behind. Against a Kore Cloud on this Mac: edit to Kore Cloud 307 ms, another device's write on screen 11 ms after return (`SyncSpeedTests.testEditsAndOtherDevicesWritesArriveWithinASecond`, both under 1 s). The perf gate now fails a launch with an index that shows Preparing (`first_read_shown`).
- Not done: a stale stored row of a note deleted while the app was closed can open for the moment before the check removes it.

## 2026-12-16 (late): long notes on the iPhone, for 0.3.26 (detached from `kn-scroll`, not merged)

- Landed: the iPhone half of PR 1033 on the 0.3.25 code. A note is styled where it shows and fills in behind the reader (`UI/PageFill.swift`, `PageHeights.swift`, `NoteScan.swift`), a reload replaces only the lines that differ and keeps the reading position, a table is measured once per pass. It replaces `kn-longnote` (0468dd71f), which the PR grew from: do not merge both.
- Added on top: the days Daily gets ready take turns filling in, one note a frame, and learn when another tab is on screen.
- Verified: app and test sources typecheck. Not run: unit tests (`LongNoteTests` is in the release gate's list), the UI tests, the perf gate, any screen by hand.
- Next: run the gate, then by hand: a far jump and a reload in a long note, the tap that places the caret, swiping between long days.

## 2026-12-16 (evening): Kore Native 0.3.25, the seven bugs Mario reported (branch claude/project-thread-8mb9ds, not master)

- 2026-12-17: Kore Native 0.3.25 (202612170227) on TestFlight after a green gate (640 unit, 7+7 screens, perf), in the external group Public beta, submitted for Beta App Review (Waiting for Review). 0.3.26 (sharing into any folder, plus review fixes: a link to a huge file stops at its headers, a note is never written over) is on local branch `kn-026`; 0.3.27 (Tauri's typing rules, a third Return leaves code) on local `kn-027`. Neither is built or tested on the simulator yet.
- 2026-12-17, night: the gate stopped 0.3.25 on speed against 0.3.23 (launch 506 ms against 430, search 39.7 against 35.9, typing in the 300 KB note 22.8 ms per key against 19.2). Fixed, not excused: tabs off screen are built after the first frame (276 ms), search joins notes by id (35.7 ms), and the long-note half of Tauri PR 1033 moved here from 0.3.26 (2 ms per key). Memory peak 91 MB: the meaning vectors were held twice. A tap low on a long note sent the page to its end and back: UIKit's own scroll is ignored while the tap's caret is held. 0.3.26 (branch `kn-026`, local) keeps sharing into any folder. Two `SearchTests` are outdated (`testOperators`, `testTagSuggestionsAndFilters`): update them in 0.3.26.
- Landed, with the cause found for each: properties wider than the page (a long value set the panel's width); the caret shown high and then moved (UIKit focuses the note before it places the tap, then places it up to twice more); the saved X post card drawn about 450 pt past its text, with "On this day" inside it, which also read as a long note that never ends (reproduced on the old code); `###` raw in a quoted card; pictures decoded again by each note at the moment they came on screen (now one shared cache, 48 MB, the next two ready ahead); the dots under the week cut by the page below; a day page built from nothing in the middle of every swipe (`UI/DayPager.swift` now keeps two days ready on each side, built at rest).
- Measured on the simulator (60 Hz) with eight days full of posts and tasks: a day change went from a 50 to 118 ms stop, frames up to 146 ms, to no missed frame in 48 changes; scrolling such a day from frames of 39 to 48 ms to 16.7. Building a page at rest still takes 43 to 48 ms.
- 120 Hz (Mario, 2026-12-16: "Sia macOS che iPhone devono girare a 120hrz pieni"): the release gate now counts missed frames swiping, scrolling and typing in Daily, budget 0 (`bench/make-days-vault.py`, `perf-gate.sh`). Not proven at 120 on a real iPhone, and typing in the 300 KB note still misses frames (0.3.26).
- The gate's screens, in light and dark: Settings reach, `DailyScreenTests`, the caret, the properties' width.
- Queued for editor parity: `KoreNative/Vault/TypingRules.swift` from claude/project-thread-95ndvb (3c70fce1), shared with the Mac, is wired in through the editor rules layer.

## 2026-12-15 (later): Kore Native's own index, for 0.3.25 (local branch `kn-index`, on top of `kn-sync`, not merged)

- Landed: the iPhone app indexes the vault itself (`apps/ios-native/KoreNative/Vault/Index/`), since Kore Cloud never syncs `.kore/`. Search, filters, backlinks, tag and type counts, titles and tasks come from it, with Kore's rules. Kept in Application Support per vault, read again from `Vault.wrote` and the paths sync writes. Also: ticking an `@repeat` task in the editor adds the next one (`TaskRepeats.occurrences`), saves wait 0.8 s as on the Mac, and daily folder and format are found from the files. The old list, search and tag fallbacks are gone.
- Verified: `VaultIndexParityTests` holds the app to what `packages/core` says of three made-up vaults (`ci/index-fixture.ts`, written from master a625c3b), and 100,000 random notes read the same in both. 36 unit suites green on the simulator, plus 2,000 random edit sequences. On 4,625 synthetic notes (Mac, optimized build): first build about 0.6 s, one small note 0.4 ms, a 300 KB note about 12 ms.
- Not verified: any screen by hand, the UI tests, the perf gate, a real iPhone.
- Known gaps: a backlink shows the line of the link, not the whole block; frontmatter with a list or map as a key, or a block text indented with tabs; pinned order is not read.
- Next: by-hand pass on the simulator, the perf gate, then merge. The Mac app must adopt the new `Vault` signatures.

## 2026-12-15: Kore Native 0.3.23 on TestFlight (branch claude/project-thread-8mb9ds, not master)

- Landed: types keep colours and untouched bytes, option and property renames reach the notes (7c5c690df, 3780d9632); note templates, Date and time, task reminders, Automations, Convert layout (610e32545); first speed round with perf budgets in the release gate (3a5c3c07c); motion tokens shared with the Mac app (5df0caa45).
- Verified: types by hand on a synthetic vault with the files read back, plus 38 tests; settings 47 tests; speed round 343 unit tests, 0 failures, and `perf-gate.sh` green. Numbers against Tauri in `apps/ios-native/bench/instant.md`. Motion tokens: typecheck and `gen-tokens --check` only, no screen uses them yet.
- Landed next: the full type editor, tag rename across the vault with undo, the title arrow folding only the properties, and notes that join a type starting with its template, starting values and created day (`Vault/TypeJoin.swift`). 84 type and tag tests and the title UI test pass, checked by hand in light and dark on a synthetic vault with the files read back.
- Shipped: 0.3.23 (202612151538), 510 unit tests, settings reach in light and dark, perf gate green. One timing (CPU seconds while typing, 6.2 against 6.1) passed on the new same-run comparison with the last green build (6.5); budgets unchanged.
- Speed rule (Mario, 2026-12-16): a timing over its budget passes when the last green build, measured in the same run on the same Mac, is over it too and the new one is at most 5% slower. Budgets stay where they are. 0.3.24 was held by launch, 528.6 ms against 525.3 for 0.3.23 (budget 500).
- Public beta (Mario, 2026-12-16, "Sì, beta pubblica"): when 0.3.25 is ready it is uploaded, added to the external TestFlight group "Public beta" with its CHANGELOG notes, and sent to Apple's beta review. Uploads are no longer internal only (`scripts/export-upload.plist`).
- Shipped: 0.3.24 (202612161335), uploaded 2026-12-16 14:42. The speed check was skipped once on Mario's word ("Sì, carica ora"), logged with the numbers in `apps/ios-native/bench/release-gate.md`. Checks 1 to 5 passed on the same app code (2a09fd6d5): 532 unit tests, settings reach in light and dark. The next build passes all six. The speed check still compares with 0.3.23, the last build that passed it.
- Found while measuring: the speed check stopped on a different timing from run to run because the Mac varies, not the build. In turns, 0.3.23 and 0.3.24 are level (264 searches each, 24 typing rounds each). Dead end: the first typing round is not the slowest, so no warm-up is thrown away. Why the Mac slows down is still open (idle against in use was not measured).
- Written on the local branch `kn-launch`, not run yet: 64 searches a run instead of 8, and the last green build takes turns with the new one. Budgets unchanged.
- Queued after 0.3.25: the share sheet saves the full content into any folder, one note per source (Tauri PR 1030, 11cf35ce; spec in `apps/ios-native/bench/spec/share-any-folder/`). Storage and extraction go in `Vault/`. The coordinator reports that Mario approved the look on 2026-12-16, so the UI and the same folder picker in New note are no longer on hold. Also from Tauri's check: Done returns to the sheet from any folder level; the chosen folder leads Recent even when empty; YouTube titles drop " - YouTube" and the note keeps the plain `watch?v=ID` link; a top-level folder row shows only its count ("No notes yet" when empty); the "note of its own" hint sits under Where.
- Queued after 0.3.26: editor parity with Tauri, from `apps/ios-native/bench/spec/editor-audit-2026-12-16/` (the audit puts the iPhone editor at 86% of Tauri's behaviour, the Mac at 39%). First the Return, Backspace, Tab, paste, table and IME rules move out of `NoteEditor.swift` into a UIKit-free `UI/EditorRules.swift` both apps use, with harness rows from the audit's cases. Then the gaps: math, text substitutions, two input rules, leaving a code block, folding a bullet, two shortcuts, one paste case, and Math and Attach file in the slash menu. The same shared rules make the next occurrence when an `@repeat` task is ticked inside a note, as Tauri does (`note-session-state.ts`); today only the Tasks page does.
- Queued with 0.3.25's checks: body search, backlinks and tag filter give the same counts as Tauri's core on one large synthetic vault. `VaultIndexParityTests` already compares them on three small ones. Reported gaps against Tauri before the index: body search 3 against 144, backlinks 112 against 252, a tag 1 against 440.
- 0.3.24: Kore Cloud sync as on the Mac, merged from `kn-sync`. An edit sends only its own path; 5 ms against 273 ms on 5,000 notes. The Mac app must adopt `onLocalChange([String]?)` and `.koreVaultWrote`. Held before upload on 2026-12-16: after the first pause, the rest of an incoming wipe could land on the next sync. Now no incoming deletion lands before the last page, and the saved cursor stays before the first one, as in Kore PR 1024.
- Decision (Mario, 2026-12-15): 20 deletions or more at once wait for the user's yes on every app, whatever the vault's size (`CloudSyncEngine.massDeletionFiles`, also used by GitHub sync). It replaces 100 files or a quarter of the vault.
- A private note is read line by line and fails closed: a mistake elsewhere in its properties never makes it public (`NoteText.isPrivate`). The key stays case-insensitive on the iPhone; Tauri's is case-sensitive.
- 0.3.25: on-disk SQLite index as on Tauri, on the local branch `kn-index`; needs the hand check, UI tests and the perf gate. 0.3.26: 300 KB note, on `kn-longnote`.
- Decision: native motion is three springs (snappy, smooth, bouncy) and a fade, from `design-system/tokens/spacing.css`. The web views keep "no bounces, no springs" (`docs/design.md`, Motion).
- Discoveries: the simulator runs at 60 Hz and refuses Animation Hitches, so 120 Hz needs a real iPhone. For the 300 KB note, estimating the end in characters and deferring the full layout by a frame were both undone: the page height moved while scrolling. `EditorScrollTests` fails on a height swing (7603 to 8044) that predates this work.
- Next: ship 0.3.24, hand-check and ship 0.3.25, then 0.3.26; then smoothness measures in the gate and micro-animations with videos; cherry-pick the Mac's `ChatController.instructions` (9da44842).

## 2026-12-14 (later): Kore Native 0.3.22, Craft-style block selection, design system on every page (branch claude/project-thread-8mb9ds)

- Shipped to TestFlight 0.3.22 (202612141139). Block selection: cards from the TextKit 2 layout fragments that follow every relayout (the cause of "2 selected, 1 highlighted": an edit while selecting reflowed the text and left the cards behind), syntax stays hidden while selecting, select circles in the gutter, tap toggles, hold-drag carries every selected block in order with one undo, count and Done in the action bar. Settings subpages, Memory, Versions, Recently deleted, Vaults, type and base pages, collection cards, canvases, chat drawer and onboarding on KorePage and KoreSection.
- Verified: release gate green (434 unit tests including the new BlockSelectionTests, settings reach in light and dark). Before and after shots in `apps/ios-native/bench/screenshots/ds-before-after-2` and `bench/screenshots/selection`. Raw-size ratchet 424 (from 656).
- Open: AI in Kore stays a List (its personality rows swipe). Onboarding has no shot (the shots test cannot reach it with a vault path). The stacked drag preview is covered by unit tests, not a screenshot.

## 2026-12-14: Kore Native 0.3.20 and 0.3.21, design system on the iPhone (branch claude/project-thread-8mb9ds, not master)

- Shipped to TestFlight: 0.3.20 (202612140749), then 0.3.21 (202612140919). 0.3.20 made each settings row own its sheet (`UI/SheetRow.swift`) and fixed agent write-in timing. 0.3.21 applied `bench/spec/kore-native-design-system.md` to the screens: tokens generated from the CSS (`scripts/gen-tokens.mjs`, `KoreNative/Design/KoreTokens.gen.swift`, now read by Palette and Corners); components in `KoreNative/Design/KoreComponents.swift`; Notes home, All notes, folder, Sort and Filter sheets, Tasks, Settings and its pages, note, Daily and chat migrated.
- Verified: release gate green (426 unit tests, 0 failures, settings reach in light and dark). Before and after shots of 13 screens in light and dark in `apps/ios-native/bench/screenshots/ds-before-after` (`KoreNativeUITests/DesignShotsTests`), reviewed side by side.
- The gate now runs `gen-tokens --check` and `scripts/ds-ratchet.sh`, which counts raw sizes outside Design/ (baseline 656, from 1072; it only goes down).
- Discoveries: a SwiftUI `.sheet` on a Group or a Section is copied onto every row, so no sheet opens; a sheet hosted on another row breaks once that row scrolls away. The tapped row must own its sheet.
- Open: the Settings subpages are still system Lists (new fonts and glyphs, no KoreCard yet); the type-view sheets and the Link sheet are not fitted to their content.

## 2026-12-13: Native vs Tauri perf bench (branch kn-scroll)

- Repeatable bench `apps/ios-native/bench/perf-vs-tauri.md` (+ `perf-vs-tauri.sh`, raw in `bench/raw/2026-12-13/`) on the synthetic 5,000-note vault. Native 0.3.14 (HEAD 0fca0fbc2, Release) vs Tauri master 0.212.0: Native wins RAM (71 vs 206 MB idle, 78 vs 304 MB peak) and list scroll, ties 300 KB scroll, launches about 15% faster; it loses note open (20 KB 210 vs 95 ms, 300 KB 923 vs about 700 ms) and search (about 280 vs 80 ms).
- Next: ranked list at the end of the bench doc (note open, search, launch regression from 0.6 s to 2.0 s in-app).

## 2026-12-11 (night): Kore Native 0.3.12, bases as database pages (branch claude/project-thread-8mb9ds, not master)

- Shipped: saved views and View options on type pages, collection fences as live cards in notes, read-only canvas boards, and `.base` files as database pages (table, board, gallery; view edits written to the file; cell edit; new row) plus `![[X.base#View]]` cards. Base engine ported to Swift (`apps/ios-native/KoreNative/Vault/Base*.swift`). Fixes: Focus mode caret after the frontmatter, relation picker hides linked notes, On this day excerpt.
- Verified: BaseEngineTests 24 and the type, collection, canvas, editor and parity suites (166 tests, 0 failures); base page, board, gallery, view add/rename/sort/delete, cell edit, new row and the embed checked by hand in light and dark, screenshots `apps/ios-native/bench/screenshots/v312-base-*`.
- 0.3.13: `.base` YAML block scalars (`|`, `>`, chomping, indent indicators) and double-quoted escapes now read as core's `yaml` package does (shared `TypeYAML`, so type notes gain it too). `this` already matched core (null on master), pinned by a test. BaseEngineTests 27.
- Next: parity audit batch 1 (`apps/ios-native/bench/parity-audit-2026-12-11.md`).

## 2026-12-11 (evening): Kore Native 0.3.7 (branch claude/project-thread-8mb9ds, not master)

- Shipped: type editor, editable table cells (#935), pinch the day to the month (`UI/MonthZoom.swift`, window-level pinch in `PinchIn`), hold Back for history (`UI/BackHistory.swift`).
- Daily bug from the device (feedback/2026-12-11): iCloud-evicted pictures (`.name.icloud`) were invisible, so never downloaded; fixed in `VaultLayout.present` + `EditorImages.download`. Gap above On this day came from the trailing empty line repeating a picture's room (`NoteChrome.trailingLineTop`). Fold jump fixed by a top-anchored, re-measured footer that holds the page length. Diffs in `bench/visual-parity.md`.
- Verified: KoreNativeUnit 467, 0 failures; DailyParityTests 3 green light and dark. Pre-existing UI failures (also red before today's work): DailyHeaderTests.testBlockDragDownDoesNotOpenSearch, EditorScrollTests.testLongNoteScrollsWithoutJumpsOrGaps, LinkLookTests (3).
- Next: chat parity with PR 937, then parity audit batch 1 (`bench/parity-audit-2026-12-11.md`).

## 2026-12-11 (later): Kore Native 0.3.6, About this note, What's new, editor batch 2 (branch claude/project-thread-8mb9ds, not master)

- About this note (first row of the ••• menu: tasks, latest decision via `Vault/LatestDecision.swift`, agents of the week, Ask about this note opening Chat with the note attached) and What's new (Tauri #918 port: `Changelog` in `UI/WhatsNew.swift`, update toast, Settings row; `CHANGELOG.md` in `## v (date)` with New / Faster / Fixed, enforced by `testflight.sh`).
- Editor matrix `apps/ios-native/bench/editor-use-cases.md`: 476 rows, 0 untested (354 covered, 104 fixed, 13 manual, 5 decision). Root causes of batch 2 listed at its top. New suites `EditorUIRowsATests`, `EditorUIRowsBTests`, `EditorGestureATests`.
- Verified: KoreNativeUnit 453 tests, 0 failures (fuzz 2000 included); UI tests EditorGestureATests, NoteAboutTests, WhatsNewTests green in light and dark (1 skipped: software keyboard). Commit a1a81b18.
- Parity: the type editor (Tauri `TagConfigDialog`, #930 Target/Of rule) exists on Tauri iPhone and not on Native; noted in `bench/parity.md`. Next: port it, then pinch through time and trail.

## 2026-12-11: Kore Native 0.3.5 editor batch 1 (branch claude/project-thread-8mb9ds, not master)

- Zero-bug editor program: `apps/ios-native/bench/editor-use-cases.md` lists 476 use and edge cases (244 covered, 82 fixed, 150 untested, all UI-kind: gestures, IME, rotation, hardware keyboard, blocks). Root causes fixed are listed at its top.
- Tests: `EditorHarness` hosts the real editor; `EditorKeysTests`, `EditorContentTests`, `CaretRectTests`, `EditorUndoRegressionTests`, and `EditorFuzzTests` (random edit sequences, `KORE_FUZZ_SEQUENCES`, default 2000; invariants: no crash, file equals text, stable reopen, full caret inside the container, undo-all exact). `FuzzShrinkTests` shrinks failing seeds (`KORE_SHRINK=seed,seed`).
- Verified: KoreNativeUnit 301 green; fuzz 2000 green (0 failures in 2000 sequences); EditorIMETests 7 green.
- Next: UI-test the 158 rows, then About this note, then What's new (Tauri #918), then pinch and trail.

## 2026-12-10 — Kore Native 0.3.4 work (branch claude/project-thread-8mb9ds, not master)

- Drag any block to a day (header reads "Move to Fri, Dec 11"), hold a word to link it (lens with type and folder; carry up still moves the block), agent ink from the Kore Cloud feed (away card on today, marks with Keep, Undo, Why, See changes), per docs/agent-attribution.md "On a client without git".
- Verified: DayDropTests, HoldLinkTests (4), AgentInkTests (2) green in light and dark; FormatTests.testFindAndReplaceSaves fails identically on 0.3.3 (simulator keyboard focus).
- TestFlight upload blocked: Xcode needs Mario's App Store Connect sign-in again.
## 2026-12-21 — 0.233.0

- Shipped #1068 Readwise highlights sync on Kore Cloud (15-min cron, /readwise/connect|status|sync), Worker 0.11.0.

## 2026-12-21 — 0.232.0

- Shipped #1064 + #1065 X bookmarks sync on Kore Cloud (15-min cron), Worker 0.10.1. No app UI yet.

## 2026-12-19 — 0.231.0

- Shipped #1051 vault layout via Kore Cloud (GET/PUT /sync/layout), Worker 0.9.6.

## 2026-12-18 — 0.230.0

- Shipped #1046 silent push to paired iPhones + #1047 push retries, Worker 0.9.5. Off in production until APNS_KEY and APNS_KEY_ID secrets are set.

## 2026-12-17 — 0.229.1

- Shipped #1037 corner tab drops pick the nearer outer edge (split panes follow-up).

## 2026-12-17 — 0.229.0

- Shipped #1035 split panes as tabs with free tiling (Mac).

## 2026-12-16 — 0.228.0

- Shipped #1030 iPhone share sheet saves full article/transcript to any folder; #1029 privacy keys case-insensitive, Worker 0.9.3.

## 2026-12-16 — 0.227.0

- Shipped #1026 Worker 0.9.2 carries the fail-closed privacy check to installed Workers.

## 2026-12-16 — 0.226.0

- Shipped #1024 Kore Cloud holds paged incoming deletions until a wipe is ruled out; private survives broken frontmatter.

## 2026-12-15 — 0.225.0

- Shipped #1022 mass-deletion guard flat 20 files everywhere (git sync, Kore Cloud client, Worker 0.9.1, kore sync).

## 2026-12-15 — 0.224.0

- Shipped #1020 Mac two-finger swipe back removed (back = < or ⌘[, history on right-click).

## 2026-12-14 — 0.223.0

- Shipped #1018 typed note fields drawn inside the editor (one layout per open). Mac/Windows also get #1016 (0.222.0 Mac build never got a runner).

## 2026-12-14 — 0.222.0

- Shipped #1016 type saves keep option colors, unchanged save byte-identical.

## 2026-12-14 — 0.221.0

- Shipped #1014 Instinct logo in Connect Agents.

## 2026-12-14 — 0.220.0

- Shipped #895 cheap storage meter + background device poll pause (Worker 0.8.9), #894 create_note folder (Worker 0.8.10), #1006 move_note (Worker 0.9.0).

## 2026-12-14 — 0.219.0

- Shipped #1011 Settings Connect Agents (iPhone connects via own key).

## 2026-12-14 — 0.218.0

- Shipped #1009 Disconnect device from Kore Cloud (Worker 0.8.8).

## 2026-12-13 — 0.217.0

- Shipped #1007 On this day + Incoming backlinks start collapsed.

## 2026-12-13 — 0.216.0

- Shipped #1004 every agent named in Activity, only own commits count as owner.

## 2026-12-13 — 0.215.0

- Shipped #1000 Kore Cloud Versions + Recently deleted (Worker 0.8.6), #1001 pages settle in + no focus restyle stalls, #1003 folder move doesn't pause sync (Worker 0.8.7).

## 2026-12-13 — 0.214.0

- Shipped #998 Kore Cloud never loses a note (Worker 0.8.5).

## 2026-12-13 — 0.213.0

- Shipped #955 fewer scroll/typing stalls in long notes and photo-heavy pages.

## 2026-12-13 — 0.212.0

- Shipped #995 While you were away from last write, bookkeeping excluded, per-agent Undo.

## 2026-12-13 — 0.211.0

- Shipped #993 agent history names Claude (MCP scheduled runs, git commits).

## 2026-12-13 — 0.210.0

- Shipped #991 iPhone Kore Cloud vault stays on device, offer to move out of iCloud Drive.
- Shipped #989 Kore Cloud paused mass deletion stays paused until confirmed (Worker 0.8.4).

## 2026-12-13 — 0.209.0

- Shipped #988 iPhone Notes home lists every unpinned type.

## 2026-12-12 — 0.208.0

- Shipped #986 Mac scroll without stalls, instant page change (no fade), atomic note open, lag log click→visible.

## 2026-12-12 — 0.207.0

- Shipped #984 assets folder under Folders (PDFs on its page), assets/audio-memos protected like daily/notes.

## 2026-12-12 — 0.206.0

- Shipped #907 per-site pasted link look + YouTube moment chips.
- Shipped #902 iPhone block selection card whole, swipe/tap clears.
- Shipped #931 type rename keeps fields, notes and saved views; binding can't overwrite another type.

## 2026-12-12 — 0.205.0

- Shipped #980 callouts without left bar, rounded tinted blocks.
- Shipped #981 tab keeps scroll after Back showed note from top.
- Shipped #979 iPhone All notes count excludes daily notes (same in Settings).

## 2026-12-12 — 0.204.0

- Shipped #976 iPhone Back/••• fixed position across pages.
- Shipped #975 first vault read progress (Mac sidebar + search, iPhone search).

## 2026-12-12 — 0.203.0

- Shipped #973 note tab restores reading position and caret.
- Shipped #972 Mac Tasks rows keep header edges at every width.

## 2026-12-12 — 0.202.0

- Shipped #968 links during first vault read open the real note (no empty copies).
- Shipped #970 Mac right sidebar shared edges + chat rail empty state.

## 2026-12-12 — 0.201.0

- Shipped #966 Back restores scroll in a note left several pages ago.
- Shipped #967 iPhone 44pt touch targets, task rows without white band, Pinned hint aligned.

## 2026-12-12 — 0.200.0

- Shipped #963 open bases/canvases/PDFs follow a moved or renamed folder.
- Shipped #962 split pane close + right sidebar toggle in the page corner (tabs in sidebar). Internal: #959 shared cloud path-sync engine, #960 core barrels, #961 watcher/reconcile convergence.

## 2026-12-12 — 0.199.0

- Shipped #957 Canvases page previews + New canvas + Archived fold.
- Shipped #956 rename a note from its title even when named by file or frontmatter title.

## 2026-12-12 — 0.198.0

- Shipped #941 no freeze on long notes (index/backlinks), vault-wide task counts reused, no double layout on resize.

## 2026-12-11 — 0.197.0

- Shipped #952 view-transition CSS scoped to html (faster style recalcs).

## 2026-12-11 — 0.196.0

- Shipped #940 search palette / Graph freeze fixes, faster list pages.

## 2026-12-11 — 0.195.0

- Shipped #938 folder-shaped subfolder cards (code already in 0.194.0 build), #946 Kore Cloud holds mass deletion as one set, #948 Settings > Sync lists the notes of a paused deletion.

## 2026-12-11 — 0.194.0

- Shipped #928 sidebar search keeps full height with Tabs in sidebar (Mac).
- Shipped #930 relation Target lists only types with icons; dropdowns stay in window (Mac + iPhone).
- Shipped #929 picker search fields aligned with results (Mac).
- Shipped #903 iPhone hold gestures, #925 smooth swipe back, #933 sidebar split/reopen, #934 type pages w/o Mentioned in, #935 instant picked values, #937 calmer chat + note links.

## 2026-12-11 — 0.193.0

- Shipped #924 closed right sidebar leaves no empty strip (Mac).
- Shipped #926 Tabs in sidebar: tab bar removed, full-height pages, toggles moved (Mac).

## 2026-12-11 — 0.192.0

- Shipped #916 no blank flash on page change (hold + fade), fields render with text, 120 Hz ProMotion drawing on Mac.

## 2026-12-11 — 0.191.0

- Shipped #921 built-in Terminal removed; open Terminal tabs close on load.

## 2026-12-11 — 0.190.0

- Shipped #917 right sidebar describes the open page (tasks, decision, agents, Ask about this note); iPhone under About this note. Calendar/Terminal/Browser panels removed.

## 2026-12-10 — 0.189.0

- Shipped #918 What's new: in-app changelog in Settings > About + post-update toast (Mac + iPhone).

## 2026-12-10 — 0.188.0

- Shipped #914 heading fold chevron keeps line height (Mac + iPhone).

## 2026-12-10 — 0.187.0

- Shipped #911 agent `why` + Why button, remote-agent attribution, iPhone drop block on a day (#913 keeps it in sight). Kore Cloud Worker 0.8.3 (nullable notes.why).

## 2026-12-10 — 0.186.0

- Shipped #909 Mac interactions (force click link, swipe back trail, link peek, pinch to month, agent ink).

## 2026-12-10 — 0.185.0

- Shipped #906 drag a block onto a day to move it (Mac).

## 2026-12-10 — 0.184.0

- Shipped #904 link display modes (Mention/Card/Preview/Plain) and in-note YouTube with mini player + Save moment (Mac + iPhone). #887 note pickers with type/folder and link-on-selection.

## 2026-12-09 — 0.183.0

- Shipped #900 Kore Cloud Worker 0.8.2 (mass-deletion guard no longer full-counts the vault; stays under D1 free reads).

## 2026-12-09 — 0.182.0

- Shipped #896 Kore Cloud Worker 0.8.1 (D1 daily-read outage fix, readable errors, paged large notes).

## 2026-12-09 — 0.181.0

- Shipped #891 sidebar section search (Folders, Types, Tags).

## 2026-12-08 — 0.180.0

- Shipped #888 one Show pill on Notes. Notes for #881 flat types/table search/folder children and #882 agent rename (code shipped in 0.179.0; 0.178.0 Mac DMG never got a runner, so #883 first ships to Mac in 0.179.0).

## 2026-12-09 — Kore Native 0.2.5 (branch claude/project-thread-8mb9ds, not master)

- Tauri iPhone dev app and Native compared side by side on one simulator and one synthetic vault; findings and pairs in `apps/ios-native/bench/visual-parity.md` (section 0.2.5) and `bench/parity-v31/`.
- Native editor now follows Tauri: filled ticked box with no strike, tag pills, neutral absolute date chips (`EEE, MMM d`), callout hues with a left bar, `[[#Heading]]` keeps `#`, tables as a bordered full-width grid, lazy continuation lines inside their list item, fold chevrons only on the caret's or a folded heading. Daily month title truly centred; Sync page intro.
- Discovery: the KoreWidgets simulator crash is WidgetKit failing to build any control intent (even `OpenURLIntent`) when the sim's Siri intents XPC is down. Controls are now compiled out of simulator builds only.
- Verified: KoreNativeUnit 145 tests green (new `ParityTests` for date labels and lazy continuation); editor UI tests run serially (EditorParityTests, NotePageTests, WritingTests, BlockTests).
- Kept as deliberate differences: pinned notes on Notes home, Notes/Folders/Types tree, task metadata chips.

## 2026-12-08 — 0.179.0

- Shipped #879 iPhone Sync row shows Kore Cloud. #880 Mac keychain prompt fix (asks once per saved key, then never). #884 palette test race fix (tests only).

## 2026-12-08 — 0.178.0

- Shipped #883 Mac traffic lights on the sidebar search row, New chat in the tab + menu.

## 2026-12-08 — 0.177.0

- Shipped #868 attachments through Kore Cloud (R2, Worker 0.8.0) + space meter split and plan cap (folded #867).

## 2026-12-08 — 0.176.0

- Shipped #874 Mac sidebar redesign (search on top, icon row, Types/Tags shelves, folder filter, type/view wording). #870 heavy-job guard (dev tooling only).

## 2026-12-07 — 0.175.0

- Shipped #783 GitHub connect for anyone (Kore Sync app public, token fallback; old app slug gone, so earlier builds can't grant access); #869 Claude connector prefilled as Kore (Worker 0.6.2); #866 lag over 100 ms logged locally. First release built signed + notarized from the start (#871 Developer ID identity only).

## 2026-12-07 — 0.174.0

- Shipped #855 iPhone chat alive (live thinking, 17pt, edge-to-edge sheet, focus on notes); #863 quiet one-line location in every bar; #854 Last opened sort + one shape per view; #862 AI in Kore / Other AIs settings, Approve memory writes removed.

## 2026-12-06 — 0.173.0

- Shipped the Mac lag fixes #861 (embedding no longer floods memory, yields to typing/scrolling) and #856 (short day no longer scrolls); #860 chat edits land with Undo; #858 searchable folder tree for type folder and Move to; #824 Mac fast launch skips the loading mark.

## 2026-12-06 — 0.172.0

- Shipped #857 chat can always edit notes (iPhone was read-only; mode picker removed); #853 Granola sync survives a failing meeting and shows errors; #848 HTML card live previews capped (iPhone reload); #851 cyber-brain 0.6; #849 + #852 CLI/MCP fresh search, read_notes, token budgets, eval gate.

## 2026-12-06 — 0.171.0

- Shipped #842 sync clears stale git locks (iPhone Sync now button); #843 iPhone folder pages list every note and swipe back; #808 Kore Cloud memory run record per agent write (Worker 0.6.0); #818 title-less notes show their name as title; #826 Mac background updates; #845 one Agents list (Worker 0.6.1); #827 caret restored on Back; #829 heading fold; #828 On this day; #830 focus mode; #839 daily setup in Settings; #846 kore grep by folder + batched MCP commits. The Mac app also links compiler-rt for ggml's @available checks. Mac DMG needed minimumSystemVersion 11.0 (llama.cpp needs macOS 10.15+). First Mac DMG since 0.169.0 (0.169.1 and 0.170.0 Mac builds blocked by the Developer ID .p12); Release DMG gains an `unsigned` dispatch switch for that case.

## 2026-12-05 — 0.170.0

- Shipped #840 daily notes one day per page on Mac (continuous stream in Settings); #800 PDFs and HTML pages open as pages and list on the Notes page; #835 multilingual semantic search (new on-device model); #836 semantic search on iPhone; #838 nested/named daily formats and Periodic Notes; #825 save retried once. Also first Mac build with #832 (0.169.1 never got a Mac DMG). CI: #831 Windows installer, #823 certificate preflight.

## 2026-12-04 — 0.169.1

- Shipped #832: the Details Outline follows the note on screen, not a hidden tab.

## 2026-12-03 — 0.169.0

- Shipped #809: incoming backlinks ••• menu (expand/collapse all, sort by title, date or mentions; N mentions count), Mac and iPhone. #817: daily stream keeps only the focused day as a live editor while scrolling; arrow-key day moves no longer jump.

## 2026-12-03 — 0.168.0

- Shipped #812: iPhone chat opens as a sheet growing from the Chat button; one conversation menu (recent, rename, copy, save as note, delete) on Mac and iPhone; replies stop listing unrelated search hits as notes used.

## 2026-12-03 — 0.167.1

- Shipped #814: overlay occlusion re-checks on transitionend/animationend, so a menu moved by top/left under reduced motion (0.01ms transitions) hides the browser page; overlay tests drive frames by hand (fixes the recurring WebKit failure). #813: vendored tao 0.35.3 keeps the iOS scene configuration alive under the iOS 27 SDK.

## 2026-12-02 — 0.167.0

- Shipped #801: Memory lists implicit sessions from run records (cyber-brain 0.5 SPEC 4.6.1) next to written episodes, Mac and iPhone. #804: one-tap Update memory on the Mac to the bundled kit 0.5. #799: iPhone icons drawn with one 1.5pt stroke at every size. #805: iPhone Memory gets the Overview (shared components with the Mac). #810: Memory drops the duplicated Next list from episode summaries; agent presence clock idles while agents only await Undo.

## 2026-12-02 — 0.166.2

- Shipped #798: iPhone Memory says when the vault kit is too old for episodes; Mac and iPhone share one empty state, kit version check moved to core.

## 2026-12-02 — 0.166.1

- Shipped #782: long notes scroll smoothly (react-dom selection walk patched, outline rail binary search, markdown marks fade by colour not opacity); perf gate gains the noteScrollFrame scenario.

## 2026-12-01 — 0.166.0

- Shipped #787: Settings → Agents as one card per agent (Claude, ChatGPT, Grok, Mac apps) with one Connect through Kore Cloud; details under Advanced; Worker 0.4.2 recognises agents by sign-in site. #686: sign in with ChatGPT (Plus/Pro) on iPhone and Mac; iPhone API keys stay on device, never sent over plain http off the local network. #794: a paired iPhone stays on Kore Cloud after an app update (iOS moves the app folder on update). #793 (landed in the same build): Kore Cloud agent brief, facts and log_episode tools so work continues across agents; Worker 0.5.0.

## 2026-12-01 — 0.165.2

- Shipped #786: a newly paired iPhone appears in Settings → Sync → Devices on its own; Add iPhone says connected as soon as it joins.

## 2026-11-30 — 0.165.1

- Shipped #781: File type filter composes with Inbox, type chips, sort and list view, remembered, Mac and iPhone.

## 2026-11-30 — 0.165.0

- Shipped #777: Kore Cloud's Worker updates itself after one last Cloudflare token paste (Settings shows Update Kore Cloud), bringing iPhone pairing to older Kore Clouds.

## 2026-11-30 — 0.164.1

- Shipped #775 (Worker 0.4.1): dropped live sockets close cleanly; an already-paired iPhone says so on a new pairing link.

## 2026-11-30 — 0.164.0

- Shipped #757: agents visible live in the vault (avatar + capsule on the note being read or written) and the `open_note` tool in `kore mcp` that opens a note and highlights passages (supersedes #711). #769: Kore Dev builds keep their own settings, vault list and keychain entries.

## 2026-11-30 — 0.163.0

- Shipped #770: plain-words error when Kore Cloud can't be reached during iPhone pairing, round Connect button, local Worker in dev. #768: heavier icons (2px stroke, 16px navigation) and centred collapsed rail icons, Mac and iPhone.

## 2026-11-30 — 0.162.0

- Shipped #763: saving a note no longer freezes Kore, even with long notes open in other tabs. #764: Kore Cloud space meter (500 MB), nearly-full warning, daily limit explained. #765: edits from two devices merge line by line; same-line conflicts keep saving and offer Keep both.

## 2026-11-29 — 0.161.0

- Shipped #759: visual Settings → Sync page (status, sync method, devices, Kore Cloud space) and Add iPhone QR pairing on the Mac. #753: CI fails on off-palette colors and contrast below WCAG AA; fixed low-contrast accent button labels and Space theme inverse text. #755: CI performance gate blocks PRs that make Kore slower (budgets in apps/desktop/e2e/perf-budgets.json). #760: a GitHub pull that deletes files no longer fails with "unexpected response".

## 2026-11-29 — 0.160.0

- Shipped #754: Kore chat can use the user's Claude Code / Codex MCP servers and connectors, per vault, off by default (Settings → Chat tools). #750: Kore Cloud device pairing with a one-time code and storage per device (Worker 0.4.0). Internal groundwork: #748 sync overview contract, #751 iPhone pairing link (inert until the Mac Add iPhone button), #752 useSyncControls hook. #756: Settings is eight simple pages on Mac and iPhone, Kore Cloud under Sync.

## 2026-11-28 — 0.159.3

- Shipped #745: Granola meetings already in the vault under their document UUID are not written twice; the connect form explains the key needs the Personal notes scope.

## 2026-11-28 — 0.159.2

- Shipped #740: daily notes with X/YouTube posts or typed dates stay static while scrolling instead of mounting a full editor.

## 2026-11-28 — 0.159.1

- Shipped #735: less work per keystroke on long notes (no full re-read, callouts redraw only what changed; key-to-paint 45 to 28 ms on a 283k-character note).

## 2026-11-28 — 0.159.0

- Shipped #736: Kore Cloud version history, trash and a server-side mass-deletion guard (worker 0.3.0). #738: two-way live sync between the Mac and Kore Cloud, plus a `kore sync` mass-deletion guard.

## 2026-11-27 — 0.158.0

- Shipped #724: long notes no longer restyle the whole document on every keystroke. #727: tag tree and lists reload on save only when tags changed; properties panel measures at most once per frame. #730: editor sets up in one pass, long notes open faster. #722: folder files in a compact Files section above notes. #723: Hide in notes per property, saved in the vault. #731: sync pauses before a merge or push that would delete 100+ files or a quarter of the vault, with "Delete files anyway" in Settings. #732: saving notes with large tables no longer freezes the app. #721: folder page title as a one-line clickable breadcrumb. #728: attachments added after the vault opens resolve without a restart. #734: Memory opens on Episodes (one note per agent session, changed lines, Undo on Mac; iPhone in Settings → Memory), needs cyber-brain kit 0.3. #733: switching back to a recent tab is instant and saving no longer re-parses the whole note.

## 2026-11-27 — 0.157.0

- Shipped #704: Obsidian .base files as folder cards that open as databases with the type-page view bar on Mac and iPhone; view changes written back to the .base file. #713: icon and cover buttons at the end of the breadcrumb on Mac, icon and cover from the ⋯ menu on iPhone. #720: long text properties wrap and edit in place, empty fields fold behind "N empty", loose up: link hidden. #714: iPhone share sheet follows the monochrome design.

## 2026-11-27 — 0.156.4

- Shipped #715: line authors no longer stall the Mac on long notes (blame computed once, not the whole git history in parallel).

## 2026-11-26 — 0.156.3

- Shipped #708: Kore date grid on iPhone with 44pt days, round selection, stable height across months.

## 2026-11-26 — 0.156.2

- Shipped #705: date properties on iPhone open only Kore's calendar, no iOS date picker on top.

## 2026-11-26 — 0.156.1

- Shipped #701: iPhone selected blocks as one card each (tables too), swipe check that fills on select with firmer haptics, block swipe on the daily no longer turns the day. Haptics need a real iPhone check on TestFlight.

## 2026-11-25 — 0.156.0

- Shipped #696: pasted iframes become sandboxed cards that load on Show; link previews cached on device for a week.

## 2026-11-25 — 0.155.0

- Shipped #693: Play on link cards for playable links, inline vault video and audio (Range support in kore-asset, media-src in the CSP), one player at a time.

## 2026-11-25 — 0.154.0

- Shipped #692 (provider model lists refreshed live from each key's /models) and #689 (link preview cards for URLs alone in bullets in the static daily; failed fetches retried after 30 s).

## 2026-11-25 — 0.153.0

- Shipped #677: canvas editing and whiteboard tools on the Mac (move/resize on grid, edit, add, delete, undo, arrows, colours, Advanced Canvas shapes, no page header, smoother pan/zoom). iPhone canvases stay view-only.

## 2026-11-25 — 0.152.0

- Shipped #682 (subscription chat on Claude Code and Codex runs Kore tools: proposal cards, private-note protection, CLI model list), #673 (Craft-like block swipe and one-row action bar on iPhone), #684 (no large title on iPhone Notes and Tasks), #685 (filter Notes by file type on Mac and iPhone).

## 2026-11-25 — 0.151.0

- Shipped #675: sign in to Claude Code from Settings → AI (same sign-in for Codex), clearer CLI-missing and login-expired messages. Next: #682 (Claude Code and Codex chat on Kore tools).

## HTML files as sandboxed pages, 2026-11-25 (0.150.0)

- [x] HTML files as first-class pages: live-preview cards, a sandboxed page
  screen with Page/Code, Open in browser on Mac and Share on iPhone; PDF
  cards show their first page; folder pages use one grid for files and notes
  (#668).

## Agents draw canvas boards, 2026-11-25 (0.149.0)

- [x] `kore canvas <folder>` and MCP `draw_canvas` turn a folder into a JSON
  Canvas board (notes as cards, subfolders as groups, wiki links as arrows);
  new kore-canvas agent skill for mind maps and moodboards. CLI only (#672).
- [x] One haptic vocabulary on Mac and iPhone: block select, block add,
  picks, toggles, saves, deletes; no haptics on navigation; Mac trackpad
  feedback when dragging tabs, sidebar rows and blocks (#674).

## Edge-to-edge covers and tabs in the sidebar, 2026-11-24 (0.148.0)

- [x] Cover flush to the top of the page with the folder path in a frosted
  pill; optional Appearance setting "Tabs in sidebar" (off by default); rails
  fade in when opened or collapsed (#669).

## Manage folders from iPhone, 2026-11-24 (0.147.0)

- [x] iPhone folder page with folder rows (list) or cards (grid); Move to… for
  notes and folders with suggested destinations on Mac and iPhone; swipe a
  note to move it on iPhone (#665).

## Loose files as cards on folder pages, 2026-11-24 (0.146.0)

- [x] Folder pages list loose files (attachments no note references) as cards
  with a thumbnail or type sheet, name and size; opening shares the note file
  chip's dispatch; the viewer shows images whole. Mac (#658).
- [x] Sidebar: one left column, icon-to-chevron, 28px shelf rows and 30px
  nav, readable section titles, same selection in both themes, press
  feedback. Mac (#664).

## Resumable index refresh, 2026-11-24 (0.145.1)

- [x] A full reprojection checkpoints every 256 notes and resumes after the
  checkpoint on the next open (then reconciles), so iOS suspension no longer
  restarts it from note 1; the Preparing notes pill shows only when the index
  starts empty (#659).

## Subfolder cards on folder pages, 2026-11-24 (0.145.0)

- [x] Subfolders as cards that peek at their three newest notes with counts;
  denser Mac grid (4 columns at 1440), raised borderless cards like iPhone,
  photos at their real proportions, shorter text previews; notes reachable on
  folder pages and a visible card focus ring (#655).

## Note cards lead with their picture, 2026-11-24 (0.144.0)

- [x] Grid cards lead with the note's cover or first image, cached
  thumbnails, masonry grid on Mac like the iPhone. Projection 41, the index
  rebuilds once (#652).

## One page header and empty state across the app, 2026-11-23 (0.143.0)

- [x] Insights, Activity, Memory, Canvases and Bases share one page header and
  designed empty states; Tasks header with view pills; note types as colored
  chips in the Notes table and cards; Mermaid previews that can't render fall
  back to code. Mac (#644).
- [x] Search: excluded folders stay out of the semantic index and Similar
  notes (Settings > Search), keyword search still finds them; saved in the
  vault's `.kore.json`. Mac (#648).
- [x] Tag settings: Template, Folder and Views as explained rows; a view that
  is off offers one button to add the property it needs; "A folder for each
  note" removed from the settings. Mac and iPhone (#646).
- [x] Tasks: no divider lines between tasks, Mac and iPhone (#650).

## Suggest a tag's properties with AI, 2026-11-23 (0.142.0)

- [x] A tag with no properties offers Suggest with AI in its settings; it
  opens the chat asking to propose properties from the notes that use the tag.
  Mac and iPhone (#637).

## Folder pages include subfolders, 2026-11-23 (0.141.0)

- [x] Folder pages include subfolders by default, with the option in a new
  Folder settings gear; the filter is a search pill. Graph, Tasks and the
  iPhone tag and cell sheets share the same search and switch controls (#634).
- [x] iPhone note cards show the note as it is (tables, tag chips, task
  checkboxes), sized to the note, no grid shift while previews load, never an
  empty card. Projection 40, previews rebuild once (#629).

## Tag settings: delete and merge options, 2026-11-23 (0.140.2)

- [x] Every select/status option has a delete button; deleting an option in
  use removes the value or moves the notes to another option, with Undo;
  deleting a property is undoable; unsaved edits ask before discarding. Mac
  and iPhone (#635).

## Index stays usable during a rebuild, 2026-11-23 (0.140.1)

- [x] An update that re-derives the index keeps the old rows in use until the
  new ones are ready, so lists, search and backlinks keep working; indexing
  yields on long notes instead of blocking the interface (#633).

## X post card byline and drag polish, 2026-11-22 (0.140.0)

- [x] Shared X post cards show the author's picture (saved in the vault),
  name, handle and date; a selected card is clearly highlighted (#622).
- [x] The iOS text magnifier no longer appears while dragging a block (#630).

## Drag blocks on iPhone, 2026-11-22 (0.139.0)

- [x] Hold a block and drag it to another place in the note; neighbours part
  to make room (no drop line); multi-block and nested lists; Move up / Move
  down work for every block; holding a photo selects its block (#623).
- [x] Web links on iPhone open in Safari instead of a blank in-app screen
  (#626).

## Clean note previews, 2026-11-22 (0.138.1)

- [x] Note cards, list rows and search snippets show only prose, never raw
  Markdown (rules, table pipes, headings, property lines); PROJECTION_VERSION
  39 rebuilds the index once (#619).

## Tagged inbox notes file themselves, 2026-11-22 (0.138.0)

- [x] A titled note directly in the new-note (inbox) folder moves into a tag's
  default `folder:` when tagged, carrying the open session and rewriting
  inbound path links; filed notes, daily notes and untitled placeholders are
  never moved (#615).

## Weekday date chips, 2026-11-22 (0.137.0)

- [x] Dates in notes (plain 2026-11-16 or linked [[2026-11-16]]) render as
  weekday chips following the date format setting; Markdown on disk is
  unchanged and the caret reveals the source text (#600).
- [x] iOS 27 SDK builds adopt the scene lifecycle so the simulator app
  launches; TestFlight builds on the 26.5 SDK are unchanged (#616).

## Notion-style properties and collections, 2026-11-22 (0.136.0)

- [x] Note properties redesigned with rich typed values and animated mobile
  sheets (#609).
- [x] Collection tables: per-collection frozen columns, none by default, on
  desktop and iPhone (#604).
- [x] iPhone Kanban board scrolls horizontally with snap across lanes (#607).
- [x] iPhone collection Views sheet redesigned; empty Timeline layout fixed
  (#608).
- [x] Shared X post photos are kept in the vault; X card spacing and pill
  fixed; PDFs on iPhone open in the system preview (#612).

## Share photos and PDFs from iPhone, 2026-11-22 (0.135.0)

- [x] The iPhone share sheet accepts photos and PDFs (up to 10 files), saved as
  attachments and embedded in today's daily or the chosen note; HEIC becomes
  JPEG. A shared X post is saved under Links as a readable card that links the
  "X posts" note (#598).

## Folder path above the title, 2026-11-22 (0.134.0)

- [x] The label above a note title shows the note's folder path and opens that
  folder on tap; the up: parent label and the Child notes section are removed
  (#603, supersedes the #599 glyph).

## Parent-note breadcrumb, 2026-11-22 (0.133.0)

- [x] The breadcrumb above a note title carries the note glyph, so it reads as
  the parent note rather than a folder (#599).
- [x] Dependencies: zip 9.8, rusqlite 0.41 (#597).

## Folders menu, collapsed icon rails, and daily scroll perf, 2026-11-20 (0.129.0)

- [x] Folders sidebar context menu with real disk operations (New note, New subfolder, Rename, Move, Reveal in Finder, Copy path, Move to Trash), empty-folder visibility, session/shadow/link consistency, and bulk-move path-link rewriting (#581).
- [x] Collapsed left and right sidebars keep slim 44px icon rails with top-aligned toggles; right rail shows only currently opened tabs plus `+` (#580).
- [x] Daily Notes & SQLite performance: cap live editors on scroll rest, drop redundant daily queries, 120ms dwell gate, round-trip LRU, bounded link-preview concurrency, and a 4-connection WAL read pool in Rust (#582).
- [x] Opaque sticky table headers (`bg-surface`), sidebar footer update download icon next to Settings, and per-vault bounded inline note history (#579).

## Rename follows links, 2026-11-18 (0.128.2)

- [x] Retitling a note rewrites every link to it; in an Obsidian vault the
  file is renamed too, and heading and block links follow (#576).

## iPhone fixes, 2026-11-18 (0.128.1)

- [x] New notes from + with text always land; a new note's card opens it;
  notes created during indexing appear in the Notes list (#573).
- [x] Block swipe flipped: right to left selects, left to right completes a
  task or indents the block (#570).
- [x] Pulled notes keep their real edit time; the iPhone Notes grid reads row
  by row (#572).

## Sync conflict policy, 2026-11-18

- [x] When the same lines of a note changed on two devices, the merge keeps both
  versions inline (this device first) and never shows "Needs review"; a
  frontmatter property set two ways takes the newer commit's value, and the
  older value stays in history (#568).
- [x] Rename or merge a tag across the vault from its settings, Mac and iPhone,
  with preview and Undo (#565).

## Foreground sync, 2026-11-18

- [x] Sync: foreground pull every 2 min while visible and online; triggers
  extracted to lib/sync-triggers.ts (#564).
- [x] WebKit command-palette test runs its typing on a fake clock (#563).

## Note outline on iPhone, 2026-11-18

- [x] Notion-style outline on iPhone (lines on the right edge, tap for the
  section list); the Mac outline lists its note's sections again (#549).
- [x] iPhone: the Syncing text pill becomes a quiet icon; tap it for details in
  Settings (#548).
- [x] Sync: notes edited on two devices merge automatically when both edits can
  be kept; Needs review only for real conflicts (#561).
- [x] iPhone: pull down from the top of Daily, Tasks or a note to search all
  notes (#552).
- [x] Kore Cloud (Plan 34) slices 1, 2 and 4: Worker, `kore cloud setup`,
  Settings button (#364).
- [x] Weekly notes: Week pages (weekly/YYYY-Www.md) from Details, calendar week
  numbers, the Monday header and the W pill on iPhone (#562).
- [ ] Kore Cloud: first real Cloudflare run and slice 3 (app sync).

## iPhone note cards, 2026-11-18

- [x] Note cards: link-titles by name, wrapped long titles, no raw link paths
  in previews, no gap above the title, parent shown as a path, nested tags
  colored in full (#553, projection 38).

## Smooth launch, 2026-11-18

- [x] One continuous splash from the launch screen to the daily note: no white
  frame, no font swap, no late pieces; native launch cover on iPhone (#555).
- [x] Obsidian vaults: wiki links resolve by filename first, so a heading with
  the same name no longer steals the link or its backlinks (#554, projection 37).
- [x] TestFlight no longer fails when altool crashes after the upload (#550).

## Timeline view for types, 2026-11-17

- [x] Collections get a Timeline view: notes are bars from start to end date,
  zoom by week, month or quarter; drag a bar on Mac to move its dates, tap on
  iPhone opens the note (#546).

## Integration settings shared through the vault, 2026-11-17

- [x] Integration settings (folder, file name, tags, content, frequency, daily
  link) now live in the vault's `.kore.json`, so Mac and iPhone share them.
  Whether a device syncs, and its credentials, stay on the device (#545).
- [x] `kore sources` (CLI and always-on host) reads the same settings from
  `.kore.json`; the per-source `KORE_` variables still override, and tokens
  stay in the environment (#547).

## AI chat redesign, 2026-11-17

- [x] The chat's context collapses to an "N notes" pill with mini page
  previews; recall skips greetings and duplicate copies from the archive; the
  right rail is available on every route (Details shows the chat's notes on
  the chat route); text fields have no focus border (#544).

## Faster typing in long notes, 2026-11-17

- [x] Typing in long notes is faster: the editor no longer re-renders the
  table handle and selection menu on every key, and the block-id, sub-page and
  link-card plugins recompute only the blocks you touch. Last PR of the Mac
  typing-lag work (#527, #530, #532, #537).

## Settings as a modal on Mac, 2026-11-17

- [x] Settings on Mac opens as a large centered modal over the blurred
  workspace; the note underneath stays in place, and Escape, a click outside
  or Close return to it. Cmd+, and deep links work as before; iPhone is
  unchanged. Look approved by Mario (#541).

## No Due today card on the iPhone daily, 2026-11-17

- [x] Fix (iPhone): the "Due today" card above today's daily is removed, so
  other notes' tasks are no longer injected there (#540).

## Integrations page in Settings, 2026-11-17

- [x] Settings gets an Integrations page: a tile overview with the real Granola
  and Readwise icons; per connection a sync frequency (5/15/30/60 min, on
  launch, manual), folder and file name with a live preview, tags, content
  switches, and a link in the daily note under a chosen heading. Granola notes
  get richer frontmatter with optional My notes and Transcript; unaliased path
  wikilinks show the note name. Mac and iPhone; look approved by Mario (#528).

## Folder tree not refetched on save, 2026-11-17

- [x] Fix: saving a note no longer refetches the whole vault's folder tree; the
  tree refreshes only when a note is added, removed or retitled. Part of the
  Mac typing-lag work after #527 and #530 (#532).

## Sub pages from the daily on iPhone, 2026-11-17

- [x] Fix: on iPhone, tapping a sub page on the daily opens it full screen and
  one Back returns to the day. Turn into Text inside an open page no longer
  freezes the app (the unwrap loop spun forever against the zoom). A day
  re-registering no longer takes over the note screen's editor handle (#534).
- Not verified on a real iPhone yet.

## Embedding stays in the background on Mac, 2026-11-17

- [x] Fix: semantic search no longer takes over the Mac; embedding runs on at
  most 4 low-priority threads (the bound was never applied before), and live
  updates wait for a 5-second pause in typing instead of firing after every
  autosave. Second half of the Mac typing-lag fix after #527 (#530).

## Embeddings kept across a full rebuild, 2026-11-17

- [x] Fix (shipped inside 0.123.2, with #524): updating Kore no longer re-runs
  semantic search over the whole vault; a full index rebuild keeps embeddings
  and re-embeds only notes that changed. Fixes heavy CPU and typing lag on Mac
  after 0.123.x, seen by Mario on 2026-11-17 (#527).

## Task due dates only at the item's edges, 2026-11-17

- [x] Fix: a task's due date is only a [[YYYY-MM-DD]] link that ends the item
  (optionally followed by @HH:MM, @repeat, #tags, [[links]], ^id), opens it,
  or carries @HH:MM; a date cited mid-sentence (e.g. "Fonte: [[2026-09-13]].")
  stays a plain link. PROJECTION_VERSION 36 forces a one-time reindex. Fixes
  fake overdue tasks from vault agents citing dailies; rule chosen by Mario
  (#524).

## iPhone Syncing fix, 2026-11-17

- [x] Fix: on iPhone, Syncing no longer sticks on "Saving your changes"; the
  commit refreshes libgit2's stale file stats instead of re-hashing the whole
  vault every cycle (#521).
- Not verified on a real iPhone yet.

## iPhone Notes sorting, 2026-11-17

- [x] The iPhone Notes tab gets a sort button: a sheet picks Last updated or
  Title and the direction, sharing the Mac's allNotesSort setting; pinned
  notes stay on top and typed search keeps relevance order. Sorting runs in
  memory with a shared Intl.Collator, which also speeds the Mac list's title
  sort (#515).

## Launch crash fix and Syncing watchdog, 2026-11-17

- [x] Fix (shipped inside 0.122.0): the iPhone TestFlight build no longer
  crashes on launch; the UIScene manifest added in 0.120 (#503) is removed,
  since CI builds with the iOS 26.5 SDK, which does not require it (#514).
- [x] Fix: a stuck local step no longer holds Syncing on forever (5-minute
  watchdog, never overlapping the stalled command), and the Sync footer on
  iPhone shows the current step (#516).
- Not verified on a real iPhone; Mario still saw Syncing stuck before #516.

## Light clone on iPhone, 2026-11-16

- [x] Opening a vault from GitHub on the iPhone downloads only the last 50
  commits, not the full history; the Mac keeps full clones (#509).
- Not verified on a real iPhone.

## Type home folder, Syncing pill, GitHub sign-in, 2026-11-16

- [x] Type home folder: a type's settings gain a Folder field (Mac + iPhone);
  new notes of the type are born there from every surface
  (table/board/calendar, relations, `kore new --tag`, MCP create_note),
  optionally one folder per note via `folder: <path>/{title}`; existing notes
  never move. PROJECTION_VERSION 35: one reindex on upgrade (#508).
- [x] Fix: the Syncing pill no longer waits for pulled notes to reindex on
  iPhone (#505).
- [x] Sign in to GitHub with one click: Kore's GitHub App is registered
  (Contents read/write + Metadata read only, device flow, refreshing tokens);
  the Connect GitHub wizard now starts from Sign in with GitHub plus a code,
  the personal token stays as the alternative, and 'Use a different token'
  goes straight to token entry (#500).
- Not verified on a real Mac or iPhone.

## iPhone share sheet, type dialog, UIScene, layout out of settings, 2026-11-16

- [x] iPhone share sheet: when you share a link or an X post, you pick where
  it goes (today's note under Links, an existing note found by search, or a
  new note in a folder) and how it's drawn (Link, Compact, Card, Large, Text
  quote, or the post/video player); you can add a thought, the sheet remembers
  your last choices, and saving is instant and offline, with the app writing
  the link the next time it opens (#498).
- [x] Redesigned type configuration dialog, with value colors and ordering
  (#501).
- [x] Open tabs and panel layout move out of the settings file, so navigating
  no longer rewrites settings; open tabs reset once after updating (#502).
- [x] The iPhone app adopts the UIScene lifecycle, so builds made with Xcode
  27 launch; the Record audio quick action keeps working while the app is open
  (#503).
- [x] iPhone: long wiki links now wrap instead of staying on one line, so
  notes no longer scroll sideways (#506).
- Not verified on a real iPhone; #503 needs a TestFlight check on iOS 26
  hardware.

## Graph lint, link and sync fixes, iPhone icon, 2026-11-16

- [x] Agents: `kore lint [--check broken,orphans,unlinked,relations] [--limit
  N] [--json]` / MCP graph_lint report graph health: broken wiki links grouped
  by target, orphan notes (dailies and tag pages skipped), unlinked mentions
  of a note's title, and relation problems (missing inverse such as supersedes
  without superseded_by, wrong target type). Report only, never edits; private
  notes excluded (#495).
- [x] Fix: tapping an aliased path link such as `[[Folder/Note|Label]]` opens
  the real note instead of creating an empty one (Mac and iPhone, hover
  preview too); sync gets network timeouts (30 s connect, 120 s silence) so a
  fetch that dies mid-way no longer leaves "Syncing" stuck (#496).
- [x] iPhone: full-bleed app icon, and the Kore mark pulses on the launch
  screen (#490).
- [x] Editor, Mac and iPhone: date links read as compact dates
  (`[[2026-11-20]]` shows `Nov 20`, Markdown unchanged, a `|label` wins); ⌥⌘P
  and a / Page command turn the caret's block into a page; the page card
  thumbnail sits on the bullet column (#488).
- Not verified on a real iPhone.

## Link styles, app logos, graph relations and agent tools, 2026-11-16

- [x] Links: choose how each link looks (inline link, compact, card or large)
  from the button on the card; the choice is saved in the Markdown (#487).
- [x] Settings → Agents → Connect an app: every row shows the app's logo
  (Claude, ChatGPT, Cursor), with the same tiles as AI providers (#483).
- [x] Knowledge graph: links remember their relation (frontmatter field name,
  e.g. company); CLI/MCP links, backlinks and explain_note show relations and
  up to 3 context sentences per backlink, with a --relation filter. Migration
  0028 + projection 34: one index rebuild on first launch (#491).
- [x] Agents: `kore neighborhood` / MCP note_neighborhood returns a note's
  surroundings up to 2 hops (named relations first, dailies and index notes
  not expanded); `kore coverage` / MCP check_coverage tells an agent whether
  the vault covers a question (found/missing terms, named notes, best notes,
  verdict) (#493).
- Not verified on a real Mac or iPhone.

## Rich link cards, 2026-11-16

- [x] Link cards are now rich Craft-style cards (image, title, description,
  favicon, site and an Open button) drawn where the link sits in the note, on
  Mac and iPhone; embed blocks no longer show raw URL text with a detached
  card at the bottom (#471).
- Not verified on a real Mac or iPhone.

## Block selection and sub pages on iPhone, 2026-11-16

- [x] iPhone: swipe right on a block selects it and dragging adds more, with a
  Kore action bar at the bottom; a Craft-style Turn into sheet; sub pages show
  as cards with a preview on iPhone and Mac (tap zooms in); round task boxes;
  the keyboard toolbar is back to its single row (#460).
- Not verified on a real iPhone.

## Collections inside a note on iPhone, 2026-11-16

- [x] iPhone: a collection inside a note becomes a Craft-style card with its
  name and count (a tap opens the type page), the Table/Board/Calendar/Grid
  switch and an 8-row preview with Show all; the View menu edits filter, sort,
  group and hidden fields (hide: lines) right in the note, so the Mac shows
  the same view; the Mac gets a new Columns menu for collections in notes
  (#480).
- Not verified on a real iPhone.

## View options and calendar on iPhone type pages, 2026-11-16

- [x] iPhone: on a type page the View options menu filters (values in the
  option colors, before/after, more/less and contains conditions), sorts,
  groups and picks the fields; filter, sort and group stay in the saved view
  shared with the Mac; a grouped table has a header for each group (#475).
- [x] iPhone: a type page with a date field gets a Calendar (month with dots,
  the day's notes below, New already dated, the same date field as the Mac);
  the Grid becomes a moodboard with the note's first image as its cover
  (#477).
- Not verified on a real iPhone.

## Type pages on iPhone, one-click app connections, 2026-11-16

- [x] iPhone: every type has its own page with a Craft-style Table (# and
  Title pinned), Kanban, Grid and the saved views shared with the Mac; Types
  opens the type page; new Table and Kanban icons on the Mac too (#469).
- [x] Settings → Agents → 'Connect an app': Claude Desktop, Claude Code and
  Cursor connect in one click, with Kore writing the `kore mcp` entry into
  their config after backing it up to `<file>.kore-backup` (mode 0600); for
  Claude web/iPhone and ChatGPT it turns on Remote access with a dedicated key
  and shows the steps (#468).
- Not verified on a real Mac or iPhone.

## Open a vault from GitHub, 2026-11-16

- [x] Open a vault from GitHub: a GitHub card on the Mac start screen and
  'Open a vault from GitHub' in the iPhone onboarding check the token and the
  repo, warn when the repo is public, then clone and open it; a cloned vault
  gets no sample notes (#464).
- [x] iPhone: the caret in quick capture (+) and the other sheets with a text
  field sits on the text line instead of floating above it (#470).
- Not verified on a real Mac or iPhone.

## Agent access settings, agents follow the vault, 2026-11-15

- [x] Settings → Agents becomes Agent access, with agents grouped by where
  they run; AI → MCP servers becomes Chat tools; the GitHub token step has
  three steps with a prefilled link (1-year expiry) and 'Use a different
  token'; a vault already linked to a repo shows 'Resume sync…' (#465).
- [x] Agents stay connected when the vault moves: `kore mcp` without `--graph`
  serves the vault Kore opened last; Settings → Agents copies a path-free
  config and flags older pinned ones; moving a vault into iCloud warns about
  agents still tied to the old folder (#463).
- Not verified on a real Mac.

## Craft-style Chat on iPhone, 2026-11-15

- [x] iPhone Chat tab redesigned: floating pill header, plain Suggestions and
  Your prompts lists, and a composer card with an All notes context chip
  (#459).
- Not verified on a real iPhone.

## iPhone design pass and wikilink aliases, 2026-11-15

- [x] iPhone design pass: the note page is 17pt with folded properties, the
  title moves into the bar and the tab bar hides on scroll; the keyboard
  toolbar has block pills, dictation and undo; the daily reads as Today (one-
  line date and a due-today card); quick capture from the +; Dataview blocks
  show as a chip. No performance regression at 4x CPU (#451).
- [x] Wikilinks written as `[[Folder/Note|Name]]` show Name, as in Obsidian
  (#457).
- Not verified on a real iPhone.

## Obsidian conversion keeps Git history, Mermaid with Pele, 2026-11-15

- [x] Converting an Obsidian vault can continue its Git history: the copy
  keeps the repository and the conversion lands as one commit, so backup goes
  on in the same GitHub repo. It also fixes the conversion failing with
  Permission denied on read-only files, a 0.107.0 regression (#453).
- [x] The Obsidian conversion keeps each file's modification date, repoints
  `.base` views that filter on the moved daily, attachment and template
  folders, and keeps notes Obsidian excluded from the attachment folder hidden
  (#449, shipped in 0.107.0).
- [x] Mermaid fences render with Pele (MIT, from Obsidian) through a Kore
  `renderCodeBlock` plugin: every Mermaid 12 diagram type including charts
  (pie, xychart, gantt, sankey), lazy-loaded per type only when a diagram
  nears the viewport, themed with Kore tokens; vault-compat now flags only
  ZenUML and plugins (#450).
- [x] A text selection highlights only the text, with no full-width slabs or
  filled checkbox column on Mac and iPhone: a Kore plugin marks selected
  textblocks so WebKit skips its selection-gap fill, and the tint is the
  accent at 26% (#452).
- Not verified on a real Mac or iPhone.

## Block zoom on iPhone, 2026-11-15

- [x] iPhone: tap a bullet to zoom into that block; the header back arrow or
  breadcrumb steps out, the edge back-swipe is off while zoomed, and task
  checkboxes still toggle (#446).
- Not verified on a real iPhone.

## On-device memo transcription, type board and daily widget on iPhone, 2026-11-15

- [x] iPhone: audio memos transcribe with Apple's on-device speech recognizer
  when no OpenAI or Gemini key is set, so the audio never leaves the phone; a
  configured cloud key still wins (#440). The spoken language is chosen in
  Settings > Audio memos (#443).
- [x] iPhone: a typed tag's page offers a board next to the list and cards
  views when the type has a property to group by, one lane at a time; cards
  show the type's fields (#444).
- [x] iPhone: a daily note widget for the home screen (small, medium, large)
  shows today's preview and open tasks; a tap opens the daily and the mic
  button starts a voice memo (#441).
- [x] Mobile polish: compact note rows without a preview, Templater template
  folders hidden from lists, empty states and an iPhone welcome note; the
  vault reindexes once (#438).
- Not verified on a real iPhone or Mac.

## Tagged checkboxes are rows, collections filter by this note, 2026-11-13

- [x] Organization point 4: a checkbox line carrying a `#tag` is an object of
  that tag. `- [ ] Send the deck #task` in a project note shows on the `#task`
  page as an open task linked to its note, toggles in place and shows its due
  date; done tasks sit behind a toggle. Plain bullets stay text, Markdown on
  disk is unchanged, and the vault reindexes once (#423).
- [x] Organization point 5: a collection fence can point at the note it sits
  in (`filter: project = this`), so a type's template gives every note its own
  table of the rows that link to it; new rows from that table carry the link
  (#439).
- [x] Kore no longer saves over a note another device changed in the meantime:
  the change becomes a conflict to resolve (Keep mine / Load theirs) (#437).
- [x] Mobile: the [[ and slash menus close when the keyboard closes (#434).
  Task checkboxes sit centered on their label text (#432).
- [x] Local iOS simulator builds work again on Xcode 27 (`pnpm
  tauri:ios:dev:sim`) (#435).
- Not verified on a real Mac.

## Embeds play in the note, type views in the type file, 2026-11-13

- [x] Rows created from a collection view (table + New, board lane, calendar
  day), CSV import and bulk Add type write the type to the frontmatter Type
  field (`tags:`) through the new core `addFrontmatterTag`, never a hidden
  #tag line in the body. + New is one atomic create with type and starting
  values; a note that only mentions the tag in prose now gets typed too.
  Existing notes are untouched (#419).
- [x] Organization point 3: a type keeps its saved database views in its own
  file (`tags/<type>.md`, `views:`), so they follow the vault to every device
  and to agents; views saved locally move there on first open. 'Convert to
  type views' turns single-tag `.base` files into tabs and fields of that
  type; formulas and folder-scoped bases are reported and left as bases, and
  `.base` files are never changed (#415).
- [x] Embed cards play Spotify, Apple Music, Apple Podcasts, Figma, Loom and
  CodePen inline behind a click; the Vimeo player is fixed (#430).
- [x] Daily notes: touching the empty bullet of a future day no longer creates
  an empty or nested-bullet file, and an image pasted on the same line as text
  renders below it (#429).
- [x] Mobile: note grid cards show the note's first photo (#425), and a note
  can remove a collection inserted into it (#427).
- [x] iOS: the share extension and widget carry the app's version, so App
  Store Connect stops warning about the mismatch (#428).
- [x] iPhone: types open in a native sheet (add and reorder fields, presets
  for empty types) from the type chip, the Types gear or the tag list gear;
  fields are no longer hidden when a note has a blank line before the title,
  on the Mac too (#431).
- [x] 0.103.1 confirmed the #417 size drop: DMG 45.6 MB to 32.8 MB, updater
  archive 46.3 MB to 33.6 MB.
- Not verified on a real Mac.

## Relation-created notes keep their type, smaller app, launch timings, 2026-11-12

- [x] A note created from a relation field's Create entry (Person > Company >
  Create DeepAgent) gets its type in the frontmatter Type field (`tags:`) plus
  its starting values in one atomic create, instead of a hidden #tag line in
  the body that could be deleted unseen (#416).
- [x] Release builds ship without source maps and with stripped Rust symbols
  (frontend 52.6 MB → 11 MB, DMG est. 45.6 MB → ~30 MB); Defuddle loads on the
  first pasted-link fetch instead of at launch (entry JS 1,869 → 1,573 KB)
  (#417). DMG size to confirm on the first release after it.
- [x] The main window logs `launch:` timings to the local log (process start
  to window loaded, app script, vault ready, first note editor) so launch
  speed can be measured on a real Mac (#418).
- Not verified on a real Mac.

## Closing a pane frees its space, Library hidden by default, 2026-11-12

- [x] Dragging a pane divider pinned the left/upper pane to a pixel size, so
  closing the other pane left the remaining one narrow with an empty hole. The
  divider now clears its size on unmount (columns and rows); two regression
  tests in `workspace-pane.test.tsx` (#412).
- [x] The sidebar Library shelf (coding-agent home folders such as
  `~/.claude`, `~/.codex`) starts hidden once per settings document
  (`libraryShelfDefaulted` marker); it can be shown again from the hidden-
  items menu, which offers it only where agent folders exist (#411).
- Not verified on a real Mac.

## Open-note perf, Types shelf, signing pipeline and iOS icons, 2026-11-12

- [x] Opening a note or the daily no longer rescans the whole vault Git
  history for History: 3 to 28 times less CPU per open on a 2,000-commit
  vault; the macOS Liquid Glass setup no longer re-runs on every navigation
  (#404).
- [x] The Details local graph lays out off-screen and paints once instead of
  animating, about 30-40% less main-thread work per open; the sync-conflict
  notice reuses the note row query (#407).
- [x] Note organization step 2 (#405): sidebar Types shelf (tags with a
  definition, each opens its database) above Tags (topics only), folders
  below; the type picker splits Types and Tags; the large seed is typed
  through frontmatter `tags:`.
- [x] Release DMG signs and notarizes with Kore's Developer ID when
  `APPLE_CERTIFICATE` is set, else builds ad-hoc as before (#402). 0.102.0
  still built ad-hoc: the secret is not set.
- [x] iOS app icons are opaque, and `release:ios` checks them (#408). First
  TestFlight build uploaded (run 43128582607).
- Not verified on a real Mac.

## Cover position, daily pictures and tag mentions, 2026-11-11

Ask: Mario, Lotion phase 1 step 3, the daily scroll follow-up and note
organization step 1.

- [x] Reposition a note's cover by dragging it (#398): Reposition shows only
  when the image is cropped; drag or arrow keys, Enter saves, Escape cancels.
  Writes `cover_y:` (0 top to 100 bottom, default 50), a reserved key in core
  and the CLI; a new or removed cover clears it.
- [x] Daily days with pictures (markdown images and `[[photo.png]]`) render
  static while scrolling (#400); `editorImageSize` mirrors Meowdown's box so
  the row keeps its height at handover. 4x CPU: fps 42-45 → 45-53, frames over
  100 ms 32-41 → 6-31. Embeds, posts and sized pictures stay editors.
- [x] Note organization step 1 (#401): one tag, two positions. Frontmatter
  `tags:` or a paragraph of only tags at the top or bottom makes a note a
  member of the collection; a #tag inside a sentence is a mention ("Mentioned
  in" on the tag page). The relation picker lists only members of the type
  (nested + extends), alphabetically. TDR 0005 Amendment E, migration 0026
  (full reindex on first launch).
- Not verified on a real Mac.

## Apple identity becomes Kore, 2026-11-09

Ask (Mario, 2026-11-08, "Vedi cosa rimane ancora di reflect, ora deve essere
tutto Kore", then "ok" on the three-PR plan). This is PR 2 of 3: the Apple
identity and the app's own folders. PR 1 (visible leftovers, `.reflect/` in
the vault) and PR 3 (internal `@reflect/*` / `reflect-*` rename) run in their
own threads.

- [x] Bundle ids `app.lore.*` → `app.kore.*` (desktop flavors, iOS app, share
  extension, widgets), `group.app.kore`, `iCloud.app.kore`, the recording
  notification names and the home-screen shortcut type.
- [x] `apps/desktop/src-tauri/src/app_dir.rs` (added by #354 for the config
  dir) also moves `<data dir>/app.lore.<flavor>` into `app.kore.<flavor>` at
  launch, before any plugin reads it, without overwriting. The CLI's model
  lookup falls back to the old dirs until then.
- [x] Keychain service `"kore"`; reads fall back to `"lore"` and
  `"reflect-open"` and copy forward, keeping the old entry for one release
  so a rollback still finds the keys (review I8).
- [x] CLAUDE.md / AGENTS.md naming rule rewritten: Kore everywhere, old names
  only as migration fallbacks.
- [x] `DEVELOPMENT_TEAM` is Mario's `ZQG9377GFQ` (was upstream's
  `789ULN5MZB`); he registered `app.kore.ios` on 2026-11-11. WebKit
  localStorage under the old bundle id (collapsed sections, theme cache) is
  not moved; it rebuilds itself. The bundled `Reflect*.provisionprofile`
  files are upstream's and unused by the unsigned DMG.
- Known cost: a new bundle id resets macOS permissions (notifications, so
  task reminders stay silent until re-allowed; calendar, contacts) and WebKit
  storage (UI conveniences only). Dry run on Kore Dev before the bump.
- Verified: CLI embed tests, the touched Vitest suites (node + Chromium).
  The desktop crate can't compile in the container (onnxruntime download
  blocked), so `app_dir.rs` and `secrets.rs` tests are left to CI. Mac
  upgrade not tried live.

## Note icon, cover, relation picker and type dialog polish, 2026-11-11

Ask: Mario, Lotion ideas phase 1 and the note properties follow-ups.

- [x] Note icon from the note header (#380): hover shows "Add icon"; the icon
  sits inline at the start of the title line (`title-icon-plugin.ts`); the
  picker reopens on click and offers Remove. Picker body shared with tag icons
  (`IconPickerPanel`); patch field `tagIcon` renamed `icon`.
- [x] Note cover from the note header (#396): upload, https link or dropped
  image; uploads reuse `saveFile` and write `cover: assets/…`; Change and
  Remove on hover. `FrontmatterPatch` gains `cover`.
- [x] The relation picker lists every row of the target type (up to 50,
  scrolling) instead of stopping at 6 (#395).
- [x] Select menus and the Configure type dialog aligned (#394): icons centred
  on labels, menus open below their trigger, one label column so every control
  starts at the same x.
- Not done: cover vertical position (`cover_y`, Lotion step 3).
- Not verified on a real Mac.

## Daily stream: static days while scrolling, 2026-11-10

- [x] Every day entering view mounted a full editor; DailyDay now renders
  markdown as static text (MarkdownView with editor classes) until scroll
  rests 150 ms. Only days the static view draws identically (staticDayBody);
  cover/icon, images, embeds, fences, math, tables, callouts, HTML,
  attachments and conflicts stay editors. Editor swap is a hidden takeover
  until heights match. 4x CPU: fps 39 → 45, frames >100 ms 67 → 32-35, script
  10.4 s → 7.6 s. Open step: static images (392/910 of Mario's dailies). Not
  verified on WebKit/Mac. (#381)

## cyber-brain Memory view and API-chat memory tools (Plan 35, step 5), 2026-11-10

Ask: Mario, "vai e non fermarti" on Plan 35 after step 4.

- [x] `cyber-brain/memory-view.ts`: `loadMemoryOverview` reads NOW, loops,
  decisions (private ones skipped) and the last two run files (50 runs);
  `checkMemoryHealth` runs the kit's `check`. Parsers mirror the kit's.
- [x] `memory` route and surface (tab, deep link, command `nav.memory`,
  sidebar row shown only in a kit vault); `components/memory/memory-screen.tsx`
  with Now, Open loops, Decisions, Recent memory writes, Health.
- [x] `ai/chat/memory-tools.ts`: the five kit tools for the API-key chat,
  wired into `buildNoteTools`; `memoryWriteForChat` runs them through
  `kit_script_run` signed `Kore chat`; the engine lists them only in a kit
  vault (`activeTools`) and the prompt then tells the model to use them.
  Chip, stored transcript schema and tests updated.
- Not done: undo of a run (needs a kit command), slice 4 routines.
- Not verified on a real Mac.

## Tasks like Todoist, slice 3: real projects, 2026-11-10

- [x] Tasks slice 3 shipped (#365). Migration 0024_task_section; registers the
  missing 0023_fts_rowid in Rust; LATEST_SCHEMA_VERSION 24, PROJECTION_VERSION
  29, first launch rebuilds the index. Mobile doesn't render sections yet.

## Pasted links & files settings, 2026-11-10

Ask: Mario, "se incolliamo un link, questo va in una collection. Facciamole
impostare da qualche parte, magari non tutti la vorrebbero". Default chosen on
his decision card: everything off. (#376)

- [x] Settings → Notes → Pasted links & files: one switch each for links,
  images, PDFs and other files (`pasteCollect*`, off by default), plus "Keep
  the page text" under links (`pasteSaveLinkText`, on). Off means the paste
  lands in the note with no `notes/resource-….md` card.
- [x] Gate lives in `useResourceCollection`; deliberate captures (share sheet,
  extension, `kore capture`) still save; existing cards untouched.

## Holistic analysis: Stop reaches a CLI run that is still starting, 2026-11-10

Ask: Mario, "find any state machines, any bugs, and any things that could be
optimized"; critical fixes that need no product decision may ship without
asking, one PR per fix. The full report is
`/mnt/project-files/analisi/analisi-olistica-2026-11-10.md`. (#370)

- [x] `packages/core/src/ai/agent-cli.ts`: a Stop (or New chat, or a routine's
  Stop) pressed while the CLI turn was still registering its listener or
  spawning the child was lost, and the edit-capable run carried on headless.
  The turn now settles as aborted before spawning when the signal is already
  aborted, and holds the native stop until `agent_cli_run` has returned (one
  stop, sent when the child exists). Same in `runAgentCliCommand` (the login
  flow).

## Daily stream scroll: link cards no longer fade on hover, 2026-11-10

Ask: Mario feels lag scrolling the daily notes and asked whether recent
releases made them heavier.

- Measured (headless Chromium, production build, `?seed=obsidian` with
  dailies shaped like his: bare X links, wiki links, agent log bullets;
  60,000 px of wheel scroll): v0.85.0, v0.90.0, v0.93.0, v0.95.0 and master
  spend the same main-thread time per mounted day (about 45 ms of script).
  Nothing shipped in 0.93 to 0.95 touches the stream.
- One regression, since link preview cards (v0.86.0): frames over 33 ms went
  from 6-15 to 30-40 per run. Cause: `.kore-link-card` had a 120 ms
  `background-color` transition, and scrolling moves cards under the resting
  pointer, so each one repaints for the length of the fade twice.
- [x] `styles/link-cards.css`: transition removed, the hover lift stays.
  After: 5 frames over 33 ms, 60.4 fps (was 31 and 56.1).
- Caveat: the container renders in software, so the Mac's GPU likely pays
  less for the same repaint. Not verified on WebKit.
- Not done, needs Mario's call: mounting a day costs a whole Meowdown editor
  (about 105 chrome nodes, 28 state reconfigurations); at 4x CPU slowdown the
  stream runs at 40 fps on every version. Saves do not run while scrolling,
  so the index-query invalidation is not part of this.

## Plan 33 group C: outliner gestures without changing the format, 2026-11-08

Ask (Mario, 2026-11-08, "fai tutti sti passi dai", then "ok vai" after the
product walkthrough; plan in `docs/plans/33-trust-and-structure.md`, order
C1, C3, C2; one step = one commit, Mario's ok before each next feature).

- [x] C1 zoom into a block (`apps/desktop/src/editor/block-zoom-plugin.ts`,
  mounted by `block-zoom.tsx` in the note pane). ⌘⇧. zooms the block at the
  caret: a list item with its children, a heading with its section (to the
  next heading at its level or above), any other top-level block alone;
  ⌘-click on a bullet zooms it too (a plain click still folds). ⌘⇧, or the
  breadcrumb (note, enclosing headings, enclosing items) steps out one level.
  Decorations and selection clamping only, so the Markdown never changes.
  Mario asked on 2026-11-08 for "ogni blocco" after the list-only first
  commit. Review fixes (2026-11-09, from the quality review of the open PRs,
  Mario's "ok"): one `filterTransaction` rule refuses any step that would
  move, join or insert content outside the zoom (replacing per-key guards;
  whole-document replaces pass, so a reload ends the zoom); Enter on the
  zoomed item's line opens a first child carrying the text after the caret;
  ⌘A selects the zoomed text only and deleting a fully selected branch
  empties its item; decorations live in plugin state and map through edits;
  the pure model is split into `block-zoom-target.ts`. Mario asked for a
  "super fluido" switch (2026-11-09): zooming in and out is a 180 ms View
  Transition (the shared block slides, the page crossfades), names applied
  through decorations because ProseMirror redraws a block whose DOM is
  touched from outside; instant under reduced motion. Video:
  `/mnt/project-files/video/zoom-fluido.mp4`. Verified: `block-zoom.test.tsx`
  (11, chromium: tags in the branch still open, the file is byte-identical,
  outdent/Enter-on-empty/⌘A-delete stay inside, Meowdown DOM guard),
  `block-zoom-target.test.ts` (7, incl. the schema guard), all 27 editor
  browser files, keymap test, `pnpm typecheck`, eslint/oxfmt.
  UX pass (2026-11-09, Mario asked for an expert UX/UI review, then "fai
  tutte le migliorie proposte"): the properties slot hides while zoomed (it
  left an orphan divider), one `kore-zoom-title` style for a list item's line
  and a section's heading (bullet and number dropped, task checkbox kept and
  centred), crumbs show words only (`crumbText`: no tags or Markdown, wiki
  links by label) and a tag stays body-sized in the title, Escape steps out
  (after Meowdown's selection collapse) and Back does too (router store
  `setViewBack`: a view in the current entry takes Back first, `canBack`
  stays true), no block handle on the zoomed item's own line, "Zoom in" in
  the block menu and "Zoom into/out of block" in the palette (last focused
  editor), crumbs in the secondary colour folding their middle into "…" when
  they don't fit, a hint under a zoomed leaf, the sliding block no longer
  doubled, and a range selected outside the zoom (a Find match) widens it
  until it shows (Find read 0/1 before). Video:
  `/mnt/project-files/video/zoom-rifinito.mp4`. Verified: `block-zoom.test.tsx`
  15, `block-zoom-target.test.ts` 8, router-store test, 31 browser files
  (editor, routing, palette), palette and Back checked in the dev app.
- [x] C3 `^id` line references: resolve, open at the line, transclude,
  "copy link to line". Markers are hidden in the editor and previews (only
  ids of four or more characters, Mario 2026-11-10) and links read the note
  name. See the Session log entries of 2026-11-09 and 2026-11-10.
- [x] C2 move a branch to another note (`⌘⇧M`, the block menu's "Move to
  note…", ⌘K "Move block to note…"), Mario's "procedi" 2026-11-10. The block
  zoom would show at the caret leaves the note in one undoable step and is
  appended to the picked note (`apps/desktop/src/editor/move-branch.ts`,
  picker in `move-branch-picker.tsx`); text policy in
  `packages/core/src/markdown/move-branch.ts`: `[[Note#^id]]` links to a
  moved line follow it in the two notes and in every note the index lists as
  linking to it, a same-note link inside the branch to a line left behind
  names the source. A failed write to the other note puts the branch back.
  Nothing is left behind (the plan's rule); no cross-note undo yet.

## Edits under a conflict banner survive closing the note, 2026-11-10

Ask: Mario picked "conflict copy" for D2 of the holistic analysis
(`/mnt/project-files/analisi/analisi-olistica-2026-11-10.md`).

- [x] `note-session-state.ts`: new `flushOnClose()` (tab close, note switch,
  quit via `flushOpenDocuments`, and `dispose`). Under a parked conflict,
  where saves stay paused, the buffer goes to a new file beside the note and
  the note keeps the version on disk. Skipped when the buffer equals theirs
  or was already copied. Blur and other flushes are unchanged.
- [x] `packages/core/src/graph/conflict-copy.ts`: `Name (conflict).md`, then
  `(conflict 2)`, ..., through the no-clobber `note_create`, the same names as
  `conflict_copy_path` in `git/merge.rs` (TS mirror, no new Rust command).
- [x] Toast "Saved your edits as a copy" naming both notes.
- [x] Tests: session (copy once, nothing when equal to theirs), the hook
  (unmount under conflict creates `notes/a (conflict).md`, no write), core
  naming and collision.
- Not verified on a real Mac.

## Editor no longer reverts to an older external version, 2026-11-10

Ask: Mario authorized fixing the critical data-loss bugs from the holistic
analysis (`/mnt/project-files/analisi/analisi-olistica-2026-11-10.md`, D3).

- [x] `note-session-state.ts`: disk reads in `reconcileFromDisk` are numbered;
  a read that settles after a newer one started is dropped, and `load()`
  supersedes any reconcile still reading. Two close external changes (v2, v3)
  can no longer leave v2 in the editor and write it back over v3.
- [x] Three tests in `note-session.test.ts` (clean adopt, parked conflict,
  load restart), red without the fix.
- Not done: two overlapping `load()` calls are still unordered (no caller
  does that today). D1, D2 and D4 are other threads.

## Tag definitions marked kore: tag, 2026-11-10

Ask: Mario's "ok" to the follow-up of #354 (the last visible Lore name). Tag
definitions are now marked `kore: tag`; core still reads `lore: tag`
(`hasTagTypeMarker`, `tags/tag-type.ts`) and every schema save writes `kore`
and drops `lore`. Default objects, resource collections and the dev seed write
the new key; the CLI reserves `kore`/`koreCollection` like core does.

## Project cleanup pass, 2026-11-09

Ask: Mario, "find everything that's broken, inconsistent, inefficient, or no
longer needed. Fix what you're sure about and list the rest". One commit per
fix. The full list, ranked, with what is left for him to decide, is
`/mnt/project-files/analisi/pulizia-progetto-2026-11-09.md`. Files owned by
the open PRs (#345 to #365) were listed, not touched.

- [x] `apps/desktop/e2e/run-e2e.mjs` passes again (15/15). It is not in CI,
  which is how it rotted: the sidebar's Open section is gone and Settings now
  covers the sidebar.
- [x] Settings → Agents: the Automations description keeps its width when
  both template buttons show.
- [x] Dead code: `useVisibleSettingsSections`, `settingsGroupTitle`; the
  deprecated Kysely `orderBy([...])` in `graph-map.ts`.
- [x] Docs: Kore naming in CONTRIBUTING.md, the icon flavor table and crate
  descriptions; CONTRIBUTING's release rules (one config, changelog covers
  the repo minus `exclude-paths`); links to `crates/index-store` and
  `crates/index-schema/migrations`; the `kore-markdown` skill names `.kore`.
- [x] `vite.config.ts` imports `package.json` with the JSON attribute.
- Not done, waiting on Mario (see the file): dependency advisories (zod,
  undici, xmldom; Renovate is not installed), upstream's provisioning profile
  embedded in the DMG (`tauri.macos.conf.json`, belongs to #363), the e2e
  smoke in CI, macOS runner queueing, archiving this file, ~108 dead remote
  branches, AGENTS.md contradictions, the stale roadmap.

## Rename visible Reflect leftovers to Kore, 2026-11-09

Ask: Mario, "ora deve essere tutto Kore" / "ci deve essere solo Kore". PR #354,
one commit per step. Apple identity (`app.lore.*`, keychain `lore`) is another
thread; the mechanical internal rename (`@kore/*`, crates, CSS) is draft #355.

- [x] Vault runtime dir `.reflect/` → `.kore/` (`crates/index-schema/src/runtime_dir.rs`),
  migrated by app and CLI on open, merging without overwrite; git ignores
  `/.kore/*` except `proposals/`.
- [x] Deep links: only `kore://` is registered and parsed (desktop, iOS, widget).
- [x] Visible labels, reflog message and the old `.gitignore` group.
- [x] Reflect V1 zip import removed (Rust commands, core bindings, settings section).
- [x] Asset descriptions `*.reflect.md` → `*.kore.md` (`fs/legacy_descriptions.rs`);
  core still reads `reflectAsset: true` for evicted iCloud files.
- [x] localStorage `reflect.*` → `kore.*` (copied once in `public/theme-init.js`),
  `kore-asset://`, `kore-preview=raster`, `kore:capture-page-text`.
- [x] Config dir `reflect-open/` → `kore/` (`app_dir.rs`, once per launch),
  native host `app.kore.capture` (old manifest removed on register).
- [x] Default backup repo `kore-backup`; AGENTS.md / CLAUDE.md naming rules.
- Not verified on a real Mac: the migrations run in tests only. An extension
  built before this PR calls the old host name until it is rebuilt.

## Quick Add review fixes, 2026-11-09

Ask: Mario OK'd the strict review of #346
(`/mnt/project-files/analisi/review-qualita-pr-aperte-2026-11-08.md`, section
"#346"). One commit per step.

- [x] Core grammar: `QuickAdd.repeat` is a `TaskRepeat`; content is built with
  `withTaskContentPriority`, `formatTaskDue` (task-due.ts) and
  `formatTaskRepeat` (task-repeat.ts). "ogni 0 giorni" and `@repeat(foo)` stay
  text; a second `[[date]]` stays plain text. Round-trip test re-reads content
  with core's parsers.
- [x] Look-alikes stay text: set/ago/mar/mag/gen/may need a preposition or a
  year ("3 gen" alone no longer counts; "il 3 gen", "3 gennaio" do), "at 2"
  needs minutes or am/pm, "1/2" needs a preposition or a year.
- [x] Minor: projects load with the Tasks view, `Q` dropped (Shift never
  reached it), ⌘T input capped at `TEXT_CAPTURE_MAX_LENGTH - QUICK_ADD_MAX_ADDED`,
  ⌘T window documented as daily-only (no project list).
- Left as is: `addTask`'s session path vs disk path mirrors the recurring-task
  append; a missing daily note starts without its template, same as
  `insertTask` (pre-existing, worth one fix for both). Quick Add stays in
  `core/indexing` next to task-repeat/task-priority/task-views.

## Tasks: a way to the task's note, 2026-11-09

Ask (Mario, 2026-11-09 08:33, with a screenshot of the Inbox: "devo avere il
modo di andare sulla nota del task se c'è"). The source date on the right
already opened the note, but read as a due date and was disabled on the row
being edited, which is the row you just clicked.

- [x] `components/tasks/task-source-link.tsx`, shared by list rows and board
  cards: note glyph + daily date or note title, `aria-label` "Open note: …",
  ⌘-click opens in a split. Stays enabled while the row is in edit (the
  editor's unmount flush keeps the draft). Rows under a note header get the
  glyph alone, on hover.
- [x] Tests in `tasks-screen.test.tsx` (edit-row case, glyph-only case); the
  inherited "without an arrow" assertion is inverted on purpose.
- No keyboard shortcut: a plain key would type into the focused inline editor.

## Tasks like Todoist, slice 2: Quick Add, 2026-11-08

Ask (Mario, 2026-11-08 21:58, "procedi" after v0.92.0 shipped slice 1; plan
in `/mnt/project-files/analisi/task-come-todoist.md`).

- [x] Core parser (`packages/core/src/indexing/quick-add.ts`):
  `parseQuickAdd(input, today, projects)` reads dates (oggi/today,
  domani/tomorrow, dopodomani, weekdays, "prossima settimana"/"next week",
  "tra 3 giorni"/"in 2 weeks", "15 nov", "nov 15", "15/11", ISO), times
  ("alle 15", "at 3pm", "15:30"), priority (`p1`/`p2`/`p3`, `!`/`!!`),
  repeats ("ogni lunedì", "every 2 weeks", daily/weekly…) and `#Project`
  (only a known folder-note project; other tags stay text). Returns the
  canonical content (`!! call Anna [[2026-11-09]] @15:00 @repeat(weekly)`)
  plus tokens for chips. Fixed rules: a weekday is never today, numeric
  dates are day/month, a passed date without year is next year, 24h times.
  Deterministic and offline, so it does not overlap the AI-chat rule.
- [x] Desktop Tasks: `q` or "Add task" opens Quick Add; chips show what was
  understood and the footer shows exactly what gets written and where
  (the project note, else today's daily). `addTask` appends through the
  open note's session when the note is open instead of refusing.
- [x] Global Quick Entry: ⌘T or the "Task" button switches to task mode,
  spooling a `task` capture with the canonical content (no project routing
  there: the window has no graph index).

**Validation:** core `quick-add.test.ts` (28), desktop `note-task.test.ts`,
Chromium `tasks-screen.test.tsx` (two Quick Add cases) and
`quick-capture-root.test.tsx`, `pnpm typecheck`. Rendered check in the dev
build: typed "chiamare Luca domani alle 15 p1 ogni lunedì", the task landed
in Upcoming on the right day. WebKit not run here (CI is the first pass).
Not yet tried on Mario's vault. Mobile has no Quick Add yet.

## Vault activity log with per-agent undo (Plan 33, A1), 2026-11-08

Ask (Mario, 2026-11-08, after studying Fennick): every change an agent makes
should be visible and reversible, the way Fennick's Op Log is. Plan:
`docs/plans/33-trust-and-structure.md`; analysis in Italian at
`/mnt/project-files/analisi/fennick.md`. Mario's rule for this work: one
step = one commit, pushed, so a bad step is reverted alone.

- [x] Step 1, the always-on host signs per agent: `Runner::run_as` carries
  the MCP caller's name; `VaultSync` commits a named caller's write as
  `<Name> <slug@agents.kore>` with a `Kore-Agent: <Name>` trailer (the
  journal keeps it, so a replay signs the same way). The owner's own edits
  stay `Kore host`.
- [x] Step 2, local agents are journaled: `ProcessRunner` passes
  `KORE_AGENT`/`KORE_AGENT_GRAPH` to the child, and every `atomic_write`/
  `atomic_create` appends `{at, agent, email, path}` to
  `.reflect/agent-writes.jsonl`. The app's backup cycle first commits each
  agent's journaled notes under its name (`git_commit_paths`), then
  everything else as before. Name, address and trailer are decided once,
  in `apps/cli/src/agent_identity.rs`; a caller without its own key is the
  `MCP` agent on both paths, never the owner. Known limit: an owner edit to the same note
  before the backup lands in the agent's commit (file-level, not line-level).
- [x] Step 3, `git_activity`: paged first-parent log with author, time,
  trailers and changed files.
- [x] Step 4, core `sync/activity.ts`: commits grouped into sittings (same
  author, gaps under 30 minutes); authors named agent / host / owner.
- [x] Step 5, the Activity screen (`components/activity/`): command palette
  ("Activity") and the graph menu; sittings by day, author filter, a note
  row opens the note's history at that change; empty state points at
  backup settings.
- [x] Step 6, undo a sitting: `git_undo_preview` reverse-merges the
  sitting's commits into what is on disk, per file, and writes nothing;
  core `undoSitting` snapshots, refuses the whole undo on any conflict
  (naming the notes), writes back through `writeNote`/delete, and commits
  once as the owner. Created daily notes are emptied, not deleted.
- [x] Step 7, docs: this entry, the delivery log, and the Meowdown wording
  in `CLAUDE.md`/`AGENTS.md` (third-party, plugins first).

**Validation:** core unit tests (`activity`, `agent-commits`, `undo`,
engine), Chromium tests for the Activity screen (list, filter, history,
undo, conflict, empty state), CLI tests for signing and the journal,
`pnpm typecheck`, eslint/oxlint/oxfmt, `cargo fmt`, clippy on
`reflect-open`. The desktop crate's Rust tests (`commit_paths`, activity,
undo preview) can't link in this container (ort download blocked) and run
in CI. **Not verified on the Mac** yet: a real agent write, then Activity,
then Undo.

## Tasks like Todoist, slice 1: views and board, 2026-11-08

Ask (Mario, 2026-11-08, "Miglioriamo la sezione task, deve riprendere come
funziona todoist", then "Voglio anche la vista Kanban"; plan in
`/mnt/project-files/analisi/task-come-todoist.md`, slice 1 approved on the
decision card: every checkbox stays a task, the views do the filtering).

- [x] Core views (`packages/core/src/indexing/task-views.ts`):
  `groupTasksForView` for Inbox (bare tasks left in past dailies), Today
  (overdue + due today + jotted in today's daily), Upcoming (seven day
  groups, empty ones included, then Later), Projects (non-daily notes,
  grouped under the nearest folder note `…/<Name>/<Name>.md`, else the note
  itself) and All (the original buckets). `countTasksByView`,
  `getProjectNotePaths`. No new store: a projection over the `tasks` table.
- [x] Settings `taskView` (default `today`) and `taskLayout` (`list`/`board`).
- [x] Desktop: view tabs with counts, `g` then `i`/`t`/`u`/`p`/`a` to
  switch, bucket filters only in All, "+ Add" on an Upcoming day writes to
  that day's daily. Board layout (`task-board.tsx`): the view's groups as
  columns; dragging a card onto an Upcoming day or Today writes the due
  date link, with an optimistic overlay until the reindex.
- [x] Mobile: view chips on the Tasks tab (list only).

**Validation:** core `task-views.test.ts`, existing `group-tasks` and
`lib/tasks` node tests, Chromium `tasks-screen.test.tsx` (69, two new view
cases) and mobile `tasks.test.tsx` (33), `pnpm check`. Rendered check in the
dev build (default seed). WebKit not run here (CI is the first pass). The
`?seed=obsidian` dev vault has no daily-notes config, so its DD-MM-YYYY
dailies read as regular notes there; Mario's vault declares
`Journal/Daily` + `DD-MM-YYYY` in `.obsidian/daily-notes.json`, so they
should count as dailies on the Mac. **Next:** try the views on the real vault;
then slice 2 (natural-language Quick Add) on Mario's go.

## Context capture, slice 3: pasted links keep their text, 2026-11-07

Ask (Mario, 2026-11-07, "Facciamo prima resto articoli. Lasciamo il web
clipper per ora", slice 3 of `/mnt/project-files/analisi/raccogliere-contesto.md`):
a pasted article link should save the article's words in its `#link` card,
and a YouTube link its transcript, so search and agents find them and they
survive the page going away. The web clipper (slice 2) stays parked.

- [x] One article extractor in core: `packages/core/src/actions/article-text.ts`
  (Defuddle + the GFM converter moved from `apps/extension/lib` to
  `packages/core/src/markdown/html-to-markdown*.ts`), exported as
  `@kore/core/article-text`. The Kore Capture extension now uses it too,
  so the future web clipper starts from the same code.
- [x] `saveLinkText` (`actions/link-text.ts`), called after a paste collects
  the card: fetches the page through `capture_meta_fetch`, keeps the text
  under `## Page Text` (the heading extension captures use), and swaps the
  host placeholder title for the page's own. Skips X (the embed snapshot
  keeps it), LinkedIn (sign-in wall), pages under 200 characters, cards
  edited meanwhile, and cards that already keep text; at most 200k
  characters. Tried once per card per session; a network failure retries
  on the next paste.
- [x] YouTube transcripts (`actions/youtube-transcript.ts`): the Android
  player API (the route `youtube-transcript-api` takes, Mario's vault script
  reference) gives caption tracks; a human track in the spoken language wins
  over auto-generated. Saved under `## Transcript`, one `[m:ss]` paragraph
  per minute. Transport is the new bounded Rust primitive
  `capture_data_fetch` (https, JSON/XML only, optional JSON POST body,
  4 MiB cap, no redirects).
- [x] Privacy: a card collected from a `private: true` note is never fetched
  (checked in the editor hook and again on the card's own frontmatter).

**Validation:** Chromium test `link-text.test.tsx` (article saved and
retitled, transcript saved, private card never fetched), moved
`html-to-markdown` tests, extension tests, `pnpm typecheck`, eslint/oxlint/
oxfmt, `cargo fmt`, clippy on `reflect-open`. **Not verified on live sites**:
neither this container nor the Mac shell reach the web, so the YouTube
player call in particular needs a first real paste on the Mac.

## Advanced chat, slice 2: real uploads in chat, 2026-11-07

Ask (Mario, 2026-11-07, "Vai" on slice 2 of
`/mnt/project-files/analisi/chat-avanzata.md`): images and files attached in
chat must actually reach the engine. Before this, the Claude Code and Codex
engines got "[1 attachment not shown]" and only images could be attached.

- [x] Attachable kinds are a closed set (`packages/core/src/ai/chat/attachment-types.ts`):
  images, PDF, and text files (`.md`, `.txt`, `.csv`, `.json`, 20 MB cap for
  binaries). Text files are decoded once in `userMessage` into an
  `<attached-file>` block, so every engine (BYOK, Claude Code, Codex,
  Cursor) reads them the same way; images and PDFs stay file parts (now
  with `filename`).
- [x] CLI engines get the bytes. `agentCliInput` (`packages/core/src/ai/agent-cli-input.ts`)
  flattens history into the prompt plus labeled attachments
  (`[Attachment N: name]`), newest first, at most 8 per run, so follow-ups
  about an earlier file still work in a stateless run. Claude Code receives
  them as `image` / `document` content blocks on `--input-format
  stream-json` (used whenever there are attachments, steering or not);
  Codex receives images as `image` input items with a data URL, PDFs are
  named as unreadable there; Cursor gets text only. Verified with a real
  `claude 2.1.319 -p --input-format stream-json` run: it read a PNG's color
  and a word inside a PDF.
- [x] Privacy unchanged: no new file permission. The bytes ride the input
  message, so `.reflect/` and private notes stay denied exactly as before.
- [x] Persistence: `.reflect/chat-attachments/` accepts pdf/txt/md/csv/json
  (`chat_attachments.rs`); the asset-protocol carve-out stays raster-only
  (`is_chat_attachment_image_rel`). Restored turns are hydrated for CLI
  engines too.
- [x] UI: "Upload files" in the + menu, paste and drop accept the new kinds,
  composer shows a file tile (kind + name) for non-images, the sent bubble
  shows a file chip; unsupported or oversized files raise a toast. Mobile
  picker accepts the same kinds.

**Validation:** core tests (`claude-cli`, `codex-cli`, `transcript`,
`attachment-types`), Chromium browser tests for chat and mobile, Rust
`chat_attachments` / `asset_protocol` tests, `pnpm typecheck`,
oxfmt/oxlint/eslint on touched files. WebKit runs in CI. Not yet tried in
the app on the Mac (attach a PDF and a CSV with Claude Code selected).

**Next:** slice 3, clickable questions (`::ask{}`), in a new thread.

## Readwise and Granola: your layout, with or without the app, 2026-11-07

Ask (Mario, 2026-11-07, decision card "Readwise e Granola"): make Kore the way
context gets collected for agents, starting with the two biggest streams.
Analysis: `/mnt/project-files/analisi/raccogliere-contesto.md`. His vault
gets highlights and meetings only through two Obsidian plugins, which stop
when Obsidian does; the #259 connectors had a fixed layout and ran only in
the app window. Follow-up the same evening (Mario: "I connettori devono
essere customizzabili. Lascia stare come facciamo ora in obsidian"): the
first cut copied the plugins' layout; it now leaves the layout to the user.

- [x] Per connector, the user sets the folder, a file name pattern
  (`connectors/pattern.ts`: `/` for subfolders, `{field}` for values;
  Readwise `{title}` `{category}` `{author}`, Granola `{title}` `{date}`
  `{month}` `{year}`; defaults `{title}` and `{date} {title}`) and the tags
  new notes carry (defaults `readwise`, `meeting`). Settings `pattern` and
  `tags` (null = default); desktop Settings → Connectors and the iPhone
  drawer share `ConnectorLayoutFields`. Unknown fields and patterns with no
  field are refused with a message.
- [x] No duplicates when another sync already wrote the item: a file without
  our id at the note's path is merged into when the connector recognizes it
  (`ConnectorNote.adopts`). Readwise adopts on the same `url` or a Readwise
  cover or link, and dedupes highlights by Readwise id, Reader id
  (`read.readwise.io/read/<id>`) or text; new ones go under
  `### New highlights added <date>`. Granola matches `granola_id` (the
  `granola-sync` plugin uses the same key and ids) wherever the note sits.
  Readwise's frontmatter key is now `url` (was `source_url`).
- [x] `kore sources` runs the same engine headless: the core indexer bundle
  with `--sources` indexes, asks the CLI for its configuration over the
  bridge (`sources_config`; tokens from `KORE_READWISE_TOKEN` /
  `KORE_GRANOLA_TOKEN`, layout from `KORE_<SOURCE>_FOLDER` / `_PATTERN` /
  `_TAGS`), syncs, reindexes and reports (`sources_report`). The CLI host
  serves `note_create` / `note_write` only in that session (atomic,
  no-clobber create, symlink-free note paths). Windows per source in
  `.reflect/sources.json`; the first run starts from now, `--since`
  backfills.
- [x] `kore sync --sources` runs it as a journaled write with an explicit
  `--since`, so a replay after a lost push fetches the same window again.
- Docs: `docs/cli.md`, `docs/always-on.md`.

**Validation:** core connector and pattern tests (17), the connectors
settings and mobile browser suites on Chromium (348; WebKit left to CI),
`cargo test -p kore-cli` (all suites), clippy `-D warnings`,
`pnpm check`. End to end in the container with Readwise and Granola stubbed
in Node: an existing article note was adopted (only the missing highlight
appended), a second run wrote nothing, `kore search` found the new
highlight, and `KORE_READWISE_PATTERN='{category}/{author} - {title}'` with
custom tags filed notes as `Fonti/Tweets/A new tweet.md` carrying those
tags; an unknown field was refused by name. Neither API has been called
live yet.

**Next:** Mario's first live run (Settings → Connectors on the Mac with the
folder and pattern he wants, or `kore sources --since <date>` with the two
tokens), with any other Readwise/Granola sync into the same folder turned
off. Then `kore sync --sources` every 15 minutes on the always-on host.
Remaining capture slices (web clipper, full text of pasted links) are in
the analysis.

## Advanced chat, slice 1: agent steps and subagents visible, 2026-11-07

Ask (Mario, 2026-11-07): turn the in-app chat into an advanced
knowledge-work chat (uploads, HTML in chat, interactive questions, visible
subagents), inspired by Claude Code and the best chat apps. Plan and ranked
slices: `/mnt/project-files/analisi/chat-avanzata.md` (project files). One PR
per slice.

- [x] The Claude Code engine no longer hides its work. The stream-json
  parser (`createClaudeCliLineParser` in `packages/core/src/ai/claude-cli.ts`)
  turns every `tool_use` into a step and every `tool_result` into its
  outcome; `parent_tool_use_id` nests a subagent's steps under its call.
- [x] Steps are content-free by design (`packages/core/src/ai/chat/agent-steps.ts`):
  tool, label, graph-relative path or pattern, and a summary built from
  counts (`3 lines`, `6 files`, `4 steps · 12s`), never the tool output. A
  sandbox denial reads "Blocked — private or protected file". New transcript
  part `kind: 'step'`, persisted with the turn (store schema), settled on
  stop/error/complete so nothing spins forever. Not part of the
  model-facing history.
- [x] Subagents enabled: `Task` joins the CLI tool list in both modes. The
  `--settings` deny rules bind subagents too: verified with claude 2.1.319,
  a subagent read an allowed note and was refused the denied one.
- [x] UI (`apps/desktop/src/components/chat/chat-agent-steps.tsx`): each
  run of consecutive steps is one block, open with "Working <current step>"
  while the turn streams, folded to "Worked · N steps" (and "· N failed")
  once done; subagents render as cards holding their own steps; Read/Edit
  paths open the note.
- Codex and Cursor still show text only (their parsers emit no steps).

**Validation:** `claude-cli.test.ts` (parser on real-shaped lines),
`transcript.test.ts`, `chat-agent-steps.test.tsx` (Chromium), the parser
replayed over three real `claude -p` stream-json captures, `pnpm typecheck`,
oxfmt/oxlint/eslint on touched files. WebKit runs in CI. Not yet tried in
the app on the Mac.

**Next:** slice 2, real uploads (images and files reaching the CLI), in a
new thread.

## X and YouTube embed cards fetch through Rust, 2026-11-07

Bug (Mario, 2026-11-07, screenshot): a pasted X link in a daily note showed
"X post / This post is unavailable / View on X".

- Cause: pasting an X (or YouTube) link makes Meowdown write an embed
  (`![](url)`) and draw its own post-embed card. Meowdown's default resolvers
  `fetch()` from the webview (X via `react-tweet.vercel.app`, YouTube via
  its oEmbed endpoint); the app CSP's `connect-src` allows neither, so every
  card fell back to unavailable. #326's card only covers a bare link line,
  which a paste never produces. Neither path had been tried on live X.
- [x] `packages/core/src/actions/post-embed.ts`: `resolveXPostEmbed`
  (syndication JSON through `capture_oembed_fetch`, mapped with
  `@post-embed/exporter`'s `fromSyndication`, the same mapper Meowdown
  uses) and `resolveYouTubeEmbed`. Per-URL cache; failures retried.
- [x] `NoteEditor` passes them as `resolveXPost` / `resolveYouTubeVideo`
  via `use-post-embed-resolvers.ts`, gated on the note's privacy
  (`embedsAllowed`, waits while unknown). Read-only `MarkdownView`s pass
  no-op resolvers (they can show private notes).
- Still unverified on live X from here (no network to x.com); Mario's Mac is
  the first real check.

**Validation:** `post-embed.test.ts` (4), editor/preview/note-pane browser
tests (53, Chromium), `pnpm check`. Dev build shows the X card filled
(`/mnt/project-files/screenshot/anteprima-link/embed-x-funzionante.png`).

Follow-up, same day (Mario: "La preview si deve vedere tutta e devo poter
anche cercare il contenuto del tweet"):

- [x] X posts are saved into the note. Meowdown already writes a YouTube
  answer into the image's trailing comment (`![](url)<!-- {"snapshot":…} -->`)
  but always re-fetched X; the core and react patches give X the same path
  (render from the saved snapshot when its id matches the link, persist the
  first answer otherwise). Cards render offline, and read-only previews
  (palette, hover) show the saved post without fetching. Upstream candidate.
- [x] Long posts: syndication cuts a "note" post at 280 characters with a
  "Show more" link; `resolveXPostEmbed` then reads the whole text from
  FxEmbed's `api.fxtwitter.com/status/<id>` (only the id leaves the app) and
  keeps the cut post if that fails.
- [x] `styles/post-embeds.css`: the X card takes the text column (up to
  40rem), media at 20rem instead of 7.5rem thumbnails, quoted posts unclamped.
- [x] Search: `markdown/embed-snapshot.ts` reads a saved snapshot comment as
  the post's author, handle and words (quote included; YouTube: title and
  channel) in the note's plain text, where the JSON used to sit. FTS and the
  AI's note text both see it. `PROJECTION_VERSION` 28 rebuilds the index once.
- Live X and FxEmbed still unverified from here. Screenshots:
  `x-card-completa.png`, `x-ricerca-tweet.png` in the same folder.

## Obsidian import, slice 2: conversion to a copy, 2026-11-06

Ask (Mario, 2026-11-06, "Fai tutto tu"): read his vault, choose the mapping,
and prepare the conversion on a COPY, never the original, without touching
its AGENTS.md. Plan 31 slice 2.

- [x] Settings → Convert to Kore layout gains *Convert to a copy…*: pick an
  empty folder, the open vault is read again (after open notes are saved),
  and a converted copy is written there. *Open the copy* opens it as a graph.
- [x] Core decides every byte (`packages/core/src/obsidian-import/convert.ts`):
  the planned moves, the rewritten links, canonical Markdown for
  `normalizing` notes (frontmatter kept byte for byte), lossy notes kept as
  written, and the copy's `.obsidian/*.json` repointed at `daily/`,
  `assets/` and `templates/` so the runtime profile and Obsidian agree with
  the new layout. `.git` and `.reflect` are never copied; excluded folders
  are left out.
- [x] Rust stays a primitive (`apps/desktop/src-tauri/src/fs/vault_copy.rs`):
  `vault_copy_tree` copies the graph pinned to a generation into an empty
  folder outside it, applying renames, skipping prefixes and symlinks, never
  overwriting; `vault_copy_write` overwrites only files the copy holds and
  refuses the open graph. Writes are bound to folders a copy went into
  during this run of the app. The source is only read.
- [x] The editor's canonicalizer (`canonicalizeImportBody` in
  `apps/desktop/src/editor/roundtrip.ts`) treats a rewrite that is not
  itself stable as lossy and keeps the note as written.
- Run against the GitHub mirror of Mario's vault (4,795 notes, in the
  container, nothing written to the vault): 2,408 files move, 3,297 files
  rewritten (3,267 canonical), 1 note kept as written, every canonical note
  stable on a second save. Agent files that hardcode `Journal/Daily` paths
  (`.claude/`, `_system/automations`, `_system/scripts`, Bases) are copied
  as written: a second pass before Mario switches. AGENTS.md is untouched.

**Validation:** `vault_copy` Rust tests (5), `convert.test.ts` (core),
`roundtrip.test.ts`, `obsidian-import-section.test.tsx` (Chromium), `pnpm
check`. WebKit runs in CI.

## Library of agent folders (`kore library`), 2026-11-05

Ask (Mario, 2026-11-05, "vai" on the card "Sì, solo locale"): copy Etch's
read-only libraries over agent folders (`/mnt/project-files/analisi/etch-sul-mac.md`),
offered to local agents only, never over the remote MCP.

- [x] `apps/cli/src/library.rs`: the list in `~/.config/kore/libraries.json`
  (`KORE_LIBRARIES_FILE`, XDG), `add` / `add --known` / `remove`, `files`,
  `grep`, `read`. Markdown only; hidden, cache and transcript folders,
  symlinks (any depth, `symlink_free_path`) and files over 512 KB are
  never listed or read; `read` refuses anything `files` would not list.
- [x] `kore library …` (no graph needed) and four MCP tools
  `library_sources|files|grep|read`, offered only after
  `Server::for_this_machine()`, which only the stdio branch calls.
  `mcp --http` neither lists nor runs them.
- [x] App surface: the Library shelf in the sidebar (#325, entry below),
  with its own fence in `apps/desktop/src-tauri/src/library.rs`. The two
  keep separate folder lists for now (the app adds `~/.kiro`).

**Validation:** `cargo test -p kore-cli` (library unit tests, MCP
gating test), clippy `-D warnings`, fmt, smoke run with a temporary HOME
(stdio `library_grep`, settings.json and projects/ refused).

## Rich link previews: X posts, LinkedIn, any page, 2026-11-05

Ask (Mario, 2026-11-05, screenshot): previews for links in notes, above all
X and LinkedIn, plus generic links, drawn like his dark reference cards.

- [x] Card rendering moved from attribute-stamped CSS on the anchor to a
  ProseMirror widget (`apps/desktop/src/editor/link-card-plugin.ts`,
  DOM in `link-card-dom.ts`, styles in `styles/link-cards.css`). The file
  still holds only the plain link; the paragraph hides while the caret is
  elsewhere. Plain click on a card puts the caret on the link (shown under
  the card, to edit or delete); mod-click opens it (Alt flips in-app/OS).
- [x] X posts: author, avatar, handle, date, text (media link dropped,
  t.co expanded), replies/reposts/likes. Read from X's own embed
  syndication endpoint (`cdn.syndication.twimg.com/tweet-result`) through
  the existing bounded `capture_oembed_fetch` primitive; no Rust change.
  Policy in `packages/core/src/actions/link-preview-providers.ts`.
- [x] LinkedIn: OpenGraph card with the LinkedIn mark, title chrome
  (`| … posted on the topic | LinkedIn`) stripped, `/feed/update/urn:li:…`
  links fetched at their public embed page instead of the sign-in wall.
- [x] Generic pages: title, description, image, and the favicon (declared
  `<link rel=icon>`, else `/favicon.ico`); images show only once loaded.
- Still gated by `private: true` (a private note fetches nothing).
- Not verified against live X/LinkedIn: neither the container nor the Mac
  shell reaches them. If X's answer omits `retweet_count`, the card shows
  replies and likes only. First live check belongs on Mario's Mac.

**Validation:** `link-card-plugin.test.tsx` (6, Chromium),
`link-preview.test.tsx` + `link-preview-providers.test.ts` (core), `pnpm
check`. Dev build screenshots in
`/mnt/project-files/screenshot/anteprima-link/`. WebKit runs in CI.

## Library: agent folders read-only in the sidebar, 2026-11-05

Ask (Mario, 2026-11-05, "vai", answering whether to build the Etch-style
Library left open below): show coding agents' home folders inside Kore,
read-only.

- [x] `apps/desktop/src-tauri/src/library.rs`: `library_roots`,
  `library_list` (one folder level), `library_read`. Fixed folders
  (`~/.claude`, `.codex`, `.agents`, `.gemini`, `.cursor`, `.copilot`,
  `.config/opencode`, `.kiro`), named by id. Markdown only. No hidden
  component below a folder, checked on the real path after symlinks, so
  skills `~/.claude/skills` links in from `~/.agents`/`~/.codex` show and a
  link to a dotfile or out of the folders does not. Reads capped at 2 MB by
  the read itself.
- [x] Sidebar shelf `library` (sortable and hideable like the others),
  folders load when expanded (`~/.claude` alone has ~10k markdown files).
  Hidden when no folder exists (mobile, plain-browser dev).
- [x] Tab kind `library` (`root`, `path`): read-only page with title,
  location, frontmatter shown verbatim, body via `MarkdownPreview`. Generic
  names (`SKILL.md`, `README.md`) take their folder's name. Refetches when the
  window regains focus, since no watcher covers these folders.
- Not served over `kore mcp` (same privacy call as `kore skills`).

**Validation:** `cargo test -p reflect-open` (441, incl. 6 library fence
tests: dotfiles, `..`, symlink out, symlink to a hidden file or non-markdown,
linked-in skill), `cargo clippy -p reflect-open --all-targets -D warnings`,
`cargo fmt --check`, `pnpm check`, sidebar + route browser tests on Chromium
and WebKit (62), core settings/library tests (50). Full Vitest: 5619 pass, 1
fail (`all-notes-grid` card clipping, fails on master too). Independent
review found the symlink-to-dotfile gap, fixed. Not yet seen in the running
app.

**Next:** open Kore on the Mac, check the Library shelf under Types, open a
skill from Claude Code and one from Codex.

## All notes type chips filter in place, 2026-11-04

Ask (Mario, 2026-11-04, screenshot): the `#link`, `#person` and Custom chips
at the top of All notes opened the type's own page. They should only narrow
the list to that type.

- [x] The chips route to `{ kind: 'all', tag }` (new optional `tag` on the
  `all` filter in `note-list-filter.ts`, so persisted tabs still parse). The
  screen lists that tag's notes under the same header and chips, with the
  chip lit; All clears it. Back/forward keeps the chip (route equality
  compares the tag).
- [x] `{ kind: 'tag' }` is still the type's page, reached from the sidebar's
  Types section, links and chat cards.
- The Inbox chip drops its count while a type is active, since the loaded
  list is that type only.

**Validation:** `all-notes-screen.test.tsx` (33 pass, Chromium), typecheck,
eslint, oxlint, oxfmt. WebKit runs in CI.

## Always-on host (`kore mcp --sync`), 2026-11-04

User ask (Mario, 2026-11-04 19:02Z and 19:48Z, Plan 32 slice 2): Kore must
be the shared, portable memory of all his agents, reachable when the Mac
sleeps, and it must work for someone who never opens the desktop or mobile
app. Builds on `kore index` (#315).

- [x] `apps/cli/src/vault_sync.rs`: `VaultSync`, a `Runner` in front of the
  MCP server. Reads run concurrently; every other subcommand is a write:
  pull first, run, commit (`Kore host`), journal the operation in
  `.git/kore-sync/journal.jsonl`, push, `kore index`. Integration is
  fast-forward, else rebase, else reset to the remote and replay the
  journal through the CLI (no text merge, no conflict markers on the
  host); a replay that fails is dropped and logged. Offline writes stay
  journaled across restarts. Refuses a dirty clone; keeps `.reflect/` in
  `.git/info/exclude`.
- [x] `kore mcp --sync [--sync-every SECS]` (background pull + reindex) and
  `kore sync [--json]` (one pass).
- [x] `deploy/always-on/`: Dockerfile (CLI + bundled indexer + Node 22 +
  git), entrypoint (clone on first run, token via credential helper, index,
  serve), systemd unit. Guide: `docs/always-on.md`.
- Not done: deploy on a real host (candidate `a3b09dc05af0`, which already
  has `/opt/data/vaults/marioverse-ai`, or a VPS: Mario's call), a live run
  against `mariomile/obsidian-sync-marioverse` with the Mac's sync job
  pulling, named per-agent commit authors (needs slice 1's named tokens).

**Validation:** 8 unit tests over real git repos (bare remote, Mac clone,
host clone): write → push → index; same-note Mac edit replayed in order
with no markers; unrelated change rebased; write on a deleted note dropped;
journal survives an offline restart; reads never commit and `.reflect/`
never enters history; dirty or non-git folders refused. End to end with the
debug binary and the real indexer: `capture` over HTTP reached the Mac's
clone as one `Kore host` commit; a note pushed from the Mac was found by
`search` over HTTP within one 5 s interval. `cargo clippy -p kore-cli
--all-targets -D warnings`, `cargo fmt --check`.
The Docker image builds and runs: it cloned a test vault, indexed it,
answered `capture` over HTTP and pushed the commit (`pulled 0, pushed 1`).

## Shared brain for agents, slice 1, 2026-11-04

Plan 32 slice 1 (Mario, 2026-11-04, "Entrambe in parallelo"): connect any
agent to the vault in a minute, give each its own key, and let it remember
facts signed with its name. Everything works from the `kore` CLI alone, with
no Kore app (Mario: "deve poter essere funzionante anche per chi non vuole
mai usare l'app").

- [x] Named agent keys: `kore keys add <name> [--write]`, `list`, `remove`.
  File `~/.config/kore/mcp-agents.json` (0600, outside the vault), re-read on
  every request, so adding or removing a key needs no restart. The Mac app
  keeps its own list in the keychain and passes it as `KORE_MCP_AGENTS`.
- [x] Each key is its own caller: read-only unless `--write`; OAuth tokens
  issued from it carry its id and stop working once the key is removed.
- [x] `remember` MCP tool: one fact per call, to today's daily or a named
  note, line `[confidence] fact (previously: old) — Agent, YYYY-MM-DD`. A
  named key's own name overrides whatever `agent` the caller claims.
- [x] Public `GET /setup.md` on `kore mcp --http`: per-client steps (bearer
  header, Grok bot, Claude, ChatGPT Developer Mode, Claude Code, Codex),
  then `vault_guide`. Holds no secrets.
- [x] ChatGPT OAuth redirect URIs accepted (fixed URI and
  `connector/oauth/<id>` prefix, path traversal rejected).
- [x] Settings, Remote access: "Copy setup prompt", and a list of named
  agents with Copy key / Remove and a Write switch.
- Not done: "last seen" per agent; recall stays the existing search.

**Validation:** `cargo fmt --check`, `cargo clippy --workspace
--all-targets -D warnings`, `cargo test -p kore-cli` (all pass), core
`remote-access.test.ts`, Chromium browser test of the Remote access field,
`pnpm check`. The iOS bindings check could not run in the container (no
Xcode toolchain); CI is its first pass. Needs a live test on the Mac with
ChatGPT and Grok bot.

## MCP at par with the in-app chat, 2026-11-04

User ask (Mario, 2026-11-04, slice C of the November analysis,
`/mnt/project-files/analisi/cosa-migliorare-2026-11.md`): agents reaching the
vault through `kore mcp` should find notes by meaning and change a passage,
like the in-app chat.

- [x] `kore search` is hybrid by default, the twin of `retrieve()`: the
  lexical ranking fused (RRF, K = 60) with semantic neighbors from the
  `embedding_chunks` / `embedding_vectors` the app writes (KNN 24, cosine
  cutoff 0.7, best chunk per note; filters constrain both legs, private and
  template notes never surface). `--mode lexical|semantic`; JSON gains
  `mode`, `semanticUnavailable` and a per-hit `heading`.
- [x] The query is embedded with the app's own all-MiniLM-L6-v2, read from
  the app's model cache (or `$KORE_MODEL_DIR`), run on `tract` (pure-Rust
  ONNX) with fastembed's exact tokenizer setup, mean pooling and
  normalization (`apps/cli/src/embed.rs`). Before trusting it the CLI
  re-embeds one stored chunk and requires cosine >= 0.99 with the app's
  vector; otherwise, or with no vectors / no model, hybrid serves lexical
  and says why.
- [x] `kore edit <note> --old --new` and MCP `edit_note` (`note`, `oldText`,
  `newText`): replace one passage only when it occurs exactly once in the
  body as read at write time; empty `oldText` appends. Frontmatter out of
  reach, private notes refused. Twin of `applyNoteEdit`.
- [x] `apps/desktop/scripts/search-recall.mjs`: recall@k of lexical vs hybrid
  on a fixed question file.
- Not done: the 20 fixed questions on marioverse.ai and their recall@5 run
  (needs the vault and the app-built index, i.e. the Mac).

**Validation:** `cargo test -p kore-cli` (unit + integration + MCP
end-to-end, including stale-text refusal and private refusal), `cargo
clippy -p kore-cli --all-targets -D warnings`, `cargo fmt`. The embedder
was checked against onnxruntime on a random BERT-shaped ONNX model built in
the container (cosine > 0.9999 on every reference text,
`KORE_TEST_MODEL_DIR` test); the real model could not be downloaded here
(Hugging Face blocked), so the stored-vector self-check is the first real
parity check. On a MiniLM-sized model: ~0.3 s to load, ~10-20 ms per query.
The release binary grows from 7.9 MB to 34.6 MB (tract + tokenizers).
**Next:** on the Mac, `kore search "<a question>" --json` must report
`"mode": "hybrid"`; then run the 20 questions.

## Index without the app (`kore index`), 2026-11-04

User ask (Mario, 2026-11-04, analysis "Kore: cosa migliorare", slice 2,
"ok per 2 e 3"): the CLI needed the app-built index for search, tags,
backlinks, list, tasks, recent, collection and done (`require_index`, exit
4), so an always-on `kore mcp` over a git clone could not search. Step 2 of
"Remote MCP over HTTP" below.

- [x] `crates/index-store` (`kore-index-store`): the index write path
  (`write.rs`), reconcile scan (`scan.rs`, now owning `FileMeta`), embedding
  writes and the read-only query guard moved out of the desktop crate, plus
  the batch transactions every host issues (`apply_notes`, `remove_notes`,
  `move_note_rows`, `touch_notes`, `set_index_meta`). The desktop's Tauri
  commands call them unchanged in behavior; the guarded read-only
  connection (`query::open_read_connection`) lives there too.
- [x] `packages/core/src/headless/`: an `IpcBridge` over newline-delimited
  JSON on stdio, and the entry that opens the index and runs `syncIndex`
  (or `rebuildIndex` with `--rebuild`). `pnpm --filter @kore/core
  build:indexer` bundles it into `dist/kore-indexer.mjs` (1.15 MB, no
  dependencies beyond Node).
- [x] `kore index [--rebuild] [--json]`: spawns Node on that script and
  serves its commands (`apps/cli/src/indexer.rs`: listing via the shared
  walker, guarded note reads, `db_query`, the index writes). An explicit
  `--graph`/`$KORE_GRAPH` folder without `.reflect/` is adopted. Docs:
  `docs/cli.md`.
- Not done: embeddings headless (semantic vectors stay an app pass), a
  `--watch` mode, shipping `kore-indexer.mjs` with releases and inside
  `Kore.app` (today it is built from the repo), a guard against running it
  on a graph the app has open.

**Validation:** `cargo test -p kore-cli -p kore-index-store` (two new
host tests: write then read back over the bridge; traversal, missing note
and write-through-query refused; a read through a symlinked directory is
refused, from the Cursor security review), `cargo clippy -p kore-index-store -p
kore-cli --all-targets -D warnings`, `cargo fmt --check`;
`stdio-bridge.test.ts` (2); `pnpm check` exit 0. End to end on a synthetic
5,155-note vault (frontmatter tags, `up:` links, tasks, 155 dailies) with a
debug `kore`: first run 13.4 s, `info` reports the index fresh, search,
tags, backlinks and tasks answer; after one edit and one rename the rerun
took 0.3 s (2 written, 1 removed). The desktop crate (the moved write path)
compiles only in CI here (no GTK/WebKit in the container): its `db` tests
run there.

**Next:** release packaging for `kore-indexer.mjs` (attach to the GitHub
release and bundle beside the sidecar), then run it on the agents' server
over the marioverse.ai clone with a cron `git pull && kore index`.

## Agent tools copied from Etch, 2026-11-05

User ask (Mario, 2026-11-05, "Copiamo le cose interessanti"), after a
read-only look at Etch (Makai Labs' markdown editor whose MCP server Claude
Code and Codex use on his Mac). Kore already had the vault map
(`vault_guide`), single-key frontmatter edits (`set_properties` with
`unset`), property search operators, and `readOnlyHint` on every tool. Added
what was missing, each a CLI command plus an MCP tool:

- [x] `kore grep` / `grep_notes`: every line with an exact text, with line
  numbers, from the files (no index). Private notes and placeholders skipped.
- [x] `kore route` / `path_between_notes`: shortest wiki-link chain between
  two notes in either direction, never through a private note (a route that
  turns private on disk is banned and searched again).
- [x] `kore explain` / `explain_note`: properties, tags, outline, word count,
  links and backlinks in one call. `links` and `backlinks` now expose a
  shared `collect`.
- [x] `kore skills [name]` / `list_skills`, `load_skill`: the vault's
  `agents/skills/*.md`, private ones hidden. Vault only: `~/.agents/skills`
  and other agent folders are not served (a remote MCP client would read
  the user's machine config).
- [x] `kore active` / `active_note`: reads `.reflect/workspace.json`
  (`version`, `activeNote`, `openNotes`, `updatedAt`), drops private and
  missing notes.
- [x] The desktop app writing `.reflect/workspace.json` as tabs change:
  policy in `packages/core/src/graph/workspace-state.ts` (note tabs across
  panes, pinned first, deduped; the Daily tab counts as its day's note;
  debounced 500 ms, unchanged snapshots dropped), a fixed-path atomic
  `workspace_state_write` Tauri command, mounted once in the main window.
  The scrolling daily stream reports the tab's date, not the focused day.
- [x] `docs/cli.md`, the graph skill and `kore-agent-memory` document them.
- [x] The Etch-style Library: see "Library: agent folders read-only in the
  sidebar" above.

**Validation:** `cargo test -p kore-cli` (108 unit incl. route BFS and
outline, 72 CLI incl. five new end-to-end tests with private notes, 2 MCP,
14 other), `cargo clippy -p kore-cli --all-targets -D warnings`,
`cargo fmt --all --check`, `cargo clippy -p reflect-open --all-targets
-D warnings`, `pnpm check`, `workspace-state.test.ts` (2 tests). Not yet
tried in the running app or from a real MCP client.

**Next:** on the Mac, open a few notes in Kore, then ask Claude Code "what am I
looking at in Kore?" and "how is X connected to Y?" through `kore mcp`.

## Sidebar you arrange yourself, terminal as a tab, 2026-11-04

User ask (Mario, 2026-11-04, screenshot): "nella sidebar dobbiamo poter
riorganizzare la sidebar come vogliamo, quindi spostare le posizioni types e
folder"; "terminal credo che lo possiamo togliere dalla sidebar", available
as a tab instead; evaluate a library like Ghostty. (The type-chip filter ask
from the same message is another thread's.)

- [x] Shelves (Pinned notes, Folders, Types) already dragged by their header
  since #263, but nothing said so. Each header now has a "…" menu on hover:
  Move up, Move down, Hide section. A step skips empty shelves.
- [x] Navigation rows (Daily notes, New note, All notes, Tasks, Graph) drag
  into any order and offer Move Up / Move Down / Hide on right-click
  (native menu). New settings `sidebarNav` (order) and `hiddenSidebarItems`
  (rows and shelves); `moveDetailsSection` is now generic, exported for the
  sidebar as `moveSidebarItem`.
- [x] Hidden rows and shelves come back from an "N hidden items" line at the
  foot of the shelves.
- [x] Terminal row removed from the sidebar. The tab strip's "+" menu now
  offers New note, Browser and Terminal; the palette, the app menu and the
  right-rail Terminal panel are unchanged.
- Ghostty: not adopted. Native Ghostty cannot draw inside the Tauri
  webview; `ghostty-web` (Coder, WASM build of libghostty's VT parser,
  xterm.js-compatible API, v0.4.0) is the only drop-in path. Recommendation
  to Mario: keep xterm.js for now and try `ghostty-web` in a small spike
  only if a concrete terminal bug (Unicode, rendering) shows up.

**Validation:** core `schema.test.ts`; `sidebar.test.tsx`,
`sidebar-sections.test.tsx`, `details-sections.test.tsx`,
`note-tabs-strip.test.tsx` on Chromium; `pnpm check`. WebKit left to CI.
Right-click menu on nav rows needs a look on the Mac (native menu is a no-op
in the browser tests).

## In-app browser blank after a menu closes, 2026-11-04

Bug (Mario, 2026-11-04, screenshot, v0.83.1): a Browser tab showed only
"current webview is not a WebviewWindow" instead of the page. Regression
from #310: once the child webview is docked, the main window holds two
webviews and Tauri no longer resolves a `tauri::WebviewWindow` command
argument for it. #310 made the pane call `browser_embed_show` again after a
menu closes, while the child exists, so the extractor failed.

- [x] `browser_embed_show`, `browser_embed_open`, `open_note_window`,
  `open_browser_window`, `window_bootstrap` and `quit_confirm` take
  `tauri::Window`; `toggle_devtools` takes `tauri::Webview`. Quit and
  opening a note window with a browser page open were exposed to the same
  error.
- [x] Guard test `no_command_takes_a_webview_window_argument` (browser.rs)
  fails on any `#[tauri::command]` with a `WebviewWindow` parameter.

**Validation:** `cargo fmt --check`, `cargo clippy -p reflect-open
--all-targets -D warnings`, `cargo test -p reflect-open` (426 pass; the 2
chmod-based tests fail only because the container runs as root). Guard
test checked red against the old `quit_confirm` signature. Needs a look on
the Mac.

## Menus above the in-app browser, 2026-11-03

Bug (Mario, 2026-11-03, screenshot): with a Browser tab open, the tab bar's
"+" menu opened under the web page, only "New note" peeked out. The page is a
native child webview, so it always draws above the app's DOM.

- [x] The pane hides the page while an app overlay (menu, listbox, dialog,
  popover, the command palette) overlaps its host, and shows it again when
  the overlay closes. New `browser_embed_hide` command (hide without
  releasing the page; `browser_embed_show` restores it), watcher in
  `components/browser/overlay-occlusion.ts`. Only the owning host acts, and a
  covered host that inherits the webview keeps it hidden. Toasts are skipped
  so a clip toast does not blank the page.
- Not done: toasts over the page are still drawn under it (pre-existing).

**Validation:** `browser-pane.test.tsx` on Chromium (hide while a menu
covers the page and show after, a menu that settles its position after
mounting, no hide for overlays elsewhere or toasts); `pnpm check`;
`cargo fmt --check`. Rust build, clippy and WebKit left to CI (no GTK in the
container). Needs a look on the Mac.

## Obsidian import, slice 1b: folder mapping, 2026-11-02

User ask (Mario, 2026-11-02, after slice 1 merged as #299): "dovremmo far
fare una mappatura?", given how freely both Obsidian and Kore let a vault be
organized. [Plan 31](plans/31-obsidian-import.md) slice 1b.

- [x] Core: `ImportMapping` (`obsidian-import/mapping.ts`) names which folder
  plays which role (daily folder + filename format, attachments, templates)
  and which folders are left out. `importMappingFromLayout` proposes it from
  `.obsidian/*.json`; `planImportMoves` now takes a mapping (a role on the
  vault root, or an unusable daily format, moves nothing).
- [x] Core: the dry run splits into `readObsidianImportSource` (the one slow
  read, plus the vault's folder list) and `buildObsidianImportReport` (pure,
  per mapping; reports excluded files). `dryRunObsidianImport` is gone.
- [x] Desktop: the Convert to Kore layout section shows the mapping as a table
  after the read; each edit rebuilds the report, reusing each note's
  round-trip verdict while its converted text is unchanged.
- Not done: remembering the mapping between runs (slice 2 will carry it into
  the conversion), the conversion itself, Bases.

**Validation:** core obsidian-import tests (10), the settings browser test on
Chromium (4), `pnpm check` exit 0. WebKit is left to CI. Not run on the real
vault.

**Next:** Mario runs the preview on marioverse.ai and corrects the mapping;
then slice 2.

## Movable Details panels, 2026-11-02

User ask (Mario, 2026-11-01, design review "più vicino a Notion"): the right
rail's panels should move, even into the main panel. Slice of the design and
frontend review, steps 1 and 2 of the three proposed (step 3, a section
embedded as a block in the note, needs Meowdown and is not started).

- [x] Arrange the Details sections. Drag a section by its header (a click
  still collapses it), or use the "…" menu that appears on hover: Move up,
  Move down, Hide section. Hidden sections come back from a quiet
  "N hidden sections" menu at the bottom of the panel. One arrangement for
  notes and days, each showing the sections it has; it persists in two new
  settings, `detailsSections` (complete order, same normalizing contract as
  `sidebarSections`) and `hiddenDetailsSections`. Moving by menu skips
  sections the route does not have (`moveDetailsSection` in core). The day's
  calendar stays on top: it is the panel's navigation, not a section.
- [x] Local graph in the main panel. Its "…" menu adds "Open in new tab"
  and "Open beside" (a pane next to the note). New `localGraph` route and
  tab kind (`{ kind: 'localGraph', path }`, keyed per note, restored with the
  session); the page is the same map and controls filling the pane, with a
  plain wheel zooming, and the tab reads "Graph · <note>". While that page is
  active the Details panel describes its note.
- Not done: other sections in the main panel (tasks and outline already
  have their screens or live in the note), dragging a section out of the
  rail onto a pane, step 3 (embed as a block).

**Validation:** core `schema.test.ts` (order and hidden normalization,
`moveDetailsSection`, the stored `localGraph` tab); browser
`details-sections.test.tsx` (stored order, move from the menu, hide and
show again) and `local-graph-section.test.tsx` (opens the page) plus the
whole `context-sidebar` folder on Chromium; `open-tab`, routing and panes
suites; `pnpm check`. Rendered check on the seeded `?seed=obsidian` vault in
Chromium: the menu, hiding History, and the local graph opened beside the
note. WebKit left to CI.

**Next:** Mario tries it on the Mac; if the arrangement feels right, decide
whether step 3 (local graph as a block inside a note) is worth a Meowdown
change.

## Design System 2, phase 1: status tokens, one radius ramp, contrast, 2026-11-02

User ask (Mario, 2026-11-01, design and frontend review, slice 4; plan in
the "Kore: revisione design e frontend" doc): the design system had drifted
about a third since the September audit (branch
`claude/design-system-97m01d`, never merged). Replace hard-coded status
colors and radii with tokens and make contrast pass on every theme. One PR,
merged last among the parallel slices because it touches many files.

- [x] Status tokens in `colors.css`: `--danger`, `--warning`, `--success`,
  `--info`, each with `-soft`, light and dark inks; `--destructive` is now
  `--danger` (`#c42020` light, `#f87171` dark, was red-500 at 3.76:1 on
  white). Tailwind `text-danger`, `bg-warning-soft`, `bg-success`, ...
- [x] Every raw status palette class in the app (`text-red-600
  dark:text-red-400`, `bg-amber-500`, `border-amber-500/30 bg-amber-500/10`,
  `bg-emerald-500`, ...) now reads a status token: 23 files, including
  `InlineAlert`, settings errors, backup and sync dots, mobile pills.
  `select-colors.ts` keeps its palette: tag option colors are categories.
- [x] Callouts: note/info/todo read `--info` (the accent), success/warning/
  failure/danger/bug read the status inks, so their titles pass and follow
  Paper and Ink. The note `hr` reads `--rule` (theme ink at 16%), not
  `--coolgray-200/700`.
- [x] One radius ramp: `spacing.css` derives sm/md/lg/xl/2xl from `--radius`;
  `data-radius` and Liquid Glass set only `--radius`; the `rounded-*`
  utilities read the same tokens via `--ds-radius-*`. The DS's 7px md is
  gone (the app already drew 6px). 39 bare `rounded` (fixed 4px, ignored the
  setting) became `rounded-sm`; the `min(var(--radius-md),…)` and
  `calc(var(--radius)-3px)` literals in Button, Select and InputGroup became
  `rounded-md`; checkbox, find bar and the mobile note card moved onto the
  ramp. Kept: chat composer `1.25rem`, the insights heatmap `3px` cells,
  `rounded-[inherit]` in the drawer.
- [x] Contrast: Light `--text-muted` `#8a8e96` (was 2.5:1 on the page),
  Paper `--text-secondary` `#7a6e5a` and `--text-muted` `#978a73` (were
  3.9:1 and 2.3:1). Dark indigo primary buttons fill with `--accent-fill`
  `#5e5ce6` (white label 5.06:1, was 3.42:1) while links keep `#7b7ef4`;
  Space fills with `#712fff`. `--text-on-brand` flips to near-black on the
  accents where white falls under 4.5:1 (light teal/green/amber/orange/
  lime/emerald/cyan/sky, every dark accent but indigo). A custom accent hex
  keeps the white label.
- [x] `theme-tokens.test.ts`: contrast floors for every solid-color theme
  (text 4.5, secondary 4.5, muted 3, the three status inks 4.5, on card and
  page) and the derived radius ramp. `docs/design.md` updated.
- Spacing needed no sweep: 8 arbitrary spacing values, all deliberate
  (safe-area, optical nudges).
- Not done (DS2 phases 2-4): Button/Badge hover per design.md, focus-rule
  opt-outs, `text-[13px]` and 9-11px literals (`text-3xs`), Tailwind
  `shadow`, scrim/media tokens for the lightbox, off-scale durations, dead
  tokens.

**Validation:** `theme-tokens.test.ts` (20 tests; a mutation back to the old
Paper value fails it), `pnpm check`, a production `vite build` confirming
`rounded-md` compiles to `var(--ds-radius-md)` with no cycle. WebKit runs in
CI only.

**Next:** Mario reviews on the Mac (a dark theme, Paper, a callout, Settings
errors) and merges after slices 2, 3, 5 and 6. Then DS2 phase 2 (primitives).

## One date format, 2026-11-02

User ask (Mario, 2026-11-01, design review slice 5, started 2026-11-02 with
"finisci tutto"): the audit found four date shapes on screen (`10/31/2026`
in All notes, `2025-01-12` in properties, `Sun, November 1st` on dailies,
`2 days ago` in chat history), which read like four different apps.

- [x] Two shapes, both following Settings → Date format: the spelled-out
  day for daily subjects and headings (`Mon, November 2nd, 2026`,
  unchanged), and one compact date everywhere else (`Nov 2`, `2 Nov`, the
  year only away from the current one; `iso` keeps `2026-11-02`).
  `formatShortDate` in `apps/desktop/src/lib/dates.ts` is that compact
  date; the daily pill's own copy of it is gone.
- [x] Lists say how recent: the time today, `Yesterday`, the weekday within
  the last week, the compact date beyond (`formatRecencyLabel`, now by
  calendar days instead of the Sunday-start week). Chat history (desktop
  and mobile) uses it instead of date-fns `formatDistanceToNow`.
- [x] Date properties under the title and in Details render through the
  compact date like table cells and cards already did; the desktop Tasks
  row's source shows the compact date, as mobile already did.
- [x] Moments with a time (connector "Last synced", agent run history) go
  through `formatDateTime` (`Nov 2, 5:20pm`) instead of the browser locale.
- Not changed on purpose: dates the user typed (note titles such as an
  Obsidian `15-05-2024` daily outside the daily folder, property text that
  is not a date), and the editor's `[[YYYY-MM-DD]]` links.

**Validation:** `dates.test.ts` (compact date, recency with `Yesterday` and
the last-week weekday, date and time), browser tests for All notes, cards,
properties header and Details, Tasks (desktop and mobile), the daily pill,
chat, agents and settings on Chromium; `pnpm typecheck`, `pnpm lint`; one
screenshot of All notes on `?seed=obsidian` (Updated reads `Sat`, was
`10/31/2026`). WebKit runs in CI.

**Next:** slice 6 (readable graph) on Mario's go.

## Readable Graph view, 2026-11-02

Slice 6 of the design and frontend review (project Claude Doc "Kore:
revisione design e frontend"): on the 5,165-note `?seed=obsidian` vault the
full Graph view was a ball of circles with names scattered on top, names
grew to 40+ px when zooming in (the font size was in layout units), every
note with 14 or more backlinks drew the same size, and the hover spotlight
stayed on after the pointer left the canvas.

- [x] Labels in screen space: 11 px (12 px semibold for hubs) at every zoom,
  with a halo in the canvas color so a name reads over edges and circles.
  Offered spotlight, neighbors, search matches, then by backlinks, and
  placed greedily through a grid collision index with a gap
  (`apps/desktop/src/lib/graph-readability.ts`). Zoom reveals names: a note
  earns its label once its circle is at least 7 px on screen; the ten
  most-linked notes are always offered. Off-screen names are skipped.
- [x] Hubs: radius grows with the square root of backlinks up to 100 (was
  linear, capped at 14). The top 2% of linked notes (at least 5 backlinks)
  paint above other circles, with darker, bolder names.
- [x] Dense maps: resting edges fade with edge count (full up to 1,000,
  35% from 20,000); every circle gets a 1 px ring in the canvas color.
- [x] Layout: optional radii turn on circle collision in the leaf pass of
  the Barnes-Hut repulsion (not scaled by the cooling temperature), so a
  dense core zooms into separate notes. The local graph gets it too.
- [x] Leaving the canvas clears the hover spotlight.

**Validation:** `graph-readability.test.ts` and `graph-layout.test.ts`
(collision cuts overlaps in a dense 300-note core by more than 10x) on
node; graph-map canvas/screen and local-graph suites on Chromium, with a new
pointer-leave test; typecheck, eslint, oxfmt. Bench (`KORE_BENCH=1`): the
5,165-note layout step p50 went from 17.6 ms to about 19.7 ms with collision,
259 steps as before. Rendered before/after on the seeded vault in Chromium
(project files, `screenshot/grafo-leggibile/`). WebKit left to CI; not tried
on the real vault.

**Next:** on the Mac, open Graph on marioverse.ai and check that the
overview names the MOCs and that zooming into a cluster reads well.

## Obsidian import, slice 1: dry run, 2026-11-02

User ask (Mario, 2026-11-02, thread "Kore vs Obsidian gap"): Kore must not
change how it works to match Obsidian; an Obsidian vault should be migrated
into Kore's shape. Granola and Readwise stay out of scope. Direction and
slices in [Plan 31](plans/31-obsidian-import.md), which reopens Plan 13's
"no Obsidian import" non-goal.

- [x] Core (`packages/core/src/obsidian-import/`): `planImportMoves` (dailies
  to `daily/YYYY-MM-DD.md`, the attachment folder to `assets/`, the templates
  folder to `templates/`, case-folded conflicts leave a file in place),
  `rewriteImportLinks` (links to a daily by path or old name become
  `[[YYYY-MM-DD]]`; path embeds, Markdown images and template paths follow
  their file; bare names, display text, fragments and code untouched), and
  `dryRunObsidianImport` / `buildObsidianImportReport` (reads every note,
  converts in memory, classifies each body with an injected round-trip check,
  reuses the compatibility scan). Writes nothing.
- [x] `dateFromDailyPath` takes an optional layout; `applySplices` is exported
  from `markdown/retitle.ts`.
- [x] Desktop: Settings → Sync & data → **Convert to Kore layout** (only for
  vaults with Obsidian settings) runs the preview on request with the
  editor's `checkRoundTrip` and lists moves, rewritten links, normalized
  notes, lossy notes and conflicts.
- Not done: the conversion itself (slice 2, to a copy), Bases (slice 3),
  retiring the runtime vault profile (decided 2026-11-02: after the importer converts a real vault).

**Validation:** core `plan.test.ts` and `dry-run.test.ts` (7 tests), the
settings browser test on Chromium (2 tests), `pnpm check` exit 0. WebKit is
left to CI. Not run on the real vault.

**Next:** Mario runs the preview on marioverse.ai in Kore; then slice 2.

## Clean shell, 2026-11-01

User ask (Mario, 2026-11-01, "Revisione design e frontend", slice 2 of the
review plan): make the app's frame simpler to read, by removing and
reordering only, no new features.

- [x] The context rail exists only where it has something to show: a note,
  a day, or All notes (whose selected row is the side peek). Graph, Tasks,
  Chat, Terminal, Browser, Bases, Canvas and Search get the full width, and
  the strip's right toggle goes with the rail. A panel opened from the "+"
  (Chat, Calendar, ...) keeps the rail on those routes too, without the
  Details tab. The rail's tab state moved into `SidebarProvider` so the shell
  can tell; `routeHasDetails` in `sidebar-route.ts`. All notes with no
  selection now says "Select a note to preview it here."
- [x] The sidebar's "Open" shelf is gone: it repeated the tab strip row for
  row. `open` left the `sidebarSections` enum; a stored `open` entry is
  dropped by the existing normalization.
- [x] Inactive tabs keep a hairline outline (`tab-pill.ts`), so they read as
  tabs; active and inactive share the 1px border, so selecting no longer
  nudges the label.
- [x] While a first index builds and no shelf has data yet, the shelves area
  shows a quiet placeholder; the shelves then fade in together instead of
  popping in one under another.
- [x] Tasks: group headers sit on the list's surface (no tinted band, so no
  empty band between groups), and "+ Add" shows at rest only on the Current
  (today) group; elsewhere on hover or focus.
- Not done: no PR video (Mario, 2026-11-01 19:55: videos only when he asks).

**Validation:** browser tests on Chromium for context-sidebar,
workspace-content (new: rail hidden on Graph, kept with an opened panel or on
All notes), sidebar, note-tabs-strip, tasks-screen, workspace-pane (155
pass); core `schema.test.ts`; `pnpm typecheck`; eslint, oxlint, oxfmt on the
changed files. Visual check on the dev build with `?seed=obsidian`. WebKit
runs in CI.

**Next:** Mario tries it on the Mac after the release; slice 3 (lighter
boot) per the review plan.

## Remote MCP over HTTP, 2026-11-01

User ask (Mario, 2026-11-01, thread "Dare il vault agli agenti cloud"):
cloud agents (Claude on the phone, Grok-style bots, OpenAI) should read and
use the vault. Kore is turning into a portable memory vault for agents. He
picked a two-step plan: first `kore mcp` over HTTP served from the Mac, then
an always-on server off the Mac.

- [x] `kore mcp --http <addr>`: the existing handler over Streamable HTTP
  (stateless `POST /mcp`, 202 for notifications, 405 on GET), four worker
  threads, `tiny_http`. TLS and the public URL come from a tunnel.
- [x] Auth from one secret, `KORE_MCP_TOKEN` (min 24 chars): a static bearer
  for API clients, and a built-in single-user OAuth server for Claude's
  connectors, which need OAuth on personal accounts (static headers are a
  beta for some organizations). DCR, authorize page asking for the token,
  PKCE S256, refresh; stateless HMAC-signed codes and tokens, one-use codes;
  redirects limited to Claude's callback, loopback, and `--redirect-uri`.
- [x] `docs/cli.md` "Remote access over HTTP".
- [x] Settings → Agents → Remote access (Mario picked "inside #294",
  2026-11-01): one switch. The app makes a token and keeps it in the
  keychain (`kore-mcp-token`), runs `kore mcp --http 127.0.0.1:8765` as its
  own child for the open graph (restarted on a graph switch, a read-only
  change or a new token; stopped on quit), reads this Mac's MagicDNS name
  from `tailscale status --json`, passes `--public-url`, and runs
  `tailscale funnel --bg 8765`. When Funnel is off for the tailnet it shows
  the enable link; without Tailscale the server still runs locally. Copy URL,
  Copy token, New token, Read-only (on by default). Rust (`remote_mcp.rs`)
  only spawns the server and runs `tailscale status|funnel` with a timeout;
  the policy is `packages/core/src/app/remote-access.ts`.
- Not done: an index the CLI builds without the app (step 2, the always-on
  server on a VPS over the GitHub clone).

**Validation:** `cargo test -p kore-cli` (three new router tests: 401 with
`resource_metadata`, full OAuth round trip with PKCE plus replay and expiry,
foreign redirect refused), clippy `-D warnings`, fmt; a curl smoke against
the real binary (401, discovery metadata, `read_note` with the bearer, 202
for a notification, DCR). Remote access switch: `cargo test -p reflect-open
remote_mcp`, clippy, `remote-access.test.ts` (token, Tailscale parsing,
start order with a fake bridge), browser tests for the field and the runner.
The iOS `cargo check` can't run in the Linux container (objc2 needs Apple's
toolchain); the module is plain `std`. Not yet tried on a real Mac with
Tailscale, nor from claude.ai or Grok.

**Next:** on the Mac, install Tailscale, turn on Remote access in
Settings → Agents, add the URL as a custom connector in claude.ai, paste the
token, and ask Claude on the phone to search the vault. Then step 2: a headless indexer in the CLI.

## MCP resources and prompts, 2026-10-17

User ask (Mario, 2026-10-17, "Continua" on the next round): the `kore mcp`
server from #277 only had tools. Add resources and prompts where they make
an agent more useful on a second-brain vault, keeping private notes hidden
and the read-only switch meaningful.

- [x] Resources. Every note is a resource whose URI is the app's own deep
  link, `kore://note/<encoded path>` (byte-for-byte `noteDeepLink`), so an
  agent's citation opens the note in Kore and Claude Desktop / Claude Code
  can attach any note. `resources/list` pages all public notes newest first
  (1000 per page, from `kore list`), led by `kore://today` and
  `kore://tasks`. Templates `kore://note/{note}` and `kore://daily/{date}`;
  `resources/read` runs `kore show`/`today`/`tasks`, so a private or missing
  note is a -32002 error with the CLI's message and no content.
- [x] Prompts: `daily_review` (a day's daily note plus open tasks),
  `weekly_review` (the last seven dailies, other notes changed this week,
  open tasks) and `connect_note` (a note with its links and backlinks, asking
  for missing links). They embed notes as resources and only ask the model
  to read and propose, so `--read-only` keeps all three. Kept to three on
  purpose: anything else is a question the chat can ask with the tools.
- [x] `<note>` resolves a frontmatter `id` (index only, after date and path),
  so a `kore://note/<id>` link copied from the app reads back through MCP and
  works in every CLI command, like the app's `resolveNoteTarget`.
- [x] Settings → Agents copy mentions notes and prompts; `docs/cli.md`.
- Not done: `completion/complete` for prompt arguments, resource
  subscriptions, an HTTP transport.

**Validation:** Rust unit tests in `mcp.rs` (URI codec and parsing, paging,
read errors, prompts under read-only, a review without its daily) and an
end-to-end session over the real binary under `--read-only`
(`apps/cli/tests/mcp.rs`: list hides the private note, read by path and by
id, private read refused, `connect_note` lists the link); a CLI test for id
resolution; `cargo test -p kore-cli`, clippy `-D warnings`, fmt. Not yet
tried from a real MCP client.

**Next:** on the Mac, in Claude Desktop attach a note from the Kore server
and run the `daily_review` prompt.

## Search operators in the CLI and MCP, 2026-10-17

Follow-up to #279 (Mario: "Continua"): the palette understood Obsidian's
operators, but `kore search` matched every token literally, so an agent's
`tag:#type/person path:CRM/` found nothing the app would.

- [x] `apps/cli/src/search_query.rs`: `parse_search_query`, the Rust mirror
  of `parseSearchQuery` (`filter-query.ts`), the whole grammar: `#tag`,
  `is:`, `links:`, `linked-from:`, `updated:`, `prop:`, plus #279's
  phrases, `-word`, `-"phrase"`, `tag:`, `-#tag`, `path:`, `file:` and
  their negations, `[key]`, `[key:value]`. Unit tests are
  `filter-query.test.ts` case for case.
- [x] `search.rs`: every filter as a `notes` predicate (twin of
  `operatorPredicates` and the `where` chain in `searchWithFilters`),
  applied to ranked and title-recall rows alike; phrase and exclusion FTS
  builders mirror `search-query.ts`. Filters with no text list notes newest
  first, like the palette's recall feed. Phrases and exclusions match by
  `search_fts.path`, not by rowid.
- [x] `links:`/`linked-from:` resolve like `show`; no match means no
  results, a private target is refused (exit 3). Results stay private-free.
- [x] The MCP `search` tool runs `kore search`, so it gets the operators for
  free; its description now lists them. `docs/cli.md` and the graph skill
  document them.
- Known difference kept from before: CLI search excludes templates but
  still lists tag definition notes, the app excludes both.

**Validation:** `cargo test -p kore-cli` (parser unit tests, six new
end-to-end search tests on an Obsidian-shaped fixture), `cargo clippy
-p kore-cli --all-targets -D warnings`, `cargo fmt --check`.

**Next:** on the Mac, after the release, run
`kore search "tag:#type/person path:CRM/"` against marioverse.ai and check
it lists the same notes as ⌘K.

## Local graph in the note sidebar, 2026-10-17

Autonomous run, third discovery round ("Giro autonomo di miglioramenti"):
Kore had the full-vault Graph screen but nothing per note, which is the
Obsidian view people keep open beside a note.

- [x] Core `getLocalGraph(path, { depth, tags })`
  (`packages/core/src/indexing/local-graph.ts`): the note, its outgoing
  links and backlinks (frontmatter `up:`/`related:` included, since the
  index stores them as wiki links), and at depth 2 the notes around those,
  ranked by how many direct neighbors reach them. Caps: 30 direct
  neighbors, 60 notes in all, 12 tag nodes; the rest is `hidden` and shows
  as "+N more". Strongest links first, ideas before dailies on a tie.
  Links leaving and arriving run as two queries: an `OR` across the
  view's two columns scanned the whole link table (depth 2 on a hub went
  from 121 ms to 37 ms in the bench).
- [x] Desktop: "Local graph" section in the note sidebar, after Outline,
  on the Graph screen's canvas (no second engine). Depth 1/2, Tags (off by
  default), click opens, ⌘-click opens in the split, a tag opens its note
  list, "Open in Graph" opens the Graph screen focused on the note
  (`graphMap` route gained `focus`). Plain wheel scrolls the sidebar;
  pinch or ⌘-wheel zooms. The body mounts only while the section is open,
  so a collapsed section queries and lays out nothing.
- Not done: iPhone (its context sheet has no canvas surface), the daily
  sidebar, links between two depth-2 notes (only links touching the first
  ring are drawn).

**Validation:** core `local-graph.test.ts`; browser
`local-graph-section.test.tsx`, graph-map screen and canvas suites on
Chromium; typecheck and lint on the touched files. Bench
(`KORE_BENCH=1`, wasm SQLite, 5,166-note `?seed=obsidian` vault):
depth 1 is 4 ms on an ordinary note and 12 ms on the busiest hub
(31 nodes, +283 hidden); depth 2 with tags is 9 ms ordinary, 37 ms hub
(72 nodes); layout settles in 1-25 ms of total compute. Rendered check
in Chromium on the seeded vault: section, depth 2, tags and the hand-off
to the focused Graph screen. WebKit left to CI; not tried on the real
vault.

**Next:** on the Mac, open a MOC note in marioverse.ai and check that the
local graph reads well at sidebar width and that "Open in Graph" lands on
the same neighborhood.

## Pane error boundary, 2026-10-17

Autonomous run ("Una nota rotta non blocca l'app"). In the browser dev build
(`?seed=obsidian`) opening any note with an image white-screened the whole
app: `convertFileSrc` from `@tauri-apps/api/core` throws without the Tauri
global, and desktop had no error boundary, so one render exception unmounted
the root.

- [x] Every route renders inside `PaneErrorBoundary`
  (`apps/desktop/src/components/pane-error-boundary.tsx`, mounted in
  `RouteContent`, so each split pane and note window gets its own). A crash
  shows `PaneErrorCard`: the file path, the error, "Reload pane", "Reveal in
  Finder" (native shell only) and "Copy path"; the sidebar, tabs and other
  panes stay live. Navigating the pane clears the card. The crash goes to the
  local log via `logWebview` with the path (or route kind).
- [x] `MarkdownPreview` wraps `MarkdownView` in the same boundary with a
  one-line fallback, since previews (⌘K palette, hover cards, note peek,
  chat) render outside the panes; the ⌘K preview was the surface that took
  the app down in the repro.
- [x] Asset URLs go through the bridge: `IpcBridge.assetUrl` (optional) and
  core's `assetUrl(generation, path)`, which returns null instead of
  throwing. The Tauri bridge maps it to `reflect-asset://` via
  `convertFileSrc`; the dev bridge serves assets written this session as
  `data:` URLs and null otherwise. `use-asset-persistence`, chat attachments
  and HTML export no longer import `convertFileSrc`.

**Validation:** new browser test (a pane child throws: card shows, the log
line lands, a sibling button stays clickable, Reload and navigation
recover), plus the asset-persistence, route-content, chat-attachments,
command-palette and context-sidebar browser tests on Chromium; `pnpm check`.
Dev build with Playwright: on master opening "Luca Rossi 1" (has an image
embed) via ⌘K blanked the window; on the branch it opens; with the old asset
code put back, the note pane shows the card and the rest of the app works.
WebKit left to CI; not run in the native shell.

**Next:** none required. If a crash card shows on the Mac, the log line
(`pane crashed (<path>)`) in the app log names the file.

## Folder pages, 2026-10-17

Autonomous run, second discovery round. A sidebar folder only expanded in
place, so `CRM/People` in marioverse.ai dumped 600 rows into the sidebar and
a folder could not be seen as a page.

- [x] A folder's name opens its page; the chevron still expands it. The page
  is the All notes screen under a new `NoteListFilter` kind
  (`{ kind: 'folder', folder }`): breadcrumb of parent folders, subfolders as
  chips with counts, then the folder's notes in the same list/grid with the
  shared sort, a title filter and an "Include subfolders" switch (both reset
  per folder). Each folder keeps its own tab (`folder:<path>` tab key).
- [x] `listNotes({ folder: { path, recursive } })` lists every kind filed in
  the folder (dailies and templates included, matching the tree) with a
  `substr` prefix match, so `_`/`%` match literally and case stays
  significant.
- [x] "+" on a folder page asks for a title and creates the note in that
  folder (`createNoteInFolder`, vault naming rules and collision suffixes).
  It is eager rather than ⌘N's lazy ULID note because only the new-note
  folder renames a file after its first title.
- [x] An expanded sidebar folder shows at most 50 note rows, then "Show all
  N" to its page (the vault root is never capped).
- Folders stay read-only: no create, rename or move.

**Validation:** core flow test on a real SQLite index (own vs recursive,
literal `_`, case), `createNoteInFolder` and `findFolder` unit tests; sidebar
and All notes browser tests on Chromium; typecheck and lint on touched
files. In the dev build with `?seed=obsidian`: Show all 600 opens People in
~0.2 s, CRM shows its two subfolders, "+" created `CRM/Acme Corp.md`.
WebKit left to CI.

**Next:** on the Mac, open `CRM/People` from the Folders section.

## Nested tags as a tree, 2026-10-17

Autonomous run, second discovery round. marioverse.ai carries nested tags
on 3,924 notes (`type/person`, `domain/ai`, …); the sidebar's Types section
listed them flat, dozens of "Domain/ai"-style rows, and `#domain` had no
page of its own because no note carries it exactly.

- [x] Core (`packages/core/src/indexing/tag-tree.ts`): `listTagTreeCounts`
  walks every tag's `/` segments in one recursive CTE (folded key and
  display casing in step) and counts distinct non-daily notes per prefix,
  so a note tagged `#domain/ai` and `#domain/design` counts once under
  `domain`. `buildTagTree` (pure) nests the rows; a missing parent hangs a
  child from its nearest ancestor, `#a/` (empty segment) is dropped.
- [x] Prefix semantics for the tag page (`tag-match.ts`,
  `carriesTagOrNested`): `listNotes({ tag })` and `listCollection` match the
  tag or any tag nested under it (Obsidian's rule, like Bases' `hasTag`),
  as an `EXISTS` over a key range, so `#domain` lists `#domain/ai` notes
  once each and never `#domains` or `#domain_x`. This also widens rollups
  and reusable collections on a parent tag the same way.
- [x] Sidebar: rows nest with a chevron (expand state per session, shared
  `useSessionExpanded` with the Folders shelf), children show their leaf
  name, icons and configure stay per tag. A vault with no nested tags looks
  as before. `useNoteTags` is gone (the section was its only user).
- Not done: iPhone (no Types section there), auto-expanding the active
  tag's ancestors, the `kore` CLI.

**Validation:** core `tag-tree.test.ts` plus real-SQLite flow tests (tree
counts with a daily excluded, parent page via list and collection, no
look-alikes); indexing/tags/ai node suites 101 files / 1,094 tests;
`sidebar.test.tsx` and the all-notes screen and collection-flow suites on
Chromium; typecheck and lint clean. Manual pass on `?seed=obsidian`
(5,165 notes): Types shows Domain 3,908 and Type 4,786, expanding lists
Ai, Design, Growth… with counts, and #Domain's page lists its notes.
WebKit left to CI; query time not measured natively.

**Next:** on the Mac, Types in marioverse.ai should show `type` and
`domain` as two expandable rows.

## Obsidian callouts, 2026-10-17

Autonomous run ("Giro autonomo di miglioramenti"). Kore only recognized the
five GitHub alert kinds, and drew them only in the live editor: Obsidian's
`[!example]`, `[!faq]`, `[!quote]`, `[!bug]`, aliases like `[!tldr]`, custom
types and foldable `[!x]-`/`[!x]+` callouts showed as plain blockquotes with
a literal marker, and every preview showed the marker raw.

- [x] Core (`packages/core/src/markdown/callout.ts`): the 13 Obsidian kinds
  plus their aliases (`CALLOUT_ALIASES`), unknown types styled as `note`
  and titled after the token (`calloutLabel`), the fold sign, and where the
  title starts. `separateCalloutTitles` gives a title line its own
  paragraph in the rendered copy of read-only views (never the file).
- [x] Editor (`callout-plugin.ts`, mounted by `CalloutHighlighter`):
  ProseMirror decorations instead of the old DOM observer. Kind color and
  Solar icon, colored title, the `[!type]±` token hidden unless the caret is
  on the title line, a fold button for `+`/`-` callouts. Folding is plugin
  state only, never a document change; a caret inside a folded body shows it.
- [x] Read-only views (`callout-dom.ts`): `MarkdownPreview` (palette preview,
  transclusions, Canvas cards, hover previews, peek, chat), backlink
  snippets and the HTML
  export stamp the same attributes; interactive previews fold on a title
  click, the export prints every callout open.
- [x] Styles moved to `apps/desktop/src/styles/callouts.css`; new callout
  hue tokens (`--blue-500`, `--cyan-500`, `--orange-500`, `--purple-500`).
  The `/` menu lists all 13 kinds, aliases as keywords. The compatibility
  report's Admonition hint now points at callouts.
- [x] Backlink snippets share the read-only path (`use-callout-dom.ts`),
  always shown open like their collapsed bullets.

**Validation:** core callout tests (parser, aliases, fold, title split);
browser tests on Chromium for the editor plugin (kind, hidden marker, fold
button, markdown unchanged), `MarkdownPreview` (title, default label, fold
click), the HTML export, the slash menu, plus Canvas, embedded note, tasks,
link cards and hover preview suites; typecheck and lint. WebKit is left to CI.

**Next:** on the Mac, open a marioverse.ai note with `> [!faq]-` and check
the fold button, then a transclusion of it and an HTML export.

## Obsidian search operators, 2026-10-17

Autonomous run ("Giro autonomo di miglioramenti"). On marioverse.ai (~5,100
notes) search had Kore's own tokens (`#tag`, `is:`, `links:`, `prop:`,
`updated:`) but none of the Obsidian operators Mario types out of habit:
every word was a prefix term, quotes were split, `-word` was searched for.

- [x] The palette grammar (`packages/core/src/indexing/filter-query.ts`)
  parses Obsidian's operators into `SearchFilters`: `"exact phrase"`,
  `-word` / `-"phrase"`, `tag:#x` / `tag:x`, `-#tag`, `path:` / `-path:`,
  `file:` / `-file:`, and `[key]` / `[key:value]` (spaces allowed inside
  the brackets; same semantics as `prop:`). Half-formed tokens stay text.
- [x] Every tag filter now matches nested tags (`#type` finds
  `#type/person`), as an index range on `tag_key`, so `tag:#type` covers
  the vault's `type/*` frontmatter tags.
- [x] SQL (`search-operators-sql.ts`): path and file name are substring
  matches on the folded `path_key`; phrases and exclusions are FTS rowid
  sets (one MATCH each). Phrases also join the ranked MATCH, so they
  highlight in snippets. Mobile All notes gets the operators through
  `buildAllNotesSearch`.
- [x] The palette shows each operator it understood as a chip under the
  input (exclusions in red), and the footer lists the syntax.
- Not done: the `kore` CLI `search` still takes plain text only (it
  never parsed Kore's own filter tokens either; porting the grammar to Rust
  is its own slice). Negated properties (`-[status:done]`), regex and
  Obsidian's `line:`/`block:`/`section:` operators are not supported.

**Validation:** new parser tests, a real-SQLite flow test
(`search-operators-flow.test.ts`: nested frontmatter tags, path, file,
property, phrases, exclusions), a palette chip test on Chromium; core
indexing and mobile search-filter suites green; typecheck and lint.
WebKit is left to CI. Not tried on the real vault.

**Next:** on the Mac, ⌘K in marioverse.ai: `tag:#type/person path:CRM/`
should list people, `"Product Heroes" -path:Journal` the non-daily notes
quoting it.

## New notes from a base, 2026-10-17

Autonomous run ("Giro autonomo di miglioramenti"). Bases were editable
(PR #271) but you couldn't add a row, the gap left after editing.

- [x] Core (`packages/core/src/bases/new-note.ts`): `baseNewNotePrefill`
  reads the conditions every matching note must meet from the global and
  view filters, through `and` lists and `&&` only: `prop == value` (bare,
  `note.x`, `note["x"]`, either side), `file.hasTag(…)` (first tag) and
  `file.tags.contains(…)`, `file.inFolder(…)` and `file.folder == …`.
  `or`, `not`, computed keys and anything else prefill nothing.
  `runBaseView` returns it as `newNote`; `baseNewNotePrefillForGroup` adds
  a lane's `dropValue` (the lane wins over a filter on the same key; the
  empty lane and link lanes add nothing). `createBaseNote` writes `id:`,
  the H1, the properties and `tags:` (via `addNoteTag`) through the new
  `createNoteWithSource`, which claims a collision-free title-derived path
  in the filter's folder, else the vault's new-note folder (`_inbox`,
  title-named, in an Obsidian vault). The `.base` file is never written.
- [x] Desktop and iPhone (`BaseViewContent`): "+ New" ends every layout
  (table, cards, list; each grouped section, with its group value), every
  board lane, and an empty view. The title is typed in place and the note is born on Enter, like the
  collection table's line; Escape or an empty title leaves no file. The
  view refreshes on the write's re-index. `baseNoteFitsView` (run-view.ts)
  runs the view's filters over the note as written; when a condition the
  prefill can't satisfy (`or`, `not`, dates, formulas) leaves it out, a
  toast says it was created but isn't listed here, with "Open".
- Not done: the fit check sees the note without links or body tags, so a
  filter on those can flag a note that does show once indexed.

**Validation:** core `new-note.test.ts` (and-chain prefill, ignored `or`
and computed keys, lane value, note source, view fit) and a
`createNoteWithSource` folder test; desktop `base-screen.test.tsx` (lane
"+ New" calls core with filter tag plus lane value and no notice; list
"+ New" under an `or` filter shows the notice) on Chromium; typecheck, oxfmt, oxlint and eslint
on the touched files. WebKit left to CI. Not tried on the real vault.

**Next:** on the Mac, in a CRM or projects base of marioverse.ai, "+ New"
in a board lane should create the note in the base's folder with the lane's
status and the base's tag.

## MCP server for agents, 2026-10-17

User ask (Mario, 2026-10-17, autonomous run): make Kore the second brain for
humans *and* agents. Agents could already drive the graph through the
`kore` CLI plus the bundled skills, which only works for agents with a
shell and a skill loader. Claude Desktop, Cursor and other MCP clients had no
way in.

- [x] `kore mcp` (`apps/cli/src/mcp.rs`): an MCP stdio server with 19 tools
  (12 reading, 7 writing). Each tool runs one existing subcommand as a child
  process with `--graph <root> --json`, so the JSON contracts, structural
  writes and the private-note block are the CLI's own, with no second code
  path. Argv only, positionals after `--`. Failed commands are
  `isError` tool results; `--read-only` hides and refuses the writers.
- [x] Settings → Agents → MCP server: the `mcpServers` JSON and the
  `claude mcp add` line for the open graph (bundled CLI path from
  `skill_status`), a read-only switch, copy buttons. Built by
  `mcpClientSetup` in core. Nothing is written to any client's config.
- [x] `docs/cli.md` § MCP server.
- Not done: MCP resources/prompts (tools only), a remote (HTTP) transport,
  writing the config into Claude Desktop for the user.

**Validation:** Rust unit tests (argv mapping, tool errors, read-only,
protocol negotiation) and an end-to-end session over the real binary
(`apps/cli/tests/mcp.rs`: initialize, search hiding a private note,
read_note refused on it, append written); `cargo clippy -p kore-cli
--all-targets -D warnings`, fmt; core `agent-skill.test.ts`; desktop
`agents-section.test.tsx` on Chromium; typecheck, oxfmt, oxlint, eslint on
touched files. WebKit left to CI. Not yet tried from a real MCP client.

**Next:** on the Mac, copy the config from Settings → Agents into Claude
Desktop (or run the `claude mcp add` line) and ask it something a note
answers.

## Obsidian templates, 2026-10-10

Next batch after 0.76.0 ("Prossimo giro di funzionalità"). marioverse.ai
keeps 16 templates in `_system/templates` (Person, Company, Meeting,
Project, Decision-Record, Weekly/Monthly…), named by
`.obsidian/templates.json`. Kore only knew `templates/`, so the picker was
empty, the templates were indexed as ordinary notes (their `- [ ]` lines
in Tasks), and inserting one dropped its frontmatter, which for Person and
Company is most of the template.

- [x] `templates.json` joins the vault profile: `VaultLayout.templatesFolder`
  (never the vault root) drives `isTemplatePath` and `templatePath`, and
  `templateDateFormat` / `templateTimeFormat` drive `{{date}}` / `{{time}}`
  in inserted templates and today's daily seed (Obsidian's defaults
  `YYYY-MM-DD` / `HH:mm` when the file omits them). The folder is in the
  index stamp, so adopting it rebuilds once. `obsidian_config_read`
  returns the file raw.
- [x] Inserting a template merges its frontmatter into the note
  (`mergeTemplateFrontmatter`, `packages/core/src/markdown/template-frontmatter.ts`):
  missing or empty keys take the template's value as written, lists merge,
  filled keys keep the note's value, tags go through `addNoteTag`, `title:`
  and `id:` never travel, placeholders expand in values. Malformed YAML on
  either side leaves the note alone. This applies to Kore's own templates
  too; one whose only frontmatter is its `title:` changes nothing.
- Not done: the `kore` CLI's `new --template` still reads `templates/`.
  Creating or renaming a template in Settings names the file by slug even
  in a title-named vault.

**Validation:** new core tests (layout, merge) and the insert flow test;
core node suite 175 files / 2,342 tests; the template slash-menu, graph
chooser, graph provider and hooks browser tests on Chromium; typecheck and
lint on the touched files. The merge ran over all 16 real templates from
marioverse.ai (copied read-only): every one merged without error. Five of
them (Meeting, Weekly, Monthly, Yearly, Decision-Record) carry keys like
`"{ date:YYYY-MM-DD }":` from an old conversion; Kore copies those as
written, as Obsidian would. WebKit and the desktop crate build are left to
CI. Not tried in the app against the real vault.

**Next:** on the Mac, `/template` in a new note in marioverse.ai should
list the 16 templates; picking Person should fill `tags`, `up` and the
empty CRM fields.

## Obsidian compatibility report, 2026-10-10

User ask (brainstorm, "Brainstorming prossime funzionalità"): when an
Obsidian vault opens, show what Kore can't render and in which notes.
Mario's vault has 22 community plugins; the ones with syntax worth
reporting are Templater and Admonition, plus Dataview, Excalidraw and the
Mermaid diagram types the editor's renderer refuses. Bases and canvases are
not listed: Kore renders them (PRs #267 and #272).

- [x] Core (`packages/core/src/vault-compat/`): `COMPAT_KINDS` is the one
  list of unsupported kinds (Dataview, Templater, Admonition, unsupported
  Mermaid types, Excalidraw); detection only reports kinds still on it, so
  when Kore learns to render one, deleting its entry is the whole flip
  (canvas was dropped this way once #272 merged). `detectCompatFindings` reads raw markdown (the index keeps plain
  text, which has already lost code-block languages), skipping anything
  quoted inside other code fences. `scanVaultCompat` reads every note
  with eight reads in flight, skips iCloud-evicted notes, and never writes.
- [x] `VaultLayout.obsidian`: true when `.obsidian/daily-notes.json` or
  `app.json` exists. Gates the report.
- [x] Desktop: Settings → Sync & data → Obsidian compatibility (counts per
  kind, hint, expandable clickable note list, Rescan); command "Obsidian
  compatibility report"; the first time an Obsidian vault opens, one scan
  and a toast with "View report" (once per vault root, found or not).
- [x] Browser dev: the dev bridge answers `obsidian_config_read` from
  seeded `.obsidian/*.json`, and `?seed=obsidian` carries an app.json plus
  two notes with plugin syntax.
- Not done: iPhone (mobile Settings is a separate screen), Excalidraw
  files that are not `.excalidraw.md` notes and that no note links to,
  plugins whose syntax isn't known.

**Validation:** core `detect.test.ts` and `vault-layout.test.ts`; desktop
command, dev and settings/command-palette browser suites on Chromium;
typecheck and lint clean. Manual pass on `?seed=obsidian` in Chromium:
toast after open, report lists the seeded Dataview, Templater, Admonition,
gantt notes, clicking one opens it (the gantt block shows the
renderer's error, matching the report). WebKit left to CI. Not run on the
real vault.

## Obsidian Canvas, read-only, 2026-10-10

User ask (brainstorm, Mario 15:38): read-only Canvas. His vault has a few
`.canvas` files (`_system/Vault Map.canvas`, `vault-overview`,
`claudian-architecture`, project canvases) that Kore showed as bare
attachments. Kore now draws them and never writes them.

- [x] Core (`packages/core/src/canvas/`): a lenient JSON Canvas 1.0 parser
  (text, file with `subpath`, link and group nodes; edges with sides, ends,
  colors and labels; malformed or dangling entries skipped) and the edge
  geometry (side anchors, the facing side when an edge names none, cubic
  curves, arrowheads, label midpoint).
- [x] Desktop and iPhone: a `canvas` route and tab (`Canvases` command lists
  every canvas), a board that pans (scroll, drag, arrows) and zooms (pinch,
  ⌘-scroll, `+`/`-`, `0` fits). Text cards render Markdown with live wiki
  links; file cards preview the note (title only below 25% zoom), show
  images, and open canvases and bases in Kore; link cards open on click
  with nothing remote loaded on open. Preset and hex colors tint cards,
  groups and edges. `[[X.canvas]]` links and attachment clicks open the
  canvas.
- [x] `.canvas` is an attachment extension (TS, Rust `graph-paths`, the
  shared fixture).
- Not done: pinch-zoom on iPhone (one-finger pan and the zoom buttons
  work there), editing, `![[X.canvas]]` rendered inline in a note (it stays an
  attachment chip that opens the canvas), group background images.

**Validation:** core `canvas.test.ts` (parser, geometry), desktop browser
`canvas-screen.test.tsx` and a rendered check of the board on Chromium;
route/open-tab/deep-link/command suites; typecheck and lint clean. WebKit
is left to CI. Not tried on the real canvases: next, Mario opens
`_system/Vault Map.canvas` in Kore on the Mac.

## Editable Bases, 2026-10-10

User ask (brainstorm thread, 2026-10-10): make Bases a working surface, not
just a view. Mario's CRM and project dashboards are bases, and changing a
status meant opening the note.

- [x] Core (`packages/core/src/bases/edit.ts`): `baseEditableKey` (plain
  note properties only; `file.*`, `formula.*`, `this.*` and
  `RESERVED_FRONTMATTER_KEYS` stay read-only), `baseCellEdit` (text,
  number, boolean, list; any value holding a wikilink is read-only so a
  text box can never mangle a link), `parseBaseCellInput` (keeps the cell's
  type, empty clears the key) and `baseGroupDropValue` (a lane takes drops
  only for a plain value; the empty lane clears). `runBaseView` now returns
  `editKey` per column, `edit` per cell, `groupEditKey` and per-group
  `dropValue`.
- [x] Desktop and iPhone (`BaseViewContent`, so the Base screen and every
  `![[X.base]]` embed): table cells edit in place (`BaseCellEditor`: click,
  Enter or blur saves, Escape cancels, booleans are checkboxes); board cards
  drag between lanes and write the grouped property. Writes go through
  `useCommitNoteProperty`, the same session-or-disk channel as collection
  cells. The `.base` file is still never written.
- Not done: editing from cards/list layouts, reordering within a lane (Obsidian has no rank to write).

**Validation:** core `run-view.test.ts` (edit keys, read-only links, input
parsing, lane drop values); desktop browser `base-screen.test.tsx` (edit,
Escape, board drop) on Chromium; typecheck and lint clean. WebKit is left to
CI. Not tried on the real vault.

## Obsidian Bases, 2026-10-10

User ask: make Kore a PKM tool worth switching to. Mario's vault runs on
Obsidian Bases: 34 `.base` files (his `Home` dashboard, CRM, projects,
reading lists) and their `![[X.base#View]]` embeds, all invisible in Kore
until now. Kore now reads them as is and never writes them.

- [x] Core (`packages/core/src/bases/`): `.base` YAML parser (global and
  per-view `filters` with `and`/`or`/`not`, `formulas`,
  `properties.*.displayName`, views with `order`, `sort`, `limit`,
  `groupBy`, plugin `groupOrder`), a Pratt parser and evaluator for the
  Bases expression language (`file.*` fields, `hasTag` with nested
  prefixes, `inFolder`, `hasLink`, `hasProperty`, links and backlinks,
  dates and durations, string/number/list methods, `if`, `now`, `today`,
  `date`, `duration`, `filter`/`map` with `value`/`index`), and
  `runBaseView` down to display-ready cells. Rows come from five whole-table
  index reads (`loadBaseRows`), so a 5,000-note vault is one IPC round.
- [x] Desktop and iPhone: a `base` route and tab (`Bases` command lists
  every base), view tabs, table/cards/list/board layouts. Plugin view types
  map to the nearest layout (kanban to board, masonry/gallery to cards) and
  say so. `![[X.base#View]]` renders live inside the note; `[[X.base]]`
  links and attachment clicks open the base instead of a new note.
- [x] `.base` is an attachment extension (TS, Rust `graph-paths`, the
  shared fixture), so it lists, resolves by bare name and stays out of the
  note index.
- Not done: editing a base or its cells from Kore (read-only by design),
  `file.embeds`/`file.properties` and plugin-only functions (they show the
  cell error instead), map/calendar view types (table stand-in).

**Validation:** core `run-view.test.ts` (expressions, dates, filters,
formulas, kanban grouping, broken filters), desktop browser
`base-screen.test.tsx` plus route/open-tab/deep-link/command suites on
Chromium; typecheck and lint clean. A scratchpad run of the evaluator over
copies of all 34 real `.base` files parsed and ran every view without an
error (not committed: it reads vault data). WebKit is left to CI. Next:
Mario opens `Home` in Kore on the Mac.

## Folders shelf in the sidebar, 2026-10-10

User ask: make Kore outstanding for personal knowledge management. Mario's
vault is organized by folder (`Active/Projects/<Project>/…`, `CRM/People`,
`Input/Readwise`, `Knowledge`) and he browses projects by folder in
Obsidian. Kore's principle is association over hierarchy, so this is a
read-only way in, not folder management; whether to keep it is Mario's call
(decision card in the project chat).

- [x] Core: `getFolderTree` / `buildFolderTree` / `hasOwnFolders`
  (`packages/core/src/indexing/folder-tree.ts`) group indexed note paths
  into a tree, folders first, natural sort, with per-folder note counts.
  Built from the index, so hidden folders and Obsidian-excluded files never
  appear.
- [x] Sidebar: a new **Folders** shelf (`sidebar-folders.tsx`), a sortable
  section like Pinned and Types (new `folders` id in `sidebarSections`;
  existing arrangements get it appended at the end). Folders expand per
  session; a note row opens the note, ⌘-click opens it in a split. Only
  expanded folders render. Nothing moves, renames or creates folders.
- [x] Hidden for a Kore-shaped vault whose notes live only in `daily/`,
  `notes/`, `templates/` and `tags/`.
- Not done: revealing the open note in the tree, and any folder editing
  (deliberately out of scope).

**Validation:** core node tests (`folder-tree.test.ts`, settings schema) and
the sidebar browser test on Chromium; typecheck and lint clean. WebKit is
left to CI. Not tried on the real vault on the Mac.

## Hierarchy from `up:`, 2026-10-10

Part of the PKM review ("Kore come strumento PKM"): 2,449 notes in
marioverse.ai carry `up:` pointing at a MOC, and Kore only counted it as a
backlink.

- [x] Core: `getNoteParents`, `getNoteAncestors`, `getNoteChildren`
  (`packages/core/src/indexing/queries-hierarchy.ts`). They join the
  backlinks view with the `up` row of `note_properties` and keep a link
  only when its raw target is one the `up` value names, so `related:` and
  body links never make a parent. No schema or projection change: frontmatter
  links (v21) and properties were already indexed.
- [x] Breadcrumb above the title (`NoteBreadcrumb`, in `NotePane`, so desktop
  and iPhone both get it): first parent at each step, root first, stops at
  a cycle or 32 levels.
- [x] "Child notes (N)" above Incoming backlinks (`NoteChildrenPanel`, desktop
  pane and mobile note screen): by title, first 20 then "Show all".
- [x] The flow-test harness now writes `note_properties` rows too.

**Validation:** new core flow test (breadcrumb, children, `related:` ignored,
cycle); core indexing suite; mobile note screen and route tests on Chromium;
checked on screen in the browser dev build with `?seed=obsidian` (Startup
MOC shows "Product MOC" above its title and 255 child notes). WebKit left to
CI. Not tried on the real vault.

## Obsidian vault profile, 2026-10-10

- [x] Kore reads an adopted vault's `.obsidian/daily-notes.json` and
  `app.json` at open (new `obsidian_config_read` command, fixed file names
  only) and adopts its layout; a vault without them behaves as before.
  Core owns the policy in `packages/core/src/graph/vault-layout.ts`.
- [x] Daily notes follow the vault's folder and moment format
  (`Journal/Daily/DD-MM-YYYY.md` in Mario's vault). `dailyPath`, `isDaily`
  and `dateFromDailyPath` read the layout, so routing, the daily stream,
  capture, meetings and the index agree. The index stamp carries the layout
  fingerprint: adopting it rebuilds once; Kore's default stamp is unchanged.
  Formats with weekday names or two-digit years keep Kore's default.
- [x] Attachments: bare `![[photo.png]]`, partial `![[2024/x.png]]` and
  vault-relative or percent-encoded paths resolve through the vault's
  attachment catalog (new `list_attachments` command), preferring the
  attachment folder. Pasted and imported files land in that folder
  (`asset_upload_commit` / `asset_import` take an optional `dir`).
- [x] New notes land in `newFileFolderPath` (`_inbox`) named after their
  title (`Meeting Notes.md`, collisions `Meeting Notes 2.md`), and the
  title-change rename keeps that shape. The `id:` frontmatter stays: Plan 17
  rename tracking depends on it.
- [x] The `kore` CLI reads the same `daily-notes.json`
  (`apps/cli/src/paths.rs`, `DailyLayout`), so `kore today`, `capture`
  and date arguments hit the vault's own dailies.
- [x] Today's daily starts from the vault's template
  (`_system/templates/Daily-Note`, copied whole with its frontmatter) and
  Obsidian's `{{date:FORMAT}}` / `{{time:FORMAT}}` moment tokens expand.
- [x] Notes matching Obsidian's `userIgnoreFilters` (prefixes and `/regex/`)
  stay out of the vault walk and live watcher events; attachments under
  them still list, so embeds keep rendering
  (`crates/graph-paths/src/obsidian.rs`). A `private: true` note is never
  excluded, so the agent CLIs' privacy fence (built from indexed private
  notes) keeps covering it. A daily format whose literals would leave the
  vault (`[../]YYYY`) is refused whole, in core and in the CLI.
- Not done: bare-name lookups for files added outside Kore after open fall
  back to the attachment folder until the next open.

**Validation:** core node suite, desktop node suite and the desktop browser
suite on Chromium; `cargo test` + `clippy` for `kore-cli` and
`kore-graph-paths`. The desktop crate (`reflect-open`) cannot compile in
the container (no GTK), so its two new commands and the watcher change get
their first build in CI. WebKit is left to CI (it cannot run in the cloud
container). Not tried against the real vault on the Mac.

## Frontmatter tags are membership (supertags slice B) — 2026-10-09

User ask: make Kore able to replace Obsidian for the marioverse vault. The
gap analysis found 3,940 of its ~5,100 notes carry tags only in frontmatter
`tags:` (nested, `type/…`, `domain/…`) against 167 with any body `#tag`, so
Kore's tag sidebar, collections and `tag:` filters saw almost nothing. That
count was the evidence slice B was parked on; this slice ships it as
TDR 0005 Amendment D.

- [x] Read: `frontmatterTagNames` (`packages/core/src/markdown/extract.ts`)
  turns `tags:` into names (flow or block list, or a comma/space-separated
  string; leading `#` tolerated; anything the `#tag` grammar rejects
  skipped). `parseNote` puts them ahead of body hashtags, so everything
  downstream (tag table, collections, filters, tag page, counts) works
  unchanged. `PROJECTION_VERSION` 26 and `PARSED_NOTE_VERSION` 7 rebuild the
  projection on next open; no SQL migration.
- [x] `tags` joins `RESERVED_FRONTMATTER_KEYS` (and the CLI's
  `RESERVED_KEYS`): it is membership, no longer a `note_properties` column.
- [x] Writes: new `addNoteTag` / `removeNoteTag` / `noteHasTag`
  (`packages/core/src/markdown/note-tag.ts`). The Type picker
  (`use-add-note-tag.ts`) and the chat's `set_note_type` accept
  (`use-apply-note-type.ts`) now add to `tags:` instead of appending `#tag`
  to the body; an existing list grows in place, comments kept. Removing a
  type (Type chip X, `set_note_type remove`) clears both sources.
  `set_note_type` asks both sources whether the note is typed; the test that
  pinned the old body-only boundary is flipped.
- [x] CLI: `kore tag` leaves a note that declares the tag in `tags:`
  alone; `kore untag` drops the `tags:` entry (key deleted when empty)
  before its trailing-line removal.
- [x] Docs: TDR 0005 Amendment D, `kore-markdown` and `kore-collections`
  skills, Plan 03 marked superseded on this point.

**Untouched by design:** the editor's `#` autocomplete, the bulk action,
collection "+ New" rows, CSV import and `kore tag` still write the body
hashtag, which stays valid. No hierarchy semantics for nested tags
(`type/book` is one tag, as a body `#type/book` already was). Vault layout
(daily notes, attachments, new-note folder) belongs to the "Profilo vault
Obsidian" thread.

**Validation:** `core-node` project 168 files / 2307 tests and desktop node project 122 files / 996 tests; browser
tests for the five affected files (Type field header and rail, chat note-type
card, `use-add-note-tag`, `use-apply-note-type`) 24/24 on **Chromium only**,
WebKit left to CI (not installable in this container); `cargo test -p
kore-cli` and `cargo clippy -p kore-cli --all-targets -D warnings`
clean; `pnpm check` exit 0.

**Next:** on Mario's Mac, open the vault and check that the tag sidebar and a
`type/…` collection fill from frontmatter after the one-off reprojection.

## AI libraries load on first use, 2026-10-09

- [x] Moved the AI SDK (`ai`) and the four provider packages (`@ai-sdk/*`)
  out of startup. They were statically imported by six call sites through
  `languageModel`, plus `streamText` and friends in the chat, selection
  transform, page/asset description and audio-memo modules. Every runtime
  use now goes through `loadAiSdk()` (`packages/core/src/ai/load-sdk.ts`)
  or an `await import('@ai-sdk/<provider>')` in `languageModel`, which is
  now async and loads only the configured provider. The note tools' `tool()`
  is re-declared locally (`chat/define-tool.ts`, an identity function like
  the SDK's). A provider that fails to load ends a chat or selection stream
  with an `error` event instead of a synchronous throw.
- [x] Added a `no-restricted-imports` rule in `eslint.config.js`: a value
  import of `ai` or `@ai-sdk/*` outside tests fails lint. Type imports and
  `await import()` stay allowed.

**Measured** on a production `vite build`, following the static import
graph from `index.html` plus each platform root chunk: desktop startup JS
4.55 MB to 3.88 MB, iPhone 4.36 MB to 3.68 MB (about 670 KB less each);
the AI packages' share of it went from about 566 KB to zero. Chromium
script time to load the built page at 4x CPU throttle, median of 8 runs,
two rounds: 458/468 ms before, 408/390 ms after. These are browser numbers;
the Tauri webview (WebKit) was not measured here.

**Validation:** `pnpm typecheck` and `pnpm lint` passed; core 2,311 tests
and desktop 3,047 tests passed on Chromium. WebKit runs in CI only.

**Next:** The first AI action after launch now pays the SDK download and
parse once (local file, no network). Check on the Mac that the first chat
reply and the first selection transform start without a visible pause.

## Connectors: Readwise and Granola sync, 2026-10-09

- [x] Added a connector library in `packages/core/src/connectors/`: a
  `Connector` is a read-only source that yields markdown notes keyed by a
  source id; the shared engine (`sync.ts`) places them under a per-connector
  folder with Obsidian-style filenames (spaces kept), finds a note again by
  its frontmatter id through `note_properties` and then by reading the file
  at its natural path, and never writes over a file it did not create.
  Connectors only add: Readwise appends highlights whose
  `readwise.io/open/<id>` link the note lacks; Granola writes a meeting once.
- [x] Readwise uses the export API (`Token` auth, `updatedAfter`,
  `pageCursor`); Granola uses the public API with a personal `grn_` key
  (`/v1/notes`, `created_after`, cursor pages, detail fetch only for unknown
  meetings, 250 ms spacing for the 5 req/s limit). Both go through
  `providerFetch`, so they work on desktop and iPhone.
- [x] Per-device settings (`settings.connectors`: enabled, folder,
  lastSyncedAt, importFrom); tokens in the keychain as `connector:<id>`.
  Connecting verifies the token first. "Import past items" is off by
  default: the floor is the connect time, so history the Obsidian plugins
  already wrote is not duplicated.
- [x] Sync runs in the main window on launch, every 15 minutes, on focus and
  on iOS resume, plus "Sync now". Desktop: Settings → Sync & data →
  Connectors. iPhone: Settings → Connectors.

**Validation:** connector, engine and settings tests (core, node); the
Connectors section and all mobile tests on Chromium. WebKit was left to CI
(not runnable in this container). Neither API was called live: the Granola
response fields come from its public docs and are parsed leniently.

**Next:** Mario connects both on his Mac with real tokens and checks the
first notes. Open questions: whether to import Granola transcripts, and
which folders match his vault (the defaults are `Readwise/` and `Granola/`).

## Chat and Inbox debugging, 2026-09-28

- [x] Reproduced the installed 0.74.1 Claude chat hang: A mid-run message
  was absorbed into the active turn, which emitted one final result. Kore
  expected an extra result, kept stdin open, and never settled the turn.
  Claude now uses the existing same-turn result mode; output still drains
  until process exit. The absorbed-result regression failed before the fix;
  the queued-follow-up test also preserves its output and history.
- [x] Kept the waiting indicator visible after steering before any answer
  arrives. The screen regression failed before the predicate correction.
  A focused long-reply WebKit layout probe passed without scroller changes.
- [x] Formatted assistant markdown during streaming as well as after
  completion. The existing read-only preview reuses unchanged blocks;
  growing text is deferred behind urgent input and final text flushes
  immediately. Real-renderer WebKit coverage verifies bold text, list rows,
  hidden delimiters and clickable wiki links before completion. The screen
  and real-renderer regressions failed on the former plain-text branch.
- [x] Removed unrelated index-update refetches of unchanged Inbox card
  previews. Cache identity includes graph root, generation, path and mtime;
  changed notes and reopened graphs still reload. Bounded previews to 1,400
  characters even when a paragraph has no nearby block boundary. Both
  defects and the graph-reopen boundary were verified with failing tests
  before their fixes, then passing Chromium and WebKit checks.

**Validation:** `pnpm check` and `pnpm build` passed; 101 focused tests in
eight files passed (desktop browser tests on WebKit). Independent diff
review found no actionable defect. Existing max-lines, Vite configuration
and bundle-size warnings remain. No new dependencies or native code changes.
The live-markdown follow-up passed 32 focused WebKit tests, a rendered
visual check, typecheck and lint on the changed files. Final `pnpm check` and
`pnpm build` passed again before publication.

**Next:** Verify the fixes in a native build and measure the reported slow
interaction. The live graph contained about 25 KB across 54 note/daily files;
three previews exceeded the old budget. Those costs do not establish the
cause of every perceived slowdown. CLI tool activity is still omitted from
the transcript, so long tool runs show only the waiting indicator. Native QA
used the installed 0.74.1 build; no new real provider request or installed-app
replacement was made. Push, merge and the desktop bump were subsequently
authorized; that publication does not establish a fix for the editor lag.

### Editor lag investigation

- Traced the editor, save session and exact Meowdown release (core 0.74.1,
  react 0.73.1; upstream commit `7fd9427`). Ordinary typing does not rebuild
  the editor extensions or re-render the whole note pane. Saves are debounced
  by 800 ms; index query invalidation is throttled to 3 seconds. Full-document
  serialization and changed-paragraph parsing run synchronously per edit.
- A temporary WebKit browser probe used synthetic notes, a focused real
  `NoteEditor`, block handles and spellcheck enabled, and 40 insertion
  transactions per case (first 10 excluded). Median synchronous edit cost:
  4.7K characters / 50 paragraphs: 1 ms; 47.5K / 500 paragraphs: 2 ms;
  46.5K / one paragraph with inline formatting: 84 ms (p95 87 ms).
  Disabling the serialization callback left the last case at 82 ms;
  standalone serialization was at most 1 ms. Additional one-paragraph probes:
  5.1K formatted characters: 7 ms (p95 9 ms); 20K: 30 ms (p95 45 ms);
  48.5K plain characters: 34 ms (p95 36 ms). Long paragraphs reproduce a
  bottleneck in the editor path, not the save callback. These are development
  WebKit transaction measurements, not native key-to-paint latency or a
  demonstrated recent regression. The diagnostic probe was removed.
- The live graph's largest note was 5,154 characters and largest blank-line
  segment 3,373; it does not match the large-paragraph stress case. The Mac
  also showed about 15.5 GB of used swap before the probe, active swap I/O
  (about 66 MB read / 84 MB written over 4 seconds), and a VM briefly above
  300% CPU. System contention is a plausible contributor, not an established
  cause. No unrelated processes were stopped or settings changed.

**Editor status:** No speculative editor code change. The reported native lag
still needs reproduction in the affected note/interaction; the isolated
measurements do not establish its cause. All 103 existing editor/session tests
passed (editor browser tests on WebKit). No application code changed for this
editor investigation.

**Native Computer follow-up:** Exercised the installed app through its UI in
the new `QA Editor 28 settembre` note. Typing, exact text selection, word
replacement and undo succeeded when each input was observed before the next
command. The 24 synthetic paragraphs and corrected line remained after
switching to the existing Alpha fixture and reopening the test note. Keyboard
navigation moved the viewport back to the beginning. Mouse-scroll automation
repeatedly returned `noWindowsAvailable` despite successful screenshots and
keyboard input; clipboard calls timed out even though pasted text appeared.
An initial immediate undo overlapped pending automated typing, so that result
is not an editor defect. No reliable native latency measurement or editor
freeze was established. The native chat still visibly showed raw Markdown
and an active Stop button, consistent with the fixes not being installed.
The clearly named synthetic QA note was retained; personal notes were not edited.

## CI and branch protection, 2026-09-25

- [x] CI on `master` no longer cancels superseded runs (only PR runs are
  cancelled), so every master commit gets a result.
- [x] The Release PR is opened with GITHUB_TOKEN, which starts no workflows:
  its `pull_request` CI run had zero jobs and failed (0.73.0, 0.74.0).
  `release-please.yml` now dispatches `ci.yml` on the Release PR branch after
  release-please creates or updates it. First version (#249) failed on the
  run where no Release PR changed (`fromJSON('')` in step env, which is
  evaluated before `if`); fixed by parsing the JSON in the script.
- [x] #250: when no Release PR changed the dispatch step skips and the Release
  PR workflow stays green (verified on the #250 merge).
- [x] `master` protected (ruleset "Protect main"): no direct push, force-push
  or deletion; every change through a PR with `all-green`. The old inert
  "Ruleset 1" (no target branch) was removed.
- [ ] Not yet seen live: the dispatched run reporting `all-green` on a Release
  PR. It happens on the next `feat`/`fix` merge. Manual fallback in AGENTS.md
  ("Cutting a Kore release").

## Performance pass 2: release build and SQLite writer, 2026-09-25

Follow-up to the audit of speed, footprint and bug surface. Simplest levers
first, one commit each.

- [x] Workspace `[profile.release]`: `codegen-units = 1`, `lto = "fat"`.
  `panic` stays `unwind` (a panicking command must not abort the app); no
  `strip = "symbols"` (it would remove the line tables the iOS build turns on
  for the dSYM; otherwise Cargo already strips debug info). `reflect` CLI release binary
  6,468,528 → 5,528,064 bytes (-14.5%); desktop `reflect-open` release
  66,613,440 → 53,940,960 bytes (-19%), links with ONNX Runtime under fat
  LTO. Release compile of the desktop crate: ~5 min locally.
- [x] Index writer `PRAGMA synchronous=NORMAL` (WAL pairing: no per-commit
  fsync; power loss may drop the last commits, never corrupts).
  `mmap_size` rejected (the index can sit on iCloud; SIGBUS risk),
  `cache_size` rejected (memory without a measured need).
- [x] Read-bridge statement cache: tried and reverted. `run_query` installs
  its authorizer around each prepare, and `sqlite3_set_authorizer` expires
  every prepared statement, so the cache re-parsed anyway. A permanent
  authorizer denies FTS5's internal `PRAGMA data_version` and breaks search.
  Allowing that PRAGMA to save an unmeasured parse was not worth a special
  case in the security policy. Found by an independent review.
- [x] Read bridge parses each query once. The authorizer now stays installed
  on the read connection (`query::open_read_connection`) instead of being
  toggled per query, which had SQLite re-prepare every read. The one PRAGMA it
  allows is reading `data_version`, which FTS5 issues internally for `MATCH`
  (a change counter; sets nothing). Measured with SQLite's re-prepare counter
  on a read-only index: 1 per query before, 0 after. No statement cache.
  It also closes a pre-existing leak: table-valued pragmas prepare their
  PRAGMA when stepped, which ran with no authorizer, so
  `SELECT file FROM pragma_database_list()` returned the index path (reproduced
  against the old pattern). Now denied; the test pins it. A second
  independent review found no blocker.
- [x] `release-dmg.yml` build job: `timeout-minutes: 120`, like
  `release.yml` and `testflight.yml`, since fat LTO slows the release link.

**Validation:** `cargo fmt --check` clean; `cargo clippy -D warnings` on
`reflect-open`, `kore-index-schema`, `kore-cli` clean; after the revert
`reflect-open` `db::` tests 69/69 (the open test now asserts `synchronous = 1`),
`kore-index-schema` 2/2, `kore-cli` 145/145. **Not run locally:** the
iOS `cargo check` fails in Tauri's Swift build script on this machine (the
macOS 27 SDK lacks `CoreServices/CSIdentityBase.h`), before any Kore code
compiles; the changes are platform-neutral Rust and CI runs that check. No
runtime benchmark of the fsync gain was taken. Read-bridge follow-up:
`db::` 69/69 (the ATTACH/PRAGMA test now runs on a real read connection and
covers an FTS `MATCH` plus a later writer commit), clippy clean,
`release-please-workflow` test 7/7.

- [x] Meowdown upgraded: core 0.65.6 → 0.74.1, react → 0.73.1, markdown →
  0.72.0, carrying the dynamic editor setup (#564). The two patches are
  regenerated from PR #612 (the rebase of #546), whose base is exactly the
  commit that published these versions; see `patches/README.md`. Upstream's
  `CodeBlockView` (#548) cannot replace them: the default code-block view is
  not exported. Knock-on changes: React 19.3 (a Meowdown peer),
  `@prosekit/core` 0.13.3 and `@prosekit/pm` 0.1.20 so one copy of
  prosemirror-model/transform/view is installed (two copies broke list,
  table and block-menu commands), and the slash-menu section CSS matches Heading rows by
  prefix, since those rows now carry search keywords (`Heading 1 h1`), the
  same way it already matched `Text`. Meowdown 0.73 also requires
  `@base-ui/react` ^1.8.0: Kore moved from 1.7.0 and its #5645 backport
  patch applied unchanged, so one patched copy serves both.
  Measured on `?seed=large` with Vite dev servers (dev React), scrolling 30
  steps through past days in headless Chromium, 10 runs each, medians: JS
  time 970 → 877 ms (-10%); total task time (~2.6 s) and the longest task
  (~75 ms) unchanged. Smaller than the ~20% expected from the earlier
  profile.

- [x] Flaky test fixed: `similar-notes-section` "shows an existing heading
  and snippet" failed in full Chromium runs because rows also reveal on
  mouseenter and the pointer stays where the previous test left it.
  Reproduced by rendering the rows under the pointer; the test now parks the
  pointer with the shared `unhover` helper, which loads the `page.locate`
  extension it needs by itself.

**Validation (Meowdown + Base UI):** frozen install; `tsc -b --force` clean;
node projects 3294/3294 (incl. core-browser); browser project on WebKit 2036
passed + 2 skipped; on Chromium 2037/2038, the one failure being the flaky
Similar notes test above (6/6 on both engines after the fix). An earlier
WebKit run failed `collection-fence-guard` "jumps over the fence" once; it
passed alone on the branch and on master (see the fix below). `pnpm check` exit 0 (pre-existing
max-lines warnings only), `pnpm build` ok. Not checked: the native app and
iOS.

- [x] Code review fixes: built-in slash rows match their full `value`, so a
  template titled "Heading 1 ..." no longer takes their badges and
  sections; Type rows (labeled "Type: #tag" since #244, "Supertag:" before)
  got their `#` icon and "Types" header back, verified in a rendered
  headless check; React type packages follow React 19.3.
- [x] Local logs: `logs.rs` installs the tracing subscriber from a small
  internal plugin (stderr plus a daily `tracing-appender` file in the OS log
  folder, 7 days kept); webview `console.warn`/`console.error`, uncaught
  errors and unhandled rejections reach it through the async `log_webview`
  command, tagged with the window; Help > Show logs opens the folder
  (hidden on mobile). Lines may name note files and URLs, never bodies,
  chat text or keys. Verified in Kore Dev (`pnpm tauri:dev`): the file
  appeared under `~/Library/Logs/app.lore.desktop.dev/` with the Rust
  startup lines, and a webview warning plus an unhandled rejection landed
  in it; WebKit's `stack` omits the message, so errors log name + message
  + stack. `Cargo.lock` gains only `tracing-appender` and `symlink`.
- [x] Console allowlist 16 → 2 entries (ResizeObserver artifact, the
  index's one-time rebuild notice). A shared `@/test-utils/act` (every act
  awaited) removed React's act-environment warning from 128 tests; tests
  that enable the native shell pin the window role; IPC fakes answer
  valid responses; intentional failure paths assert their log. The
  testing guide records the rules.
- [x] `collection-fence-guard` WebKit flake: under suite load the arrow key
  arrived before focus reached the editor (caret left at its start, 7);
  the tests now wait for editor focus.
- Reviewed and left as is: the two production `expect()`s the audit named
  (`capture.rs` serializes a static JSON of strings; `icloud/sweep.rs` takes
  the max of a sequence that always contains `current`).

**Validation (review, logs, allowlist):** `pnpm check` exit 0; `cargo fmt`
clean and workspace clippy 0 warnings; Chromium browser project 2041/2041
twice in a row with the 2-entry allowlist; WebKit 2039 passed + 2 skipped
after the fence-guard fix; node projects 3297/3297; the
logging tests (Rust 1, command 3, forwarding 3 on both engines).

**Next:** open the PR. Later, if needed: paginate `listNotes`/`getGraphMap`
for very large vaults, and a native-shell E2E for file I/O, watcher,
keychain and iCloud.

**Doc drift (fixed):** AGENTS.md pointed Meowdown at `~/repos/meowdown`,
which did not exist; it now names the upstream repository instead.

## Performance pass: daily scroll, typing, tag pages — 2026-09-24

User report: editor and platform feel slower. Measured over a 3,384-note dev
vault (`?seed=large`, `src/dev/seed-large-graph.ts`) with production
bundles in headless Chromium and WebKit, and v0.50 / v0.60 / v0.67 / v0.70
/ master compared on the same scenarios: **no regression** between v0.50 and
master on scrolling, caret moves, typing, note open or palette. The costs are
long-standing, so this pass removes the largest ones Kore owns.

- [x] Scroll veil: no backdrop blur (fade kept). WebKit at 2x: scrolling in
  a 400-block daily 39.7 → 48.7 fps, across past days 37.5 → 46.1 fps (three
  runs each). Chromium is unaffected. `:has()` and the #225 focus rules
  measured as noise.
- [x] Task membership (`countOpenTasksForNotes`, `getOpenTasksForNote`):
  the link-inside-task-line check is bounded in SQL (UTF-8 length ≥ UTF-16,
  so a superset), exact check still in TS. 900 `#person` rows: 66,329 →
  2,487 rows, the tag page's first rows 600 → 318 ms, longest frame
  390 → 100 ms.
- [x] Note pane no longer re-renders per keystroke (embeds reach state only
  when they change): 11 → 2 pane renders per 10 keys; WebKit typing p95
  37 → 26 ms.

**Validation:** core `note-tasks-flow` 5/5 (node 22.22.2; node 22.14 lacks
FTS5 in `node:sqlite`), `body-embeds` 2/2, eight pane/stream/veil/tasks
browser files 45/45 on Chromium and WebKit, `pnpm check` exit 0. Linux
headless WebKit is not macOS WKWebView: the veil gain is proven there, not on
a Mac.

**Next:** the biggest remaining cost is Meowdown's editor mount (~45
ProseMirror reconfigurations and 3 full redraws per editor, ~40% of the JS
when scrolling into past days). Meowdown #564 removes about half of it (the
~20 `EditorExtensions` registrations and two of the redraws; ProseKit's
web-component registrations remain). Kore can take it once PR #546
(`renderCodeBlock`) lands and Kore upgrades.

## Note editing reliability and similar-note previews — 2026-09-22

The consolidation cycle protects property edits and makes tagged-line conversion
act on the clicked line. Similar notes now reveal their existing retrieval
heading and passage on keyboard focus or hover.

- [x] Serialize frontmatter commits per graph generation and note, including
  unopened notes. Generation-gated reads and writes preserve unrelated content;
  a newly opened editor causes a visible retry error instead of a stale disk
  write. Failed writes do not poison the queue. This is in-process protection,
  not a cross-process or external-sync lock.
- [x] Reject invalid ratings with a visible 1–5 integer validation message.
  Enter and outside press preserve the stored value; Escape cancels and an
  explicitly empty input still clears it.
- [x] Focus short Select/Status menus so arrows and Enter work without a search
  input; Escape restores focus to the trigger.
- [x] Append asynchronously created relations to the latest selection without
  restoring removed links or toggling an already selected target off.
- [x] Map a clicked tag to its Markdown line through an undispatched editor
  transaction. Conversion uses that exact line, including duplicate text, and
  declines if the source has changed. If it changes after note creation, the
  new note can remain unlinked; the updated source is preserved.
- [x] Reveal the existing Similar notes heading/snippet on demand, with an
  accessible description. Retrieval, caching, ranking and provider calls stay
  unchanged.

**Validation:** 98 focused tests across six files pass in Chromium and WebKit.
The WebKit run exposed a test sending keys before focus transfer; the test now
waits for the actual command root to be focused, and its 24-test property suite
passes in both engines. The persistence
regression rereads a real temporary file after overlapping property commits;
IPC is mocked, so this does not prove native restart/sync behavior. Manual
Chromium replay confirmed rating 4 survives invalid 6 and 2.5 (Enter/outside
press), keyboard selection and focus return, and conversion of the second
`#idea` line with the first unchanged. The Similar notes component screenshot
was reviewed with a focused row showing its heading and passage. `pnpm check`
(typecheck, formatting and lint) and `pnpm build` (desktop and extension) pass.

**Native limitation:** `pnpm tauri:dev` compiled and launched the development
binary, but the UI controller could not select that unbundled app. Native
interaction, restart persistence, iPhone, external sync and live AI providers
were not certified by this cycle.

**Next:** Review this consolidation PR. Full-block extraction remains a separate
product decision: define what stays in the source and the two-file Undo contract
before implementation. No release/version bump is part of this cycle.

## Chat can say what a note is — 2026-09-22

Slice C of the note-type work, and the third AI-app-control writer after the
tag icon and the tag schema: the chat model could read tags (`list_tags`,
`list_collection`) and configure them, but it could not put one *on* a note —
asked to "make this a book" it had only `edit_note`, which means writing a
hashtag into the user's prose. `set_note_type` is the gesture the Type field
gained in the slice above, exposed as a proposal.

- [x] Tool (`packages/core/src/ai/chat/tag-tools.ts`, contract in
  `tools-io.ts`): `set_note_type(path, tag, remove?)` validates and returns a
  proposal, never a write. It refuses without "Allow edits", on a tag the tag
  grammar cannot produce, on a note that does not exist, on a `private: true`
  note (read live, before anything about the note reaches the model), on a tag
  the note already carries, and on a removal of one it does not. The
  membership question is asked of the **body** — the same thing the indexer
  scans and the accept's `appendBodyTag`/`removeBodyTag` will ask again — so a
  note with `tags:` in its frontmatter is not treated as already typed. That
  is slice B's boundary, and there is a test pinning it.
- [x] Accept (`apps/desktop/src/hooks/use-apply-note-type.ts`): the Type
  field's own write, reached through `commitNoteBodyTransform`, so a note
  typed from chat is byte-identical to one typed from the picker, stamps
  included. It re-reads the note on the channel the write goes through
  (live session first): a `private: true` typed since the proposal refuses,
  and membership that already moved the proposed way refuses as stale rather
  than silently doing nothing. Unsetting a type stamps nothing.
- [x] UI (`chat-note-type-card.tsx`) rides the shared `ChatProposalCard`
  shell, so Enter accepts and Backspace rejects like every other proposal; a
  pending call or a refusal stays a compact chip, since there is nothing to
  accept. The decision persists with the turn (`store.ts`, `transcript.ts`),
  so a restored conversation shows what happened instead of re-offering it.

**No Rust in this slice**, and no new write path: the capability is the one
slice A added.

**Untouched by design:** frontmatter membership (slice B, the decision
TDR 0005 left open) and the editor's `#` autocomplete. The tool proposes one
tag per call, on purpose — a card the user reads in one line.

**Validation:** core `tools` 70/70 (5 new) and `transcript` 20/20 (1 new);
the whole node side 3287/3287 and the whole browser project 2033/2033, the
8 new cases among them (`chat-note-type-card` 4/4 covering both directions,
the refusal chip and a failed accept; `use-apply-note-type` 4/4 covering the
stamped write, the removal, staleness and privacy) — **Chromium only**: this
container ships no WebKit and Playwright cannot download one, so the second
engine CI requires is unverified here and runs on the PR.
`pnpm check` exit 0. Not exercised: a live model actually calling the tool
(the dev harness's demo model streams text only).

**Next:** merge, then ask the chat to type a real note and watch the tag
page's collection pick up the row. Slice B stays parked until the
`tags:`-in-frontmatter count on the vault is known.

## The note's type is a field, not something you type — 2026-09-22

User ask ("forse dovremmo far selezionare il tipo di nota senza far fare il
Tag ovunque nella nota"): until now the only way to give a note a type was to
write `#tag` into its prose. Every one of the six write paths (editor `#`
autocomplete, bulk tag, collection "+ New", CSV import, the daily line
gesture, `reflect tag`) went through `appendBodyTag`, and the Type field that
already sat above the body could only *show* and *remove*. Slice A of the
analysis in [tag-membership-note-type.md](tag-membership-note-type.md); the
storage half (frontmatter as a second membership source) is untouched and
stays a separate decision.

- [x] Core read (`packages/core/src/indexing/collections.ts`):
  `listTagsOnNote` left-joins a note's `tags` rows against `tag_types`, so
  every carried tag comes back with its schema when one exists and
  `type: null` when it does not. `listNoteTagTypes` is unchanged for the
  property union; `useNoteTypedProperties` now derives that union from the
  one new read instead of issuing a second query.
- [x] Core write helper (`tags/timestamps.ts`): `missingCreatedStamps`
  returns the `created` keys a note does not already carry. Hand-editing
  `#tag` into markdown still stamps nothing — there is no gesture to hang it
  on — but an explicit "this note is a #book" means the same as birthing the
  row, which is already what `reflect tag` does (`missing_stamps` in
  `apps/cli/src/commands/tag.rs`). A key the note already stores is never
  moved.
- [x] Desktop: `useAddNoteTag` mirrors `useRemoveNoteTag` and lands the tag
  **and** its stamps in one `commitNoteBodyTransform`, so a half-applied
  membership is impossible; `NoteTypePicker` offers schema-bearing tags first
  ("Types"), then every other tag ranked by `suggestTags`, then the typed
  query itself, since a Kore tag exists because a note carries it.
- [x] The Type row now lists **every** tag, not only schema-bearing ones, and
  the properties header renders on any ordinary note (dailies were already
  excluded by `note-pane.tsx`; templates are excluded here) so the empty row
  is always one click from the title. Widening the row also closes a live
  hole: the editor collapses a leading or trailing tag-only paragraph
  whenever the header renders, so before this a note with `status: active`
  and a trailing `#idea` hid that tag with nothing left to show it. Bare, the
  section drops its bottom rule rather than drawing a divider under every
  title.

**No Rust in this slice.** The capability — a generation-gated body rewrite —
already exists; what is new is entirely which gesture writes it. The CLI's
own `append_body_tag` mirror is untouched.

**Untouched by design:** frontmatter membership (slice B, the decision
TDR 0005 left open), a `set_note_type` chat tool (slice C), the editor's `#`
autocomplete, and the tag-definition side of the schema dialog.

**Validation:** core `collections` + `timestamps` 20/20 on node (4 new);
browser `note-properties-header` 9/9 (4 new, covering the empty row, the
template exclusion, the untyped chip and two picker paths),
`use-add-note-tag` 4/4, `note-properties-section` 3/3, and every desktop
browser suite 1448/1448 — **Chromium only**: this container
ships no WebKit and Playwright cannot download one, so the second engine CI
requires is unverified here and runs on the PR. Node 3272/3272 (the one
`graph-layout` timeout was this container running two vitest projects at
once; it passes alone). `pnpm check` exit 0. Not exercised: a rendered pass over the empty Type row in the real editor, where
the properties slot is measured against the live H1.

**Next:** merge, then set a type from the picker on a real note and watch the
tag page's collection pick up the row. Slice B stays parked until the
`tags:`-in-frontmatter count on the vault is known.

## Chat can edit a supertag's schema — 2026-09-21

Slice 2 of the AI-app-control map: after the icon (slice 1), what a tag
*tracks*. The chat model proposes the tag's whole property list and the user
accepts it from the keyboard, the same propose-then-review gesture as a note
patch.

- [x] Rename migration extracted out of `TagConfigDialog` into
  `apps/desktop/src/lib/tags/schema-renames.ts`: `planPropertyRenames`
  (which renames actually touch stored values) and `migratePropertyRenames`
  (move each note's value through `commitNoteFrontmatter`). `PendingRename`
  moved there from `tag-config-drafts.ts`; the dialog's `save` /
  `performSave` now call the pair instead of carrying their own copy.
- [x] Tool (`packages/core/src/ai/chat/tag-tools.ts`, wire contract in
  `tools-io.ts`): `set_tag_schema` takes the tag's **whole** schema in
  column order — a property left out is a removal — plus a per-property
  `replaces` naming the key it renames. Propose-only: it validates (name +
  key via `isPropertyKey`, a key derived from the name when absent,
  duplicate keys, a `replaces` the live schema does not have), reads the
  live definition (private → refusal, a regular note at `tags/<tag>.md` →
  refusal, identical schema → refusal), and returns
  `{ properties, previousProperties, renames }`. `resolveTagSchema` is the
  pure resolver. Rollup / reverse / formula are **carried over by key and
  type from the definition, never authored** — their config is the user's,
  and a guessed one is worse than none.
- [x] Desktop: `ChatTagSchemaCard` renders the proposal as a property diff
  (`lib/tags/schema-diff.ts`: added / removed / changed / same, a rename
  being one changed row rather than a removal beside an addition) inside the
  shared `ChatProposalCard` shell. `useApplyTagSchema` writes through
  `saveTagType` — the Configure-tag dialog's own writer, so icon and
  template survive — after re-checking private / unmarked / stale, then
  migrates the renames. Schema first, values second: a migration that dies
  partway leaves values under a key the user can still see.
- [x] Persistence and prompt: `setTagSchema` added to the tool call/result
  unions, to the `chat_messages.parts` zod schema (reusing
  `tagPropertySchema`, no DB schema change) and to `settleNoteEdit`, which
  now settles three proposal kinds. The edit-contract prompt line tells the
  model to read the current schema first and resend everything it keeps.

**No Rust in this slice by design.** The layering rule puts capabilities in
Rust and policy in TypeScript, and the capability this needs — a
generation-gated frontmatter write — already exists (`createNoteIfAbsent` /
`commitNoteFrontmatter`). What is new is entirely policy: what a chat model
may propose, what it may never author, and what is re-checked at accept
time. Adding a Rust command would have put a product rule behind the
primitive.

**Untouched by design:** rollup / reverse / formula *configuration* from
chat (the user sets those up on the tag's page), a tag's bound template, tag
creation and deletion, the CLI engines' skill (slice 7), any settings- or
Rust-backed surface.

**Validation:** core `tools` 65/65 (9 new `set_tag_schema` cases), `store`
(round-trip with renames and decision), `transcript` (third proposal kind),
`system-prompt`; core `ai/chat` + `tags` 262/262 on node. Browser:
`chat-tag-schema-card` 4/4, `use-apply-tag-schema` 4/4, `schema-diff` 4/4,
`schema-renames` 3/3, and the wider chat + tags suites 93/93 — **Chromium
only**: this container ships no WebKit and Playwright cannot download one,
so the second engine CI requires is unverified here and runs on the PR.
`pnpm check` exit 0 (the first run of it reported a stale exit 0 against a
cached `tsc -b`; CI's lint job caught the formatting, and re-running it
clean surfaced a bad `valueType` in a new test and four `\u2019` escapes
eslint refuses — all fixed in the second commit). Not exercised: a live provider turn calling
`set_tag_schema` (the dev harness's demo model streams text only), and no
rendered check of the card. The live check needs a **BYOK** model, same as
the tag icon: `set_tag_schema` is one of the four tag tools `buildTagTools`
registers on the BYOK path (`packages/core/src/ai/chat/tools.ts`), so a CLI
engine edits the vault itself and shows the post-hoc Changes card instead.

**Next:** merge, bump, then in Kore Brain ask "add a Read on date to #book"
and accept from the keyboard; watch the tag's collection grow the column.
Then slice 3 of the AI-app-control map.

## The chat AI sees the icon set and proposes tag icons — 2026-09-15

User ask ("dall'AI dobbiamo poter modificare tutto dell'app, come anche le
icone"): in chat the model guessed icon names (`building-2`, `gavel`)
because it could not see the app's icons, so the edits did nothing. Slice 1
of the AI-app-control map (gap map in the project store,
`docs/ai-app-control.md`): tags' appearance, with the model able to *see*
valid values.

- [x] Icon catalog generated into core: `TAG_SYMBOL_ICON_GROUPS` in
  `apps/desktop/scripts/icon-manifest.mjs` (the old `// Group` comments
  became keys, stored names unchanged) → `generate-icons.mjs` now also
  writes `packages/core/src/tags/tag-symbol-catalog.gen.ts` (217 names, a
  hint per glyph from group + Solar words). `resolveTagIconInput` accepts a
  catalog name (bare or `icon:`-prefixed) or one emoji and refuses anything
  else; a desktop test pins the catalog to the picker's `TAG_SYMBOL_ICONS`.
- [x] Tools (`packages/core/src/ai/chat/tag-tools.ts`, registered in
  `tools.ts`): `list_tags` (facets + typed definitions: count, icon, schema
  size), `list_tag_icons` (the catalog), `set_tag_icon` (propose-only:
  validates the name, reads the live definition — private → refusal, a
  regular note at `tags/<tag>.md` → refusal, unchanged → refusal — returns
  `{ tag, path, icon, previousIcon }`). Prompt line added under the edit
  contract; `NoteToolResult.setTagIcon` carries a `decision`, persisted
  through the same parts JSON (`settleNoteEdit` settles both proposals).
- [x] Desktop: `ChatProposalCard` is the shell extracted from the note
  patch card (focus, Enter/Backspace, decision binding); `ChatTagIconCard`
  shows current → proposed glyph and accepts through `useApplyTagIcon` →
  `saveTagType` (the Configure-tag writer), re-checking private / unmarked /
  stale icon. Chips for the two listings.

**Untouched by design:** supertag schema edits from chat (slice 2, shipped
since — see the top section), a tag *color* (does not exist in the UI; graph
hue is a name hash), the CLI engines' skill (they still cannot see the names
— slice 7), any settings- or Rust-backed surface.

**Validation:** core `tools` (+5), `tag-icon-catalog` 3/3, `transcript`,
`store`, `system-prompt`, `stream-chat` green (node); browser
`chat-tag-icon-card` 3/3, `use-apply-tag-icon` 2/2, catalog lockstep 1/1,
`chat-note-patch-card` 5/5, `chat-screen` (new flow test) on Chromium and
WebKit; wider chat + tags suites 116/116 on Chromium; `pnpm check` exit 0.
Not exercised: a live provider turn calling `set_tag_icon` (the dev
harness's demo model streams text only). The live check needs a **BYOK**
model: the tag tools are registered on the BYOK tool path
(`packages/core/src/ai/chat/tools.ts`), so a CLI engine (Claude Code /
Codex / Cursor) edits the vault itself and shows the post-hoc Changes card
instead, which never reaches this code.

**Next:** merge, bump, then in Kore Brain ask "give #company a buildings
icon" and accept from the keyboard; watch the sidebar row change. Slice 2
(`set_tag_schema`) is done — see the top section.

## Reviewable patches in chat — 2026-09-15

The vault-agent gesture the feature list put first: the BYOK chat proposes
a note edit as a diff and the user accepts or rejects it from the keyboard.

- [x] `edit_note` tool beside `set_note_property` (`packages/core/src/ai/chat/tools.ts`):
  path + exact body passage (`oldText`, empty = append) + `newText`. Validates
  against the live note — edits allowed, not private (live frontmatter, the
  refusal carries no content), passage found exactly once, non-empty change —
  and returns the hunk as a proposal. It never writes. `applyNoteEdit`
  (`note-edit.ts`) is the pure helper the tool and the desktop accept path
  share; frontmatter is out of reach (the model only ever saw the body).
- [x] The proposal is an `editNote` tool result carrying the user's decision
  (`pending` / `accepted` / `rejected`), persisted with the turn through the
  existing `chat_messages.parts` JSON (zod-validated on load, no schema change).
  The system prompt explains the propose-then-review contract only when edits
  are allowed.
- [x] `ChatNotePatchCard`: note title, line diff (the history dialog's
  rendering), Accept / Reject. Accept re-validates and lands through
  `commitNoteBodyTransform` (open note updates in place, unsaved edits intact;
  stale passage, deleted note, or a note turned private → refusal, nothing
  written; applies to one note chain, so two accepts keep both hunks). The
  first pending card takes focus when its reply settles; Enter accepts,
  Backspace rejects, focus then moves to the next pending card or the
  composer. Decisions only once the turn is done; the card binds its recorder
  (`bindNoteEditDecision`) before the write, so a conversation switch
  mid-write still lands the decision in the right row.

**Untouched by design:** CLI engines (Claude Code / Codex / Cursor) and their
post-hoc `ChatChangesCard` ledger; the editor's selection AI menu; note
creation from the tool; multi-note patches.

**Validation:** core `note-edit` 6/6, `tools` (edit_note 4 new), `transcript`,
`store` (round-trip with decision), `system-prompt` — node suites green;
browser `chat-note-patch-card` 5/5, `use-apply-note-edit` 3/3 (serialized
accepts, stale / deleted / private refusals), `chat-provider` (bound
decisions recorded after New chat), `chat-tool-chip`, `chat-screen` on
Chromium, the touched suites on WebKit; `pnpm check` exit 0; one rendered
check of the focused card; four Bugbot rounds on PR #220 addressed. Not
exercised: a live provider run that actually calls `edit_note` (the dev
harness's demo model streams text only). Same BYOK-only caveat as the tag
icon slice above: on a CLI engine this tool is not in play at all.

**Next:** merge, bump, then in Kore Brain on Edit mode ask for a change to a
daily note and accept it from the keyboard; watch that the open editor takes
the patch without losing the caret.

## Weekly review template — 2026-09-15

Settings → Agents → Automations offers **Add Weekly review**: a recommended
template (Sunday 17:00) that rereads the week's `daily/` notes, groups open
tasks by `[[project]]`, and writes `notes/Weekly review YYYY-MM-DD.md`. It is
never preinstalled or default-on — empty settings stay `agentRoutines: []`,
first-run still seeds only welcome + default objects. The existing New
automation dialog prefills so the prompt/schedule/agent can be changed before
Create; after that the usual enable/disable switch, Edit, Run now, and delete
apply. Same runner, lock, and history as every other routine. Edit saves only
name/prompt/script/agent/schedule onto the live settings row (Bugbot), so a
run that finishes while the dialog is open keeps its history.

**Validation:** `packages/core` routine + settings tests 61/61; desktop
automations section 13/13 on Chromium and WebKit including the edit-vs-live-run
regression; `pnpm check` exit 0.
Not exercised: a live Run now against a real graph.

**Correction (2026-09-21):** an earlier version of these two lines said the
live check needed BYOK. It does not, and cannot: the routine runner filters
the configured providers to edit-capable **CLI** engines only — Claude Code
or Codex — and fails the run with "No edit-capable CLI provider is
configured for the woken run" when neither is set
(`apps/desktop/src/components/agent-routines-runner.tsx`, the `configured` /
`pinned` / `provider` block). A BYOK provider never runs a routine.

**Next:** merge, then add the template from Settings → Agents on a real graph
and Run now once, with Claude Code or Codex configured, to confirm the review
note lands.

## New-note tab survives a fast rename; split from the tab menu — 2026-09-15

Same branch as below. Root cause of the vanishing tab: the index trails the
disk (watcher batches), so an untitled note born and renamed inside one
batch had its tab path moved to a note the index did not know yet, and the
open-tab pruning closed it. `useOpenTabItems` now prunes only after
`noteExists` confirms the file is gone too (two strip tests: file present
keeps the tab, file gone drops it). The tab menu gained "Open to the right"
and "Open below" (`panes.moveTab`), offered only inside the workspace frame.
Verified: `pnpm check` exit 0, strip suite 26/26 and open-notes on Chromium
and WebKit, split done from the menu in the dev bridge.

## Tag icon on open tabs, 217 symbol icons — 2026-09-15

`t3code/tag-icons-open-and-more`: `OpenTabIcon` shows the tag's own icon for
a tag page tab (Open shelf, strip pinned pill, tab list menu). Symbol icons
now come from their own manifest (`TAG_SYMBOL_ICONS` in
`scripts/icon-manifest.mjs`, 217 Solar linear glyphs) generated into
`src/lib/tags/tag-symbol-icons.gen.tsx` by `pnpm --filter @kore/desktop
icons`; the picker gained a search box and a scrolling grid. Verified:
`pnpm check` exit 0, sidebar/strip/dialog suites green on Chromium and
WebKit, rocket icon picked and seen on the Open row in the dev bridge.

## Supertag names and symbol icons — 2026-09-15

Follow-up on `t3code/supertag-display-name-icons`: chrome names a supertag
`Book`, not `#book` (sidebar Tags, tag page title, tab strip and Open
rows, via `tagDisplayName`); the sidebar row always carries an icon, the
`#` glyph until one is picked; the picker offers the app's symbol icons
(stored as `icon:<name>`, resolved by `tag-symbol-icons.ts`) beside the
emoji grid. `parseNoteIcon` gained the `symbol` kind, so a definition
note's own header renders the symbol too. Verified: `pnpm check` exit 0,
touched suites green on Chromium and WebKit, gestures done in the dev
bridge. Hashtag chips inside notes and the All Notes filter tabs still
show `#tag` on purpose.

## Supertag icons, All Notes sort, tab menu — 2026-09-15

PR #213 (`t3code/supertag-icons-note-sorting-tab-actions`): supertag emoji
icons (`icon:` on `tags/<key>.md`, carried in `schema_json`, picker in
Configure tag, shown in sidebar, tag page title, and Type chips), an All Notes
sort select (`allNotesSort`, pinned first), and a tab right-click menu (Pin,
Close, Close others, Close to the right, Close all; pinned tabs survive).
Verified: `pnpm check` exit 0, touched suites green on Chromium and WebKit,
the three gestures done in the browser dev bridge. Known test smell: the
`noteRows` fixture in `all-notes-screen.test.tsx` omits `isPinned`, so every
row reads as pinned; untouched.

## Supertag views only — 2026-09-15

The user withdrew the standalone-collection direction. Supertags remain the
only structure users create; notes can embed live views of tagged notes.

- [x] Reverted the inline standalone-collection creation work.
- [x] Removed standalone creation and named-definition choices from the slash menu;
  entries now say `Supertag: #tag` and insert the existing portable tag fence.
- [x] Inline filters, grouping, and supported Table/Grid/Board/Calendar controls
  persist in the tag embed. Board uses the selected grouping property.

Validation: 10 focused browser tests, `pnpm check`, and `pnpm build` passed.
Rendered dev-graph QA verified slash insertion, table grouping, board rendering,
filtering, and persistence after navigating away and reopening the note.

Existing definition markdown remains readable; no migration or data deletion.
The earlier mixed-note collection implementation below is historical context,
not the current product direction. No merge or release requested.

**Updated:** 2026-09-14, split panes part 2: panes stack vertically inside
columns, a tab moves to a new pane below or beside by drag or ⌥⌘⇧arrows,
rail toggles render once. Part 1 gave N side-by-side columns with per-pane
tab strips and history; ⌘-click on a note link opens it in the pane to the
right. Settings Close after switching
pages (Agents, AI, …) leaves Settings in one step. Agents moved from the sidebar into Settings in
v0.62.0. Reusable mixed-note
collections are implemented and verified through the rendered desktop flow;
collection pages retain the Notion-style view tabs and options menu from
PR #187. Kore now applies reproducible pnpm patches to Meowdown 0.65.6 for
the core insertion API and React inline code-block renderer that are awaiting
an upstream release. Cursor CLI chat drops retried assistant snapshots and treats
`WritableIterable is closed` as a stream teardown, not a failed turn.
Plan 30 CLI follow-up is on `t3code/cli-fresh-write-resolution`.
Schema edits and rows from the table, sort chains, any/all filters, side peek,
tag descriptions and daily line to note are pending PR #168 integration
validation (TDR 0005 Amendments A and B).
**Rule:** Every session that moves the program updates this file before its
summary: tick what became true and how it was verified, set the next step,
refresh the date. What is done and what is next live here and only here. Why
things are built this way lives in [docs/decisions/](decisions/); what the
product is lives in the [roadmap](roadmap.md) (app-first) with the Personal OS
direction in [Plan 25](plans/25-personal-os.md). The full shipped history stays
in the [delivery log](delivery-log.md); this file tracks only the active work.

## Bundled agent skills — 2026-09-10

User decision (bundle in the app, not a separate repo): the one per-graph
skill becomes four, all under `apps/desktop/src-tauri/skills/<name>/SKILL.md`
and installed together by Settings → Agents into `~/.agents/skills/`.

- [x] `reflect-<graph>` (per graph, rendered): CLI, root, privacy rules;
  now points at the three format skills instead of restating them.
- [x] `kore-markdown` (shared, verbatim): layout, titles, wiki links,
  tags, tasks with priority/due, frontmatter keys, templates.
- [x] `kore-collections` (shared): definition note, the 20 property types
  and their YAML values, view-only columns (rollup/reverse/formula with the
  formula language), rows, the ` ```collection ` fence grammar, reusable
  collections (`kore.collection`), written from `tag-type.ts`,
  `collection-embed.ts`, `formula.ts`, `collection-definition.ts`, TDR 0005.
- [x] `kore-agent-memory` (shared): the `agents/` files, their owners and
  formats (facts, log, pending proposals, souls, vault skills).
- [x] `skill.rs` installs a set: per-skill status, conflicts reported per
  skill while the others still install/uninstall; `SkillsStatus` shape
  (`skillsRoot`, `cliPath`, `skills[]`) through `agent-skill.ts`; the
  settings card lists each skill's state with one Install/Update/Remove.

**Validation:** `cargo test -p reflect-open --lib skill` 7/7 (set shape,
verbatim shared skills with no placeholders or graph paths, marker after
frontmatter on all four, state machine, on-disk round trip with a foreign
file surviving install and uninstall); `cargo fmt --check` and clippy
clean; `pnpm check` exit 0; the two Agents-section browser suites 4/4 on
Chromium and WebKit. PR #204. Not exercised: a real install from the
running app (needs the bump) and an agent task through the shared skills.

**Next:** merge, bump, install from Settings → Agents on the real graph,
and run one agent task through the shared skills (create a typed row by
hand-written YAML following `kore-collections`, confirm the app renders it).

## Reusable mixed-note collections — 2026-09-09

- [x] Named collection definitions remain ordinary notes with stable ids,
  `koreCollection: true` discovery metadata, and readable `kore.collection`
  selection/defaults in frontmatter. The existing generic property projection
  discovers candidates; there is no new directory, registry, migration, or
  collection-owned schema.
- [x] A definition selects the union of multiple tags, an optional relation
  condition, and explicit manual notes, then applies excludes and path deduplication.
  Stable-id/path/title ambiguity is reported rather than silently resolved.
- [x] Mixed rows expose their own frontmatter values and a union of the schemas
  from tags represented in the result. Incompatible declarations or stored value
  types remain visible and read-only. Formula, rollup, reverse, and timestamp
  values apply only to rows carrying the declaring tag.
- [x] Collection fences keep legacy `tag:` and bare-tag forms while adding a
  stable definition reference, table/grid/board/calendar view, sort, grouping,
  filters, and hidden columns as portable Markdown lines.

**Validation:** After rebasing onto current master, a forced
`pnpm install --frozen-lockfile` applied both checked-in Meowdown patches;
`pnpm exec tsc -b --force`, `pnpm check`, and `pnpm build` passed. Fourteen
focused core/editor/collection/property test files passed with 138 tests. The
final rendered pass created a fresh Progetto verifica note, used `/collection`
to create Materiali progetto from `#book` OR `#link` plus manual Quarterly
Goals, returned six original rows in the existing table styling without raw
configuration, and placed immediate `Prossimi passi` typing after the inline
widget. TDR 0005 Amendment C records the storage, ownership, and product
vocabulary. Bugbot's exclusion/reselection finding is covered by a focused
six-test write-helper pass; `pnpm check` and `pnpm build` remained green.

**Dependency boundary:** `pnpm-workspace.yaml` pins checked-in patches for
`@meowdown/core@0.65.6` and `@meowdown/react@0.65.6`. They add
`InsertMarkdownOptions.selection = 'after-block'` and the React
`CodeBlockRenderer` surface from
[Meowdown PR #546](https://github.com/prosekit/meowdown/pull/546), commit
`4e8c7fe36c409a0d05001cca0b1733c34c6d7b73` over base
`9d2f5afb23c08d3497f00768678c3b9746f4d75a`.
Remove these patches only after Kore upgrades to a released Meowdown version
containing that PR and the frozen install, focused editor tests, `pnpm check`, and
`pnpm build` pass without them.

**Next:** Replace the patches with the first released Meowdown version containing
PR #546. No release is claimed.

## Cursor CLI stream teardown — 2026-09-06

User report: Cursor (subscription) chat on "hei" repeated the greeting three
times then failed with `RetriableError: WritableIterable is closed`. That
string is an upstream `cursor-agent` stream teardown (often after a successful
answer, with the same assistant block replayed). Kore was concatenating every
`assistant` event as a new paragraph and surfacing the teardown as a turn
error.

- [x] Parser keeps one copy of a retried/flushed assistant snapshot, strips a
  leaked WritableIterable trailer, and treats a teardown `result` as success
  when answer text already streamed.
- [x] The chat stream completes with that answer instead of a red error; if
  nothing streamed, the user sees a retry prompt rather than the internal
  exception.

**Validation:** `packages/core/src/ai/cursor-cli.test.ts` (parser + fake-bridge
stream). Live `cursor-agent` not available in this environment.

**Next:** bump, then a live send in Kore Brain on Cursor Auto.

## CLI agent parity — 2026-09-05

[Plan 30](plans/30-cli-agent-parity.md), user decision 2026-09-05: the
`reflect` CLI grows read completeness (`info`, `tags`, `list`, `properties`,
`links`), structured writes (`set`, `tag`/`untag`, `done`, `append`, typed
`new`, `capture --stdin`), and a refreshed agent skill. This reverses Plan 14's
"no write CLI" by user decision; writes stay atomic, structural, and never
overwrite. Binary stays `reflect`.

- [x] Layer 1 — read completeness: `info`, `tags`, `list`, `properties`,
  `links` (verified: 5 integration tests against the real binary and index
  fixtures, incl. private-note exclusion and the on-disk privacy re-check).
- [x] Layer 2 — structured writes: `set` (schema-typed, top-level-key splice
  re-parsed and read back before the atomic write), `tag`/`untag`, `done`,
  `append`, `new --tag/--set/--stdin`, `capture --stdin`, exit `2` for values
  a command cannot honour (verified: 19 unit tests on the splice, coercion
  and tag grammar; 5 integration tests covering typed coercion, reserved and
  view-only refusals, idempotent tag, inline-tag refusal, task ambiguity and
  drift, daily creation; plus a hand-driven run of the built binary on a
  scratch graph: new → set → tag/untag → append → capture → properties).
- [x] Live pass on a real graph (see below).
- [x] Layer 3 — "did you mean" titles on a missed `<note>` (index-backed,
  private excluded; 1 integration test), `graph-skill.md` rewritten around
  discover → read → write (desktop `skill` tests 6/6), `docs/cli.md` with
  every new shape and the coercion table.

**Independent review (2026-09-06, strict code-quality pass):** three real
defects found and fixed with regression tests — `set --unset` orphaned the
items of a zero-indent block sequence (`genres:` / `- a`) and exit 0 because
the verify step scored "no longer parses" as "key removed"; `set key=value`
was a hard error on the same shape; `done` toggled task samples inside
fenced code. Simplifications landed from the same review: the five older
index-backed commands now use `require_index`; one `Serialize` for
`PropertyValue` so `collection` and `properties` agree on numbers; tag/schema
queries live in `schema.rs`; `update_note`/`text_or_stdin` in `write.rs`
replace three copies of the read-patch-write choreography; `list --kind`
validated by clap; integration tests split into `tests/common/mod.rs`,
`tests/cli.rs` (reads) and `tests/writes.rs`.

**Validation:** `cargo test -p kore-cli`: 70 unit + 60 + 8 integration
green (the macOS-only `/private/var` comparison in
`capture_joins_todays_trailing_list` now canonicalizes both sides). `cargo
fmt --check` and `cargo clippy -p kore-cli --all-targets -D warnings`
clean. No TypeScript changed, so `pnpm check` is unaffected.

**Shipped:** PR #175 squash-merged to master on 2026-09-06 after the
independent review.

**Live pass (2026-09-06, real graph "Kore Brain" on iCloud, Kore 0.54.0
open):** through the release binary — `info`/`tags`/`collection` read the
five typed tags; `new --tag person --set company=DeepAgent …` birthed a row
with `[[DeepAgent]]`, a validated date and `#person`; `set` typed a phone,
refused a bad date (exit 2); `tag`/`untag` round-tripped; `append --stdin`
and `capture --task` landed; `done --in` ticked the task; the app re-indexed
each write within seconds (`list`, `search`, `tasks` saw them). The test
note was removed afterwards. Two lags surfaced and are fixed in the
follow-up branch `t3code/cli-fresh-write-resolution`: a just-created note
did not resolve by title until the re-index (resolver now scans files on an
index miss), and `done` could not see a just-captured task (`done --in`
now reads the note itself; graph-wide `done` still needs the index).
Verified: 71 unit + 74 integration tests incl. the new lag regression,
fmt/clippy clean.

**Next:** merge the follow-up PR; then bump, so the installed app carries
the new CLI and the refreshed skill (Settings → Agents installs it).

## Automatic resource collections — 2026-09-05

- New standalone URL pastes create one `#link` card per URL and privacy scope.
  Capture snapshots retain their text/screenshots under `#capture` and are
  linked from the canonical card's Sources property.
- New pasted/dropped files create `#image`, `#pdf`, or `#file` cards. Bounded
  content hashing reuses the binary on repeat insertion. Existing schemas and
  card annotations are preserved; private origins get separate private cards.
- Resource filenames remain stable when their display titles change. Images
  default to the existing grid; explicit saved view preferences still win.
- Scope: New insertions only, no historical migration or new AI/OCR pipeline.

**Validation:** 185 targeted logic/browser tests passed, including capture
reconciliation, resource deduplication/privacy, editor paste and collection UI.
`pnpm check` and `pnpm build` passed. In the browser dev graph, a pasted URL
appeared in the Link table with its URL, saved date and origin. Manual binary
upload is blocked by the existing dev bridge's unimplemented `asset_upload_begin`;
real native upload is not claimed verified.

**Review remediation (PR #173):** Three findings corrected before merge:
existing-card origins now commit through the live document session; native
bounded hashing verifies saved asset bytes before reuse and preserves externally
modified files/cards; collection failures are surfaced without blocking the
capture inbox. Focused regressions cover dirty annotations, stale graph sessions,
modified binaries and a failed collection followed by a valid capture.

**Revalidation:** 158 targeted TypeScript/browser tests, `pnpm check`, `pnpm build`,
the native cross-language hash parity test, Rust formatting and desktop clippy
passed. The native development build compiled; automated UI attachment to Kore
Dev was unavailable, so manual native paste/drop is still not claimed verified.

**Next:** Merge the reviewed PR after fresh aggregate CI, then use the Release PR
and Release DMG workflow for the requested bump. No feature-branch version edits.

## Audit remediation — 2026-09-04

- [x] Recall rechecks each candidate's live privacy flag; missing/unreadable
  files fail closed. The outbound context uses the `CloudSafe` boundary.
- [x] Chat captures conversation, generation, permissions and cancellation
  before attachment I/O. A new chat cannot inherit the pending send.
- [x] Routines are bound to their graph. Existing unassigned routines require
  explicit assignment, remain paused after assignment, and cannot auto-run.
  Graph changes/unmount abort active scripts; queued work rechecks ownership.
- [x] Script Stop reaches the native process during the preliminary tick.
  The timeout remains active until streams close, with bounded output draining
  and process-tree cleanup. Native lease failures prevent edit-mode execution.
- [x] Settings → Sync & data provides graph archive export/restore: graph
  files, consistent SQLite snapshot (saved chats), chat images and automation
  definitions. Restore creates a new graph and pauses imported automations.
  Provider keys, device settings and Git history are excluded. Unsafe ZIP paths,
  symlinks and oversized archives are rejected; the archive must be saved outside
  the graph. Git file sync is explicitly described as excluding chat history.
- [x] Chat shows persisted, expandable context sources. First-run guidance now
  covers capture → ask → verify, subscriptions/BYOK, collections and agents.
  README, onboarding and privacy documentation agree about backup scope.

**Validation:** Targeted TypeScript logic and browser tests cover recall privacy,
chat identity/persistence, routine ownership/cancellation, backup actions and
source disclosure in the full chat screen. Rust tests pass for script timeout/
Stop and ZIP round-trip (the actual migrated SQLite schema, notes and images),
plus unsafe-path rejection. `pnpm check`, `pnpm build` and `cargo fmt --all --check`
pass. Settings were inspected in the browser preview at 1280 and 900 px widths;
archive commands were tested natively and their UI with mocked dialogs. Existing
non-blocking large-file and bundle-size warnings remain. The preview also emitted
the existing ResizeObserver notification already listed in `allowed-console.ts`;
no layout failure was observed.

**Next:** Review this local change set, then validate native file dialogs end to
end, real-provider runs and iPhone behavior before a release. Those live checks
are not claimed complete. No dependencies, release version or release manifests
were changed. The broader Personal OS roadmap below is unchanged.

## Current focus

**Collections as databases (user decision 2026-08-31, [Plan 29](plans/29-collections-database.md)).**
Collections must behave like real databases — relating to one another, Notion
databases / Tana supertags as the reference. Slice R1 (typed relations)
shipped this session: a `relation`/`relations` property can declare a
`target: <tag>`; its picker then offers only that collection's rows through
`suggestRelationTargets` (the same verified `[[` addresses, scoped through the
`tags` projection) plus a "Create in #target" entry that births a titled row
carrying the tag and links it in one gesture (verified: schema round-trip +
scoped-suggester flow tests, dialog save test, and a hand-driven dev-app run —
typing #person/#book, pointing Company at a target, creating a row from the
picker). The save path bug this found — `frontmatterPatchToYaml` spelling the
schema block key-by-key and dropping the new field — is fixed and pinned by a
serializer test. N1 followed in the same session: a note carrying a typed
tag presents its fields above the body (`NotePropertiesHeader`, sharing the
rail section's hook and field face — one write channel, three surfaces),
skipped on daily notes; verified by component tests and a dev-app run
editing a field in place. R2 and R3 landed next, same session: a `reverse`
property type ("rows of #tag whose property links here") computed view-only
by `attachReverseRelations` from the existing projections — absent when
nothing links, so footers count honestly — with its Of/Via config in the
schema dialog (verified: unit tests plus a dev-app run where #book grew a
People column listing the #person rows whose `company` links each book);
and rollups gained sum/average/min/max over numeric sources (unit-tested;
the dialog's aggregation picker lists them from the schema enum). M1 was then decided by the
user (2026-08-31): **the hashtag is the supertag** — writing `#tag`
anywhere, a daily included, deliberately makes the note an instance, so
membership stays as derived and no row/mention split is built. V1a shipped
after it: the ` ```collection ` fence gained `sort:` and `filter:` lines
(the filter menu's vocabulary, tolerant parse, serializer round-trip,
applied through the same `applyCollectionFilters` as the tag page —
verified by core round-trip tests, a widget component test, and a dev-app
slash-insert). The same session also landed the tag-page cleanup
(breadcrumb title, one table per typed tag, delineated grid cards),
pasted-link preview cards, readable scrolling tabs, and the dialog-width
root fix; all of it shipped as v0.44.0. V1b and T1 followed (2026-09-01):
the table gained a per-tag "Group by" whose shelves are the board's own
lanes minus rank-sort and empty lanes (`tableGroupRows`; saved views
snapshot the nullable `tableGroup`; selection order and shelves computed
once in the screen), and four property types landed with vault-honest
semantics — `created` as a frontmatter stamp written only when Kore births
the row (filesystem birthtime lies under git/iCloud sync; imports and
hand-tagged notes keep their own history), `updated` as a pure view over
the indexed mtime (`attachTimestampColumns` + the `$updated` sort
sentinel via `effectiveCollectionSort`), `person` as a relation scoped to
`#person` (`relationTargetOf`, create-from-picker, initials disc, board
lanes), `phone` as tel-input text (verified: core stamp/attach/sort units,
schema round-trip, settings tolerance for pre-V1b saved views, browser
tests for the grouped table, person picker, read-only stamp editors, CSV
import skipping view-only columns — plus `pnpm check` and the full suites).
The queue then emptied in the same session: **V2a** — the board lanes by
`multiselect` too (a card in every lane its list carries; a drop gains the
target option and sheds the lane it left, so a two-lane card moved out of
one honestly stays in the other; board-only, since duplicate rows have no
place in the table's flat selection order), **V2b** — the fence gained
`group: <key>` (tolerant parse, serializer round-trip, applied through the
same `tableGroupRows` as the tag page), and **T2** — `formula` columns per
I15: a small pure evaluator (`evaluateFormula`: literals, `prop("key")`,
arithmetic, comparisons, boolean logic, `if`/`concat`/`round`/`abs`/
`min`/`max`/`length`/`empty`/`format`) attached last in the derived chain
so expressions read rollups/reverse/timestamps; formulas evaluate one
shared snapshot (no ordering effects, no cycles), errors are deterministic
cell text, nothing executes side effects or I/O, and nothing lands in
frontmatter. Verified: evaluator + attach + embed round-trip + board-lane
units, browser tests for the grouped embed and multiselect drops, `pnpm
check`, and the full suites. **Plan 29's slices are complete** — formulas
date functions, per-group aggregates, timeline/gallery are future scope.

**Craft parity (user decision 2026-08-30, [Plan 28](plans/28-craft-parity.md)).**
With Craft screenshots as the reference, the direction is set: Kore
converges on Craft's visual and interaction register — dissolving scroll
edges, live-preview cards, quiet circular chrome, one motion register —
without touching structure (the left sidebar explicitly stays Kore's own).
A side-by-side against the reference shots (user correction, same day)
established the gap is the whole register, not one effect — scale and
air, space over hairlines, cards as documents, floating chrome — so
slice 1 (this session) lands all four on the main surfaces: display-size
subjects and screen titles, the daily stream's space-plus-one-hairline
day grammar, live-preview grid cards, and the scroll veil with glass
table headers. Slice 2 followed in the
same session: typed grid cards carry property chips (the table's badge
hues, the user's date format), closing the gallery-view ask, with
board/calendar aligned to the card language. Slice 3 (2026-08-31): header
icon buttons normalized onto one round quiet recipe, and the daily
stream's floating ‹ date › pill (follows the focused day, hops days,
label jumps to today); the line audit found strip/panel edges already
clean, so the sticky table header's one hairline stays deliberate.
Slice 4's app side (same day): the context rail's sections become
grouped rows (one edit in the shared SidebarSection), and the selected
block softens to Craft's tinted field via the `--meowdown-node-outline`
seam. Remaining, in the meowdown repo: the per-block ellipsis beside the
drag grip.

**Collections UX pass (user decision 2026-08-30).** The Now ladder shipped
through v0.38.0–v0.40.0 (recall + skills, S3-minimal runtime per
[TDR 0007](decisions/0007-durable-runtime-minimal.md), the backlog-B polish
pass, advisories cleared). A state-of-collections analysis then established
that the capability is real (working table/board/calendar, saved views,
filters, CSV) while discoverability is the deficit, and the user approved
building its recommendations, fused with their own ask: a tag should open
as **its own page**, not as All Notes with a filter on. Slice 1 (this
session) is that tag page; queued next are the optional properties header
above the note body, a gallery view that shows properties, and rollup
sum/avg. Also still open: the live checks below. B05c preview tabs stays
declined; the backlog-B pass is closed.

## What is true now

- [x] **Collections: Notion-style chrome** (user decision 2026-09-06). A
  tag page opens as a **table** (still `#image` → grid). Board, calendar,
  and grid are named tabs you add with `+`, not always-on layout pills.
  Saved views (`collectionSavedViews`) *are* the tabs; filter/sort/group
  edits write back to the active one. Import CSV and Export CSV live in a
  `...` options menu. Unfiltered All Notes stays list/grid. Verified:
  schema setting tests, collection-view-model 6/6 (node), view-tabs +
  collection-flow + all-notes-screen 44/44 on Chromium and WebKit,
  `pnpm check` exit 0.

- [x] **Collections: the daily loop** (user decision 2026-09-04 after the
  gap review against Tana and Notion; [TDR 0005 Amendment B](decisions/0005-tag-types-and-collections.md)).
  Slice 1, the table: the header "+" adds a property by name and type,
  each column has a menu (sort, then-by, hide, edit, delete), the last
  line "+ New" births a titled row. Slice 2, the Tana loop: the tag page
  renders its definition note's body with an Edit link; clicking a `#tag`
  in a daily offers "Turn this line into a #tag note" (line text titles
  the note, the line becomes `[[Title]] #tag`). Slice 3: sort chains
  (settings, saved views, repeated `sort:` fence lines), an All/Any filter
  switch (`match: any` in the fence), and the side peek (one selected row
  previews in the context rail). Verified: collection-table 16/16,
  filter-menu, embed, peek, tag-description, tag-actions suites plus the
  wide perimeter (core + editor + all-notes + notes + tags + sidebar:
  225 files, 2804 tests) on Chromium, changed `.test.tsx` on WebKit,
  `pnpm check` exit 0, and a dev-app run on `#link` (added a column,
  created a row, peeked it).

- [x] **Every tag is a collection** (user decision 2026-09-04, Tana as the
  reference; [TDR 0005 Amendment A](decisions/0005-tag-types-and-collections.md)).
  A tag page opens as its collection table whether or not `tags/<name>.md`
  exists — Title and Updated over the rows, the header gear and the
  table's "+" open the schema dialog, and the first saved property writes
  the definition note. The "Create a collection" pill, the plain list view
  on tag pages, and the sidebar's "Has a collection" glyph are removed; the
  ` ```collection ` fence and the `/` menu accept every tag. Verified:
  all-notes screen + collection-flow + embedded-collection + slash-items
  suites on chromium and webkit (42/42), the wider all-notes/tags/sidebar/
  notes/core-tags run 288/288, `pnpm check` clean.

- [x] **Notes open instantly** (user report, 2026-08-31: "Loading note…"
  visible on some opens; "le note dovrebbero aprirsi instantaneamente").
  Root causes found and fixed in the open path: reopening a note re-read
  it over IPC every time (now: an in-memory per-graph content cache serves
  the pane's first read, verified against disk immediately through the
  existing external-change reconciliation — stale serves self-heal under
  the same clean-adopt / dirty-conflict contract as any external edit),
  and on desktop an iCloud-evicted note (Optimize Mac Storage) downloaded
  *inside* `note_read` on open (now: the iCloud controller requests
  pending note downloads on start and every resume, notes only, mirroring
  mobile's policy — the vault re-warms in the background). Verified: cache
  suite 4/4 (node), warm-open suite 3/3 + full note-document suite 38/38
  and iCloud controller 19/19 (chromium), typecheck + lint clean, dev
  E2E smoke (open → type → rename → tab hop → reopen keeps content).

- [x] **Default vault objects** (user ask, 2026-08-30): a brand-new vault
  is born with four typed supertags under `tags/` — Project
  (Status/Due/Priority), Person (Email/Company/Birthday/Phone), Company
  (Website/Industry/Location), Meeting (Date/Attendees/Project) — each a
  plain definition note with an explanatory body. Seeded by
  `ensureFirstRunSeeds` (the welcome note's own mechanism, one scan, one
  meta marker per seed): only a never-seen, completely empty vault gets
  them; existing vaults — the user's included — are marked without a
  write, and deleting an object never brings it back. The schema dialog's
  presets now derive from the same `DEFAULT_VAULT_OBJECTS`, so a deleted
  default is one click from returning on any tag. Content, never
  behavior, per the automations principle. Verified: core source
  round-trip + write tests, first-run suite 6/6, provider seeding suite,
  dialog 8/8, `pnpm check` exit 0.

- [x] **Projects slice 2: the portfolio pulse.** Collection rows now show
  where work is waiting: the table's subject cell and the board's cards
  carry a small open-task count badge — the same membership rule as the
  Tasks panel (written in the note, or a task line linking it), read in
  one batched `countOpenTasksForNotes` over the existing projections
  (shared predicate with the panel read, chunked IN() lists, no schema,
  no Rust). Zero renders nothing, so collections that never carry tasks
  (books, people) stay clean. Verified: batch flow scenario on real SQL
  (own+linked, completed excluded, due-date links ignored), badge tests
  in the table and board suites, embedded-collection re-green,
  `pnpm check` exit 0.

- [x] **Projects slice 1: a task belongs to the project it links.** The
  gap the project-management analysis named — tasks live only in their
  note, so "all tasks of project X" was unanswerable — closes with a
  line-level rule: an open task belongs to a note when its own line
  wiki-links it (`+ [ ] call the surveyor [[House]]` in a daily note) or
  when it is written in the note itself. `getOpenTasksForNote` reads it
  from the existing `tasks` × `backlinks` projections (link-to-line
  containment matched in TS over the shared UTF-16 offsets; calendar
  `[[YYYY-MM-DD]]` targets stay due dates, never references — no schema
  change, no Rust), and every regular note's context rail gains a Tasks
  panel: own tasks first, then linked ones naming their source note
  (click jumps there), checkbox completing through the Tasks view's own
  commit. Recorded product principle the same day: **no default
  routines** — automations are always user-created; a future routines
  page may only recommend templates (roadmap). Verified: 4 real-SQL flow
  scenarios on the production migration chain (containment across astral
  chars, dedupe, due-date exclusion, completed excluded), section suite
  3/3 + context-rail suites 14/14 on chromium, `pnpm check` exit 0.

- [x] **Collections slice 2: the schema dialog earns its job** (user ask,
  2026-08-30: "migliorare la UX/UI della pagina di creazione dei super
  tag"). The Configure-tag dialog now teaches what it builds: a live
  views strip under the property list says which collection views the
  draft schema unlocks — lit pills name the property powering Board or
  Calendar, dark ones say exactly what to add — reading availability from
  the same predicates the board and calendar use (new
  `lib/tags/schema-views.ts`, now their single source of truth). An empty
  schema offers three one-click presets (Task board, Reading list,
  People) that seed editable rows — the fastest honest path to a working
  kanban. Property rows lost their plumbing: the frontmatter key folds
  behind a mono chip (auto-derived from the name; an invalid or duplicate
  key pops the editor open itself), select/status options are removable
  chips in their real collection colors with an inline add field, the
  type picker carries a glyph per type, and a freshly added row focuses
  its name input. Save, rename-migration, and conversion flows unchanged.
  Verified: dialog suite 9/9 (3 new tests), property-editors,
  collection-board/calendar, collection-flow, embedded-collection and
  all-notes screen suites all green on chromium (webkit in CI);
  `pnpm check` exit 0.

- [x] **Collections slice 1: the tag page.** A routed tag
  (`{kind:'allNotes', tag}`) renders as the tag's own page: `#tag` is the
  title with an "All notes" breadcrumb back, the filter pills stay on the
  unfiltered view only, the workspace tab renames to `#tag` (same singleton
  surface tab), and the sidebar lights the tag's row instead of All notes.
  A typed tag shows its schema gear beside the title; an untyped one shows
  a "Create a collection" CTA opening the same TagConfigDialog — the
  discoverability fix the collections analysis called for. All Notes
  (tag=null), every collection view, and all persisted per-tag preferences
  are untouched; nothing about the route moved, so back/forward and scroll
  memory hold. Verified: all-notes screen + collection-flow suites 35/35,
  sidebar 32/32, tabs-strip and route-content suites green on chromium
  (webkit in CI), `pnpm check` exit 0.

- [x] **Backlog-B pass, first slice: tab drag-reorder (B05a) and browser
  Clip to note (B04d).** Tabs reorder by drag along the strip (dnd-kit, the
  sidebar-pinned pattern; order persists in the settings tab list; clicks,
  double-click pin, and middle-click close keep working via the 4px
  activation distance). The in-app browser's toolbar gains Clip to note: it
  reads the shown page and spools the same link-capture envelope the Chrome
  extension produces (new `in-app-browser` source), so a clip rides the
  whole existing pipeline — drain, dedup, daily-note placement, enrichment;
  non-http(s) pages refuse at the schema. B04's other polish (address bar,
  back/forward, reload) predates this pass — verified already shipped.
  Verified: strip suite 15/15, pane + context-rail suites 28/28 on
  chromium (webkit in CI). Same pass, second slice — **graph polish
  (B03b/c)**: nodes color by their first tag (folded-key order in core's
  `getGraphMap`; stable hue hash over the theme-safe graph palette) and a
  header search lights matching notes up in place (accent fill + label,
  the rest recede; match count in the header; the canvas repaints through
  a ref so a keystroke never rebuilds the layout). Verified: core
  graph-map 2/2, screen suite 3/3 on chromium. Third slice — **B05b tab
  list menu and B03a local view, in its non-breaking variant**: the strip
  gains a list-all-tabs menu (every open tab by full title, active one
  checked; hidden under two tabs) — the overflow affordance without
  measurement logic — and ⌥-clicking a graph node focuses its two-hop
  neighborhood (BFS in `graph-map-focus.ts`; "focused on X · Show all"
  chip; plain click still opens the note, so no existing gesture moved).
  Verified: focus helper 5/5, strip suite 16/16, screen suite 3/3 on
  chromium. B05c preview tabs: **declined by the user (2026-08-30, "not
  for now")** — a single click keeps opening a permanent tab; the backlog-B
  pass is closed.

- [x] **Now item 4 implemented: S3 minimal durable runtime**
  ([TDR 0007](decisions/0007-durable-runtime-minimal.md)). One process-wide
  FIFO run lock in Rust (leases per window, swept on window destroy and on
  each fresh JS context) composed under `withAgentRunLock`, so chat edit
  turns and routines serialize across every window; a durable in-flight
  marker (atomic single slot under the app data dir) that recovery turns
  into an "interrupted" failure entry with normal backoff on the next
  launch, per graph; Stop on the running routine from the Agents screen
  (abort reaches the native process-tree kill; no failure strike); and a
  native minute tick so hidden-window throttling cannot starve schedules.
  Deliberately out (R4): job tables, durable event-run queue, execution
  with no webview, approval checkpoints. Verified: Rust lock/marker unit
  tests, 5 new lock-composition tests and the interrupted-run test in core,
  routines-section browser tests incl. the Stop row (chromium; webkit is
  CI-only in this container), `cargo fmt`/`clippy -D warnings` clean,
  typecheck green.

- [x] **Now item 2 implemented: chat attachments out of base64.** Bytes go to
  `.reflect/chat-attachments/<conversation>/` at send time via new
  generation-pinned Rust commands (closed path shape, atomic writes); the
  persisted row keeps only the path; rendering rides a strict carve-out in
  the `reflect-asset://` protocol; BYOK sends hydrate restored attachments
  per send; conversation delete sweeps the directory; legacy inline rows
  still load. Verified: 10 Rust unit tests (validators + protocol carve-out),
  30 core tests, 64 browser tests on chromium (webkit locally green except
  the known pre-existing model-picker flake, which is green on CI with
  retries); `pnpm check` exit 0; `cargo fmt`/`clippy` clean.
- [x] **Now item 2's measurement run.** Native embedding benchmark on the
  current build (bounded mode, 32 texts × 5 cycles, cached model): peak
  native footprint 515 MB, stable, no growth after idle model drop. Recorded
  in [memory budgets](memory-budget.md).

- [x] **Now item 1 implemented: MCP tools in read-only chat**
  ([Plan 27](plans/27-read-mode-mcp-tools.md)). Composer Tools toggle (Claude
  Code/Codex with at least one enabled server), confirmation dialog naming the
  servers, per-conversation ephemeral opt-in reset by New chat and
  conversation switch, delivery gate `allowEdits || (chatTools &&
  cliProviderSupportsMcp)`, prompt lines naming the servers, privacy.md
  updated. Verified: 42 core CLI tests and 28 chat-provider browser tests pass
  on chromium and webkit; `pnpm check` exit 0. Not yet exercised against a
  live MCP server in the running app.

- [x] **Now item 3a implemented: automatic vault recall in chat** (#104).
  At send time the message's significant terms (bilingual stopwords,
  mentions/URLs/code stripped) drive one OR-composed FTS query; the top
  three passages ride the model-bound message with provenance, fenced as
  vault data beside the mention block. Private notes excluded at the SQL
  level; mentioned notes left to their mention; failures degrade to no
  recall. Verified: 11 unit tests, 5 real-SQL scenarios on the dev
  bridge's SQLite (daily-note recall with date, bm25 ranking, private
  never surfaces, off-vault silence, mention dedupe), full core suite
  2128/2128, chat browser suites green on both engines in CI.
- [x] **Now item 3b implemented: user-taught vault skills**
  (`agents/skills/`, #106). One markdown file per skill (frontmatter
  `description:`, H1 name, steps); the prompt carries only the catalog —
  name, description, path — and the agent reads a skill on match
  (progressive disclosure, like memory digests). `private: true` hides a
  skill; under write approval, new/changed skills route through the
  existing pending-proposal queue (the approve path already creates a
  missing target), so R7's user-review holds. Not yet exercised in a live
  conversation.
- [x] App-first reprioritization decided with the user (grilling session,
  2026-08-30) and recorded in the roadmap: Now = read-mode MCP, chat
  attachments off base64 + budget measurement, agent memory recall/skills;
  Next = device-pass session, minimal S3, Connections program; Later = the
  rest of the Personal OS program, intact and decision-gated.
- [x] S4 re-scoped by decision: no first-party universal-search subsystem; the
  agent is the query planner over capabilities. Recorded in roadmap and Plan 25
  I12/I13 notes.
- [x] Planning docs restructured: roadmap rewritten (app-first Now/Next/Later,
  risk register R1–R13), shipped history moved to the delivery log, Plan 26
  gains the S1a/S1b split and the Google restricted-scope risk. Verified: all
  relative links in the touched docs resolve; `pnpm check` exit 0.
- [x] Plan 26's starting-point facts re-verified at `029f728f`: no stable Graph
  ID, no `ConnectorDefinition`/`GraphConnectionGrant`/`email.search` symbols in
  `packages/core` or `src-tauri`. Nothing of S1 is implemented.
- [x] Two S3-relevant facts verified in source: the desktop process survives
  window close (`prevent_exit`, `apps/desktop/src-tauri/src/lib.rs:536`) and
  agent CLI processes spawn from Rust (`apps/desktop/src-tauri/src/agent_cli.rs`).

## Collection tag-page chrome — 2026-09-06

A tag page is the collection: `#tag` is the heading (no "All notes /"
breadcrumb), collection tools (filter, saved views, import, export) stay in
the header on every layout — not only the table — and New note is a round
`+`. Masonry cards sit on an `auto-fill` grid (masonry rows where the
engine supports them; otherwise cards stretch to the row's tallest
neighbor so a body-less note does not leave a hole) so leftover width
stays on the right instead of opening a gap between cards. Column
visibility stays table-only.

**Validation:** all-notes screen + collection-flow 38/38 on Chromium and
WebKit; `pnpm check` exit 0.

## Collection Notion chrome — 2026-09-06

Tag pages now look like a Notion database: a tab bar of views plus `+`
Add a view (table / board / calendar / grid), and CSV import/export
behind a `...` button (`aria-label="Collection options"`). Zero saved
views still shows one synthetic tab named after the live layout and does
not write until a second view is added. Existing `collectionSavedViews`
become tabs with no data migration. New setting `collectionActiveViewId`
(tag → view id). Layout pills and the bookmark Saved views menu are gone
from tag routes; All Notes without a tag is unchanged.

**Validation:** core `schema.test.ts` 37/37 (collectionActiveViewId +
grid as a saved view); desktop `collection-view-model.test.ts` 6/6;
browser `collection-view-tabs` + `all-notes-collection-flow` +
`all-notes-screen` 44/44 on Chromium and WebKit; `pnpm check` exit 0.

## Next step

1. **Projects, remaining**: the weekly-review routine template now lives on
   Settings → Agents (opt-in, never default-on). Consider a Tasks-view "by
   project" grouping if the note panel proves not enough in real use.
2. **Collections** ([Plan 29](plans/29-collections-database.md)) is
   complete through T2, plus the 2026-09-06 Notion chrome (view tabs +
   `...` menu, PR #187). New scope (formula date functions, per-group
   table aggregates, timeline/gallery views, tab rename) waits for a
   fresh user decision.
3. **Live checks with the user**: (a) Now 1: real MCP server + Tools toggle
   in a read-only conversation; (b) Now 2: send an image in chat, restart,
   confirm the restored conversation renders it from disk; (c) Now 3: ask a
   question a daily note answers and confirm the recalled passage shows up
   in the reply; teach a skill ("salvala come skill"), approve it from
   Settings → Agents, invoke it in a fresh conversation; (d) Now 4: start a
   routine, quit Kore mid-run, relaunch and see the interrupted entry +
   retry; Stop a running routine from Settings → Agents. (e) the three chat
   proposal tools, `edit_note`, `set_tag_icon` and `set_tag_schema`, each
   accepted from the keyboard — all three need a **BYOK** model selected,
   not a CLI engine. (f) the weekly-review Run now, which needs the
   opposite: Claude Code or Codex, never BYOK. (g) the shared agent-skill
   install from Settings → Agents → Agent skill, plus one agent task
   through those skills.
4. **Memory follow-ups** that emerge from Now item 3 usage (roadmap Next).

## Split panes part 2: columns of rows — 2026-09-14

- [x] Layout is `openTabs[root]: OpenColumn[]` (each a stack of `OpenPane`)
  ([spec](superpowers/specs/2026-09-14-split-panes-rows-design.md)).
  `PanesProvider` exposes `columns`, `openInPane(placement)`, `moveTab`,
  `moveActiveTab`, 4-way `focusPane`; an emptied pane closes and an emptied
  column disappears. Pure layout arithmetic lives in `pane-layout.ts`.
- [x] The frame renders columns of stacked panes with two-axis resize
  handles (360px wide / 200px tall floors, not persisted). The sidebar and
  context toggles render once (first column top pane / last column top
  pane); every strip keeps its own back/forward arrows.
- [x] Drag a tab pill onto another pane: centre joins its strip, right
  quarter opens a new column, bottom 40% a new pane below. One frame-level
  `DndContext`, zones mounted only while dragging, `resolveTabDrop` +
  `tabDropCollision` pure and unit-tested; an abandoned drag over the rails
  does nothing. ⌥⌘⇧→/↓ move the active tab, ⌥⌘↑/↓ walk panes vertically.
- [x] Only the active pane's arrivals autofocus (`usePaneIsActive`), so the
  target of a move keeps the caret and the activation.

**Validation:** `pnpm check` exit 0; Chromium full browser project
1963/1963; WebKit 271/271 on providers, hooks, pane and strip; node 565/565;
core settings 39/39; dev-app run with real mouse drag, keyboard moves, focus
walk, ⌘W closing a pane and its column.

**Next:** PR #209 review and merge; then decide on the pane divider's
keyboard accessibility and the ghost pane entries left in settings.

## Split panes — 2026-09-14

- [x] The desktop workspace renders N panes side by side
  ([spec](superpowers/specs/2026-09-14-split-panes-design.md)). The router's
  history is an external store (`createRouterStore`) so one `RouterProvider`
  binds per pane and another binds the chrome to the active pane; every
  `useRouter()` consumer is untouched. `PanesProvider` owns the pane list and
  the active pane; tabs persist per pane (`openTabs[root]: OpenPane[]`, old
  flat lists reset once). A tab key lives in at most one pane; the last pane
  never closes; closing a pane's last tab closes the pane.
- [x] ⌘-click on any note link opens it in the pane to the right (creating it),
  or focuses the pane that already shows it. "Open in new window" stays on
  ⌘⇧O and the note context menu (meowdown's click payload has no shift flag,
  so no ⌘⇧-click). ⌥⌘← / ⌥⌘→ move the active pane; `pane.close` is a
  palette command. The context rail, palette, and note commands follow the
  active pane.

**Validation:** `pnpm check` exit 0; browser suites (routing, providers,
workspace pane/content, tab strip, hooks, deep links, palette) 336/336 on
Chromium and WebKit; node 93/93; core settings 39/39; dev-app run: ⌘-click
opens a second column, a second ⌘-click reuses it, click/⌥⌘arrows move the
active pane, ⌘W on the last tab closes the column.

**Next:** open the PR; then decide whether the second pane's strip should
drop the duplicated sidebar toggles and nav arrows.

## Agents in Settings — 2026-09-10

- [x] Agents is a Settings page, not a sidebar or strip tab. Profiles, shared
  memory, automations, and (on macOS) the CLI skill install live under
  Settings → Agents. The command palette, the chat active-agent chip, and
  stored `agents` workspace tabs all land there (old tabs are dropped on parse).
  Shipped in v0.62.0.
- [x] Switching Settings pages replaces the current history entry, so Close,
  Escape, ⌘,, and ⌘W leave Settings in one step.

**Validation:** router test: Settings → Agents, `back()` is today. Settings
screen: Agents then Close lands on today.

**Next:** merge the Close fix, then bump.

## Session log

- 2026-11-11 — Quality refactor, no behavior change. Link text is a lookup:
  `LINK_TEXT_SITES` in `actions/link-text.ts` says which sites keep nothing
  (X, LinkedIn) or a transcript (YouTube), and any other link keeps its
  article. The card template (`actions/resource-card.ts`) owns both writing
  a card's title and retitling it, so link text no longer does string
  surgery on another module's output. The session's tried-cards memo is
  capped at 500, and the private-note gate lives only in core (a private
  note's cards are private, and `saveLinkText` skips them).

- 2026-11-11 — Quality refactor, no behavior change. `ConnectorNote` loses
  `fileStem`: when the user's pattern renders to nothing, the sync engine
  names the file with the connector's default pattern (the same names the
  connectors built by hand), else `<label> <sourceId>`. Tags have one
  default: the engine resolves them, and the Readwise and Granola renderers
  no longer default them a second time.
- 2026-11-11 — Plan 33: A1 ✓ (#343), A2 ✓ (#350), A3 ✓ (#387, who wrote each
  line, off by default). Next: B2 (tags that extend tags).
- 2026-11-11 — Internal rename merged (#355): `@kore/*` packages, `kore-*`
  crates, desktop crate and Xcode project `kore-open`; release-please branch
  is now `release-please--branches--master--components--kore-open`. The next
  mobile bump needs a TestFlight run because the Xcode project was renamed.
- 2026-11-11 — Quality refactor, no behavior change. Chat attachment media
  types live in one table (`ATTACHMENT_KINDS` in
  `ai/chat/attachment-types.ts`: media type, extensions, channel image /
  document / text); the extension maps, the composer's re-encode check and
  each engine's accepted types derive from it. Engines declare the channels
  they read (Claude image + document, Codex image) and an attachment carries
  its channel, so encoders no longer branch on `application/pdf`. A core
  test holds the Rust store's closed extension lists to the table.

- 2026-11-10 — Plan 35 step 4: memory tools for the chat Mario uses. Found
  that agent-CLI chat runs (Claude Code, Codex) never see the in-process
  tools of `ai/chat/tools.ts`, so the tools live in `kore mcp` instead and
  slices 1 and 2 merge. New crate `kore-kit-script` (detect the kit from
  `AGENTS.md`, digest the scripts folder, `.kore/kit-trust.json`, argv
  allowlist); `kore brain` runs the vault's `brain.mjs` only when allowed,
  signed with the caller; `kore mcp` serves `remember`/`open_loop`/
  `update_loop`/`close_loop`/`record_decision` in a kit vault, plus
  `--memory-only` and `--agent`; the desktop `kit_script_run` takes the same
  gate, with `kit_script_status`/`kit_script_trust` and Settings → Agents →
  Memory to allow the script; `attachMemoryTools` gives writing CLI chat runs
  the memory-only server; a kit vault's prompt drops Kore's `agents/` memory
  and reads skills from `System/skills/<name>/SKILL.md`. Verified with
  Mario's real `brain.mjs` in a scratch vault through `kore mcp`: fact, loop
  open/close and decision land with run record, daily line and commit;
  secrets refused. Not verified live: a Claude Code chat turn in the app.
  Next: Mario's review; the API-key chat still only suggests memory.

- 2026-11-09 — Plan 35 review fixes (full review, B2/I9). The cyber-brain
  plan moves from 34 to 35 (34 is Kore Cloud, #364). `PROJECTION_VERSION`
  31 (29 and 30 are taken by #348 and #365): rows indexed before
  `sensitivity: private` counted held `is_private = false`, so the CLI,
  `kore mcp` and search kept serving those notes until edited; the bump
  reprojects every note. The plan now states the trust model of running
  the vault's synced `brain.mjs` (and the hash-and-ask guard step 4 adds
  before the chat can run it) and why the kit's commits and Kore's backup
  sync can meet on `index.lock` without losing a write. An oversized
  script argument names its size. Verified: core indexing + cyber-brain
  tests, `pnpm check`, desktop clippy.

- 2026-11-09 — Plan 35 slice 1, step 3. Kore can run the vault's own kit
  script. Rust `kit_script_run` (`src-tauri/src/kit_script.rs`) spawns
  Node (found like the agent CLIs, GUI PATH included) on a `.mjs`/`.js`
  inside the graph (traversal and symlink guarded, generation-pinned),
  with an argv and no shell, bounded by the routine runner's
  `run_bounded` (now shared). Core `cyber-brain/script.ts` is the policy:
  typed `BrainCommand`s (remember, loop open/update/close, decision,
  facts, check) spelled as inline `--key=value` so text can never become
  an option, agent names slugged, the kit's refusal relayed verbatim.
  Checked against Mario's real `brain.mjs` in a scratch vault: fact
  stored with run record, daily line and commit; secrets refused; an
  option-shaped text stays text. Finding for step 4: the kit reads dates
  as `YYYY-MM-DD` or English/Italian month names, not weekdays, so the
  chat must resolve "venerdì" itself. Verified: core node tests (2,565),
  `pnpm check`, desktop clippy; desktop Rust tests can't link in the
  container (ort), CI runs them.

- 2026-11-09 — Plan 35 slice 1, step 2. Core reads a vault's cyber-brain
  configuration from the frontmatter of its `AGENTS.md`
  (`packages/core/src/cyber-brain/config.ts`): kit version, `writers`,
  `git`, `daily_notes` and its heading, `paths.system`/`paths.inbox`,
  `content` destinations, and the kit script path
  (`<system>/scripts/brain.mjs`). Read-only, never cached; a private
  contract or broken YAML means no brain, bad fields fall back to the
  kit's defaults, and a path that leaves the vault is refused. Nothing
  uses it yet. Verified: core node tests (2,555), `pnpm check`.

- 2026-11-09 — Plan 35 slice 1, step 1 (cyber-brain as Kore's memory
  engine, `docs/plans/35-cyber-brain-memory.md`). `sensitivity: private`
  (cyber-brain's privacy level) is now the same hard block as
  `private: true`, in the TS frontmatter schema and the Rust
  `note-policy` mirror, so every existing gate (MCP, chat, search, CLI
  sandbox, `kore guide`) honors it. The chat's vault-contract budget goes
  from 8,000 to 20,000 characters, matching `kore guide`: Mario's
  cyber-brain AGENTS.md body is 8,038. Known limit: the editor's privacy
  toggle clears only `private:`, so turning privacy off on a
  `sensitivity: private` note does not stick. Verified: core node tests
  (2,544), note-policy tests, `pnpm check`, `cargo fmt`.
- 2026-11-10 — Plan 33 B2 and B4 merged (#348). Tag inheritance is resolved
  once in core and stored in tag_types (migration 0025, projection 30).
  Outbound readers (CLI, MCP, chat) use the public columns. Starting values
  (today, now, next-number, fixed) are validated in core, stored as `start`,
  and stamped only when a note joins a tag, in the app and in `kore new`/`kore
  tag`. `created` is a starting value that is always today. The next number
  counts every note, private ones included. The inheritance pass never fails
  indexing and re-runs on every open. Known limits: the tag dialog shows only
  the tag's own fields, and two notes born in the same instant can get the
  same number.
- 2026-11-10 — Fix (data loss, D4 of the holistic analysis, #372): the capture
  drain no longer writes over a daily note that is still an iCloud
  placeholder. On iOS an evicted note is a `.name.md.icloud` stub, so
  `readNote` answered `notFound` and the drain saved a daily holding only the
  shared link, forking the Mac's text into an iCloud conflict copy. Now, on
  `notFound`, `readNoteUnlessMissing` (`capture-note.ts`) asks
  `readNoteLocal`; an evicted note requests the download and stops the pass
  with the new silent `ReconcileStop` reason `evicted`, the spool stays, and
  the capture controller retries on a doubling timer (2 s to 60 s). Same for
  text captures and for an evicted same-day capture note (no duplicate
  capture). Verified: 5 new drain tests (red without the fix), 2 controller
  tests, CI green on WebKit and Chromium. Not run on a device.
- 2026-11-10 — Sync no longer loses a save that lands during the fetch
  (holistic analysis bug D1, #374). The fast-forward path in
  `apps/desktop/src-tauri/src/git/merge.rs` moved the ref and then ran a
  forced `checkout_head`, which reverted any note saved after the cycle's
  commit. It now writes the new tree with a safe `checkout_tree` before moving
  the ref; when the save touches a file the remote also changed, the merge
  errors and writes nothing, and the next cycle commits the save and does a
  real merge. An unborn HEAD still adopts the remote tree with force. Two
  tests in `git/tests/mod.rs` cover both cases.
- 2026-11-09 — Plan 33 A2 (#350): `kore keys add --propose` keeps an agent's
  writes in `.kore/proposals/` as the tool call it sent, signed by the
  process; `kore proposals accept/reject`. No stored argv, accept rebuilds
  through the MCP tool table, one `access` field per key, tool table moved to
  `mcp/tools.rs`. Activity lists them under "Waiting for you" with a preview
  and Accept/Reject (app runs the bundled CLI via `proposals_run`). Settings →
  Agents picks read / propose / write per agent, changeable without a new key;
  new agents start at propose. Full-review fixes: the preview lists every
  argument a tool's own lines leave out, accept claims the file by rename
  first so a double click writes once and a failed write puts it back, and
  Activity says when proposals can't load. A2 complete pending Mario's live
  check.
- 2026-11-10 — Copy pass, no behavior change: the notes folder is called
  "vault" everywhere in the app (desktop, iPhone, error messages from Rust);
  "Graph" now names only the dot view and the local graph. Sync means GitHub
  and iCloud ("Sync now", "Stop syncing", "Synced"), Backup means the zip
  export (the "Graph archive" field is now "Backup"), and "Backed up
  automatically" is gone from the iCloud card. Fixed the broken History empty
  state, "Setup graph" and "Get api key" (connectors carry a `tokenNoun`).
  CLI `--graph` and `$KORE_GRAPH` are unchanged. Verified: typecheck + lint,
  the 40 affected vitest files on Chromium, rustfmt on the touched Rust
  files, before/after screenshots on `?seed=obsidian`. Not run: WebKit
  shard, cargo test (only message strings changed, no Rust test asserts them).

- 2026-11-10 — The two leftovers of the PR #345 quality review, behaviour
  unchanged. `block-zoom-plugin.ts` (812 lines) split into
  `block-zoom-state.ts` (plugin key, meta, `clearZoom`), `block-zoom-transition.ts`
  (View Transition), `block-zoom-decorations.ts` (breadcrumb, hidden blocks,
  title, leaf hint) and `block-zoom-editing.ts` (Enter, ⌘A, Delete inside a
  zoom, `stepsStayInside`); the plugin file keeps commands, keymap and the
  plugin. Delete at a line's visible end no longer lifts the hidden `^id` off
  and puts it back from a microtask: like Enter it moves to the real end and
  lets the editor join, and `keepMarkersAtLineEnd` carries the id to the end
  of the joined line. New test for Delete on the last line.
- 2026-11-10 — Quality review of PR #345 (Plan 33 group C), behaviour
  unchanged: one `hiddenBlockIdTail` rule in core replaces three copied
  regexes (editor marker, id reuse, previews and extraction); one
  `lastFocusedEditor()` registry (`apps/desktop/src/editor/focused-editor.ts`,
  mounted by NoteEditor) replaces the copies in zoom, ids and move;
  `planBranchMove` returns the note transforms (`landIn`, `leaveFrom`,
  `follow`, `linkingNotes`) so the editor only reads and writes. Left as
  noted: the Delete marker lift-and-put-back in `block-id-plugin.ts` and the
  812-line `block-zoom-plugin.ts`.

- 2026-11-10 — Move a branch to another note (Plan 33 C2): ⌘⇧M, the block
  menu and ⌘K open a "Move to…" picker over note titles (the current note is
  never offered); the branch lands at the end of the picked note and `^id`
  links follow it. Verified: `move-branch.test.ts` (6, core),
  `move-branch.test.tsx` (3, chromium: the move with a link in a third note
  repointed, the current note not offered, a failed write puts the branch
  back), block-ids/zoom/toolbar/palette/shortcuts browser tests (61), keymap
  and command tests (56), typecheck, lint.

- 2026-11-10 — `^id` hiding rule (Plan 33 C3, Mario's card choice "Solo id
  veri (4+ caratteri)"): the editor, previews, backlinks and extracted text
  hide only markers of four or more characters (`isHiddenBlockId` in
  `packages/core/src/markdown/block-ids.ts`, the same rule in
  `block-id-plugin.ts`). A shorter `^word` such as `x ^2` stays visible and a
  link to it still resolves; "Copy link to line" on such a line adds a real
  six-character id instead of reusing it. Verified: core markdown tests
  (578), `block-ids.test.tsx` (17, chromium), preview and backlink tests,
  typecheck, lint.

- 2026-11-09 — Line references with `^id` (Plan 33 C3): `[[Note#^id]]`
  opens the note on that line and flashes it, `![[Note#^id]]` embeds the
  line with its children, markers never show in the note (the caret steps
  around them, links read the note name), and "Copy link to line" (block
  menu, ⌘K) adds an id to that line only.

- 2026-11-09 — Zoom UX pass (Plan 33 C1): clean top, one title style,
  word-only crumbs that fold, Escape and Back step out, block menu and
  palette entries, a hint under leaves, and Find widens the zoom to its match.

- 2026-11-09 — Zoom review fixes and a smooth switch (Plan 33 C1): no edit
  can push content out of the zoomed block, ⌘A and delete stay inside it,
  and zooming in or out slides the block in about 180 ms.

- 2026-11-08 — Zoom into any block (Plan 33 C1): ⌘⇧. shows only the list
  item, heading section or block at the caret (⌘-click on a bullet too),
  with a breadcrumb back; view state only, the note's Markdown never changes.

- 2026-11-10 — Robustness fixes from the holistic analysis (section 2),
  one commit each, no product change. Terminal: a multi-byte character
  split across two 4 KB PTY reads decodes whole (streaming decoder in
  `pty.rs`); `pty_write` only queues bytes for a per-session writer thread,
  so a big paste can no longer block the main thread. Agent CLI: each
  held-open stdin has its own lock and the map lock is never held across a
  write, so Stop no longer hangs behind a slow prompt. `window_bootstrap`
  reads the index generation from an atomic instead of the writer lock, so
  a note window opened during a backup no longer freezes the app. Chat:
  `withAgentRunLock` takes the turn's abort signal (Stop works while the
  turn is queued behind an automation; a late native lease is handed back)
  and shows a waiting notice after 300 ms. CLI writes and the capture inbox
  fsync before the rename; CLI temps stage in `.kore/tmp/`. Verified:
  agent-run-lock vitest, chat-provider browser test on Chromium, cargo
  test/clippy for the CLI, the UTF-8 decoder in a standalone crate,
  typecheck, oxfmt, rustfmt. Not run: the desktop crate (CI covers it).

- 2026-11-09 — Project cleanup pass, no feature change. Ran typecheck,
  lint, the Node vitest projects (3,566), cargo test/clippy/fmt on the
  non-desktop crates (308), knip, cargo machete, `pnpm audit`, a link check
  over the docs, the desktop build and the e2e smoke on master `c25d0a2`.
  Fixed what was certain (e2e smoke, Automations card width, two dead
  helpers, a deprecated query call, stale names and links in docs, the Vite
  JSON import, `.reflect` in the markdown skill). Verified: e2e 15/15,
  settings and automations browser tests on Chromium, graph-map test,
  typecheck, oxfmt. Not run: the desktop crate (CI covers it).

- 2026-11-09 — Quality refactor, no behavior change. Agent steps carry a
  `kind` and the `notePath` they touched, set in core by the Claude Code
  describer, so `chat-agent-steps.tsx` maps kind to icon and no longer
  switches on tool names; steps persisted before this are upgraded on load.
  Only subagent steps nest (the UI's `flatten` is gone), the dead lone-step
  case in `ChatAssistantPart` is removed, and every engine's `parseLine`
  returns a chunk list (`parseClaudeCliLine` removed). Verified: core
  vitest (2,563), chat browser tests on Chromium, typecheck and lint.

- 2026-11-08 — Quality refactor, no behavior change. `kore sources` policy
  moves to core: `headless/sync-sources.ts` resolves which connectors run,
  their `KORE_<SOURCE>_*` variables and defaults from `CONNECTORS`; the
  Rust side keeps only the flags and the `.reflect/sources.json` windows,
  and the indexer host's write permission is an explicit `Session` mode.
  The three bounded fetches (meta, oEmbed, data) share one request path in
  `src-tauri/src/capture_fetch.rs`, bringing `capture.rs` from 1,063 to 810
  lines. Verified: cargo test/clippy (cli), vitest headless + connectors,
  a real `kore sources` run (usage errors, failed fetch, window saved).

- 2026-11-07 — A pasted article link keeps the article's text in its
  `#link` card, a YouTube link its transcript. One shared article extractor
  in core, used by the extension too.

- 2026-11-07 — The chat shows what the Claude Code agent is doing: each
  tool call as a step (Read, Find files, Edit, MCP), subagents as cards
  with their own steps, failures and privacy blocks in red. Subagents
  enabled under the same deny rules.

- 2026-11-04 — `kore index` builds the index without the app: the core
  indexer bundled for Node, row writes through the new shared
  `crates/index-store`. 5,155 notes in 13.4 s, incremental rerun 0.3 s.

- 2026-11-02 — Every agent gets the vault's own rules. `kore guide` prints
  the vault's agent contract (`AGENTS.md`, else `CLAUDE.md`, at the root;
  withheld when private) and a live folder map; `--init` writes a starter
  `AGENTS.md` plus a `CLAUDE.md` that imports it, never overwriting. `kore
  mcp` gains a `vault_guide` tool and a `kore://guide` resource and puts the
  contract in its `initialize` instructions, so MCP agents (local or remote)
  and agents on a git clone follow the same file. In-app chat and routines
  (`loadAgentContext`) inject the contract after the soul, and when it
  exists its routing replaces the default `agents/` memory upkeep. The
  bundled graph skill now starts with `kore guide`. Verified: cargo test,
  clippy, fmt; vitest on the agent-profile and engine prompt suites.

- 2026-11-02 — Movable Details panels (design review, Notion direction):
  drag, move, hide and restore the Details sections, persisted in settings;
  the local graph opens as its own tab or beside the note. See "Movable
  Details panels" above. Next: Mario's pass on the Mac, then decide on
  embedding a section as a block.
- 2026-11-02 — Design review slice 4, Design System 2 phase 1 (PR #300): one set of status colors
  readable on every theme, one radius ramp driven by the Appearance corner setting, and
  contrast fixes on Paper, Light and dark indigo.
- 2026-11-02 — Design review slice 5, one date format (PR #305): a compact date everywhere
  but daily headings, recency labels in lists, date-and-time through one formatter, all
  following Settings → Date format.
- 2026-11-02 — Design review slice 6, a readable Graph view: fixed-size
  labels with a halo, revealed by zoom and placed without crowding; hubs
  grow with backlinks past the old 14-link cap and paint on top; dense maps
  fade their edges and ring their circles; the layout keeps sized circles
  from overlapping; the hover spotlight clears when the pointer leaves.
- 2026-11-02 — Design and frontend review, slice 3: a lighter boot (PR #301). Measured on a production build (dev bridge forced on, Chromium, the seeded dev vault), the JS fetched before the first editor paints, dev bridge excluded, went from 3,941 KB to 3,571 KB (-370 KB, -9.4%). Editor-visible time is unchanged within noise unthrottled (~930 ms, most of it the WASM index, not JS) and 2,870 → 2,672 ms at 4x CPU throttle. Moved off the boot path: the tag symbol icon table (179 KB, `tag-symbol-icons.gen.tsx`) loads when the first symbol is drawn (`TagSymbolGlyph`, a size-holding blank meanwhile); the All Notes and Tasks routes are lazy and prefetched 1.5 s after the shell mounts; a note's `collection` code fence loads the collection views on first use. Stays: the editor chunk (1.27 MB) is needed for today's note; its heaviest optional parts (CodeMirror via `@codemirror/language`, the HTML-paste pipeline parse5/rehype/hast-to-mdast, ~400 KB) are static imports inside Meowdown's single-file dist, so splitting them is a Meowdown change. Base UI + Radix both bundled is slice 4.
- 2026-11-02 — New notes are named in their tab while you type. A ⌘N note
  keeps its ULID placeholder path until the birth rename settles (5s of
  quiet, blur or teardown, and forever if the move is refused), and the tab
  strip and its list menu hardcoded "Untitled" for that path. The
  rename coordinator now publishes the saved title of a placeholder note to
  a small store (`editor/draft-titles.ts`), and `openNoteTabTitle` in core
  picks draft title, then the indexed title (an unauthored placeholder row
  reads "Untitled", never the ULID), then the filename stem. Found by the
  design review.

- 2026-11-01 — Design and frontend review (audit + six-slice plan in the
  project's Claude Doc "Kore: revisione design e frontend"). Slice 1, the
  note at the center: the Details rail no longer repeats the note's
  properties (the page edits them under the title; the side peek on All
  notes keeps them, since no page is open there), and note actions moved
  from the top of the rail to the bottom, so tasks, outline and the local
  graph are what the rail opens on. Same order on the daily rail. Loose
  frontmatter values made only of wiki links (`up: "[[X]]"`, `related:` lists
  of links) now infer as `relation`/`relations` instead of text, and the
  properties header and rail draw them as clickable links that open the
  note (clicking beside a link still opens the editor); both read the value
  through one core helper, `readWikiLinks`. A note with no type
  and no properties no longer shows an empty Type row: only "Add a type",
  revealed while the title is hovered or the control is focused/open
  (Mario's pick on 2026-11-01). Next:
  slice 2, a clean shell (empty rail on list views, duplicate "Open" list,
  tab shape, sidebar pop-in at boot).

- 2026-10-17 — MCP resources and prompts: every note is a `kore://note/…`
  resource (the app's deep link), `kore://today` and `kore://tasks`, three
  read-only prompts (daily review, weekly review, connect a note), and the
  CLI resolves frontmatter ids so copied app links read back.
- 2026-10-17 — Clean note previews. The All notes snippet (and every other
  surface reading `notes.preview`: search rows, recall, filtered search) no
  longer shows Obsidian leftovers: `parseNote` now also returns
  `previewText`, the plain text minus code/math/HTML blocks, HTML and `%%`
  comments, Templater `<% … %>` tags, inline Dataview `` `= …` `` queries and
  callout `[!type]` markers (`markdown/preview-noise.ts`). Search text is
  unchanged, so query code stays findable. `PROJECTION_VERSION` 27 rebuilds
  stored previews once; `PARSED_NOTE_VERSION` 8. Dataview and Templater stay
  unimplemented on purpose (Bases replace Dataview); this only hides noise.
  A note made only of a query now previews empty rather than as code.
- 2026-10-17 — Renamed everything a user sees or types from `reflect` to
  `kore`: the CLI binary (`kore`, so the MCP config runs
  `Kore.app/Contents/MacOS/kore … mcp`), its help and error prefix,
  `$KORE_GRAPH`, the per-graph agent skill (`kore-graph-<slug>`; a clean
  managed `reflect-<slug>` install is removed on install/uninstall),
  `.koreignore`, and `kore://` deep links (registered alongside `reflect://`,
  which still parses so pasted links keep working, but is never written).
  Kept on purpose, internal only: `reflect-*` crates and `@kore/*`
  packages, the `.reflect/` index directory, the `reflect-managed` skill
  marker, `kore-capture-host` and its `app.reflect.capture` native
  messaging id (tied to the browser extension), the iOS
  `reflect://record-audio` widget verb, CSS classes and storage keys.
- 2026-10-17 — Autonomous discovery run. Most Obsidian blockers from the
  2026-10-09 gap analysis are shipped; picked four slices: `reflect mcp`
  (this thread), Obsidian search operators, the full Obsidian callout set
  with folding, and new notes from a Base (each in its own thread and PR).
- 2026-10-14 — Daily stream scrolling with long days. Measured in the
  browser dev build on the Obsidian-shaped seed with 14 agent-log dailies
  (~700 lines each) under `Journal/Daily/` (a local seed tweak, not
  committed): scrolling 28,000 px back toward today blocked the main thread
  ~5.5 s (median of 3) and scrolling into the past ~2.3 s, with some passes
  re-reading and re-mounting the same days 300 to 1,400 times. Two causes in
  `daily-stream.tsx`: `keepMounted` followed the scroll index as well as the
  focused day, so a day growing from its 220 px estimate shifted the offset,
  which moved the window, which mounted more days (a feedback loop); and
  virtua's in-flight `pointer-events: none` on its container is inherited, so
  every scroll start and stop restyled all mounted editors. Now only the
  focused day ±1 is pinned (the rest is virtua's pixel range) and
  `.reflect-daily-stream > div` pins `pointer-events: auto`. After: ~0.07 s
  toward today, ~0.5 s into the past, 2 reads per pass (median of 9 runs).
  Typing in a long daily was already fine (~5 to 8 ms of JS per key). Not
  measured: WebKit/the native app on Mario's Mac.

- 2026-10-10 — Obsidian Bases: `.base` files open as live read-only views
  and `![[X.base#View]]` embeds render inside notes (see the section at the
  top).

- 2026-10-10 — Links to a heading land on it. Following `[[Note#Heading]]`
  (or `[[Note#Goals#Q4]]`, or a Markdown `Note.md#heading`) opens the note
  and scrolls to that heading with the caret on it; a bare `[[#Heading]]`
  scrolls the note it is written in. Core reads the fragment
  (`noteLinkHeading` in `packages/core/src/graph/note-reference.ts`; block
  refs `#^id` are not headings); the editor handle delegates to Meowdown's
  `revealHeading` and scrolls the heading element itself, because Meowdown's
  own scroll starts from the DOM selection and does nothing in an unfocused
  editor. A reveal for a note not yet mounted waits in
  `editor-handle-registry.ts` (5 s expiry). Closes P2 "heading links" of the
  Kore-vs-Obsidian gap analysis (86 links in Mario's vault). Verified by a
  browser test that scrolls an unfocused editor and a navigation test.

- 2026-10-10 — Obsidian vault profile: daily notes, attachments and new
  notes follow an adopted vault's `.obsidian` settings (see the section at
  the top). Closes P0 items 1, 2 and 4 of the Kore-vs-Obsidian gap analysis.

- 2026-10-09 — Performance at the size of a real vault (~5,150 notes). A
  deterministic Obsidian-shaped vault (`?seed=obsidian` in plain-browser dev,
  `apps/desktop/src/dev/seed-obsidian-vault.ts`: dailies, CRM, MOCs, nested
  frontmatter tags, aliases, path links, image embeds) and an opt-in bench
  over the real core pipeline and index schema
  (`KORE_BENCH=1 pnpm exec vitest run --project node apps/desktop/src/dev/vault-bench.test.ts`)
  found three hot spots, now fixed. Search: FTS5 `snippet()`/`highlight()`
  ran for every match before the limit; ranking now runs mark-free and a
  second query marks only the returned rows (`+rowid IN`, so MATCH is not
  re-run per row). Results are identical (checked on 28 queries); wasm query
  time 186 → 41 ms for "growth", palette per-key p50 179 → 41 ms, max
  668 → 89 ms. The CLI's `reflect search` got the same split. Graph: the
  layout's cutoff grid degraded to O(n²) in a dense cluster; a Barnes–Hut
  quadtree takes a step from ~174 to ~14 ms, and edges and circles paint
  in batched paths, paced while the layout settles, so main-thread long
  tasks in the first ~10 s of opening the map fell from 9.2 s to ~2 s.
  All notes: `listNotes` skipped tag-schema JSON parsing for columns that
  cannot hold one, 225 → 51 ms. Not done: first-index time (one-off,
  dominated by wasm apply in dev), lazy-loading the AI provider SDKs out of
  the boot chunk. WebKit is verified by CI, not locally.

- 2026-09-21 — Roadmap refreshed against v0.70.2: the 2026-08-30 Now list
  (all four items) is recorded as closed along with Plan 29, Plan 30 and
  split panes, and Now is now the AI-app-control thread, the four pending
  live checks, the iPhone device pass and the Meowdown patch debt. Order
  below the first item is left to the user rather than invented.
  `docs/ai-app-control.md` — cited here since 2026-09-15 but never
  committed — is rebuilt from the code at `9ee8d04`: the chat tools,
  the CLI surface, and the gaps (settings, views, automations, note
  lifecycle). Only slices 1, 2 and 7 carry numbers, the ones this file
  named; the rest is an unnumbered inventory. Docs only, no code changed.
  Brought forward to `d2c2506` on merge: slice 2 shipped in #237, so both
  files record it as closed and the tool count is fourteen.

- 2026-09-15 — The chat AI sees the tag icon set: a core icon catalog
  generated from the icon manifest, `list_tags` / `list_tag_icons` /
  `set_tag_icon` tools, a review card that writes through the Configure-tag
  writer on Accept. Unknown icon names can never be written. Verified: core
  + browser suites on both engines, `pnpm check`.
- 2026-09-15 — Reviewable patches in chat: `edit_note` proposes a body hunk
  the user reviews as a diff card and accepts (Enter) or rejects (Backspace);
  nothing written until accept, decision persisted with the turn, private
  notes refused live. Verified: core + browser suites on both engines,
  `pnpm check`.

- 2026-09-15 — Weekly review as an opt-in Settings → Agents template
  (never default-on). Same automations runner; customize in the existing
  dialog; enable/disable/edit after create. Markdown review note out.

- 2026-09-14 — Split panes part 2: columns of stacked panes, tab drag and
  keyboard moves between panes, rail toggles once per window, autofocus only
  in the active pane. Verified: `pnpm check`, Chromium + WebKit + node +
  core suites, dev-app run.
- 2026-09-14 — Split panes: N note columns per window with per-pane tab
  strips and history, ⌘-click opens a link in the neighbouring pane, ⌥⌘←/→
  switch panes. Router history moved to an external store to make it
  possible. Verified: `pnpm check`, targeted Chromium + WebKit suites, dev-app
  run.
- 2026-09-10 — Settings Close after switching pages: navigating between
  Settings groups replaces the current history entry instead of pushing, so
  one back leaves Settings. Bugbot on #203.
- 2026-09-10 — Agents moved from the sidebar into Settings. The workspace
  Agents route and strip tab are gone; Settings carries a dedicated Agents
  page (profiles, memory, automations, CLI skill). Palette "Agents" and the
  chat agent chip open that page. The Settings AI group is labelled AI so
  it does not sit next to a second Agents page. Verified: typecheck, targeted
  node + Chromium/WebKit browser tests, and a Vite preview create/activate of Riley.

- 2026-09-06 — Collection Notion chrome: tag pages default to a table,
  other layouts are addable named tabs (`collectionSavedViews` +
  `collectionActiveViewId`), Import/Export sit in `...`. All Notes
  without a tag unchanged. Verified: schema 37/37, view-model 6/6,
  collection browser suites 44/44 on Chromium and WebKit, `pnpm check`
  exit 0.
- 2026-09-06 — Cursor CLI chat: identical assistant snapshots from
  `cursor-agent` retries/flushes are no longer concatenated, and
  `WritableIterable is closed` after a real answer completes the turn
  instead of failing it. Verified: cursor-cli parser + stream tests.
- 2026-09-06 — Note Type field: a typed note's properties header (and the
  rail) lead with Type chips for each schema-bearing tag; removing a chip
  strips `#tag` from the body. Two typed tags both show; their fields still
  union with first-key-wins. Leading/trailing tag-only paragraphs hide
  under the properties so the hashtag is not duplicated — collapsed via a
  host stylesheet after a text-node check (CSS `:has` cannot see prose).
  `removeBodyTag` keeps newlines and skips code/wiki hits the indexer
  ignores. Verified: body-tag 21/21 node; tag-membership + editor hide 5/5
  chromium and webkit; `pnpm typecheck` exit 0.
- 2026-09-06 — All-notes masonry: body-less cards stretch to the row's
  tallest neighbor (`h-full` column flex, `min-h-64` floor) so they do not
  leave holes in engines without CSS masonry. Verified: all-notes screen
  30/30 on Chromium and WebKit; `pnpm typecheck` exit 0.
- 2026-09-06 — Collection tag-page chrome: `#tag` heading only, collection
  tools on every layout, header New note as `+`, masonry cards on an
  `auto-fill` grid so leftover width does not gap between cards. Verified:
  all-notes screen + collection-flow 38/38 chromium and webkit, `pnpm check`
  exit 0.
- 2026-09-04 — Collections daily loop, three slices on one branch
  (schema edits and rows from the table; tag page description + daily
  line to note; sort chains, any/all, side peek). TDR 0005 Amendment B.
- 2026-09-04 — Every tag is a collection: zero-property schema substituted
  at the collection surfaces (`EMPTY_TAG_TYPE`), CTA and typed glyph
  removed, fence and slash menu opened to all tags. TDR 0005 Amendment A.
- 2026-09-01 — Plan 29 V2a + V2b + T2: multiselect board lanes (per-card
  drop writes, list overlay), `group:` in the collection fence (applied by
  the embedded table), and formula columns (pure `evaluateFormula`,
  attached last, deterministic errors, I15's no-side-effects contract).
  Plan 29's slices complete.
- 2026-09-01 — Plan 29 V1b + T1: table row grouping (per-tag "Group by",
  board-lane shelves without rank-sort or empty lanes, saved-view
  `tableGroup`, keyboard nav mapped through the grouped order) and the
  created/updated/person/phone property types (created = creation-time
  frontmatter stamp, updated = view over indexed mtime with the `$updated`
  sort reroute, person = `#person`-scoped relation with initials disc,
  phone = tel text). v0.44.0 had shipped the first wave just before.

- 2026-08-30 — Default vault objects (Project, Person, Company, Meeting)
  seeded into brand-new vaults through the welcome note's first-run
  mechanism; dialog presets unified onto the same definitions. v0.41.0
  shipped just before (the tag page, schema dialog, task↔project link,
  and count badges all in one release).
- 2026-08-30 — Projects slice 2: open-task count badges on collection
  rows (table subject cell + board cards), one batched read sharing the
  slice-1 membership predicate. Slice 1 (#119) merged the same session.
- 2026-08-30 — Projects slice 1, from the project-management analysis the
  user approved: a task's own line linking `[[a note]]` makes it that
  note's task; every note's context rail gains the Tasks panel (own +
  linked, checkbox completes). Product principle recorded in the roadmap:
  no default routines, ever — user-created only, recommendations at most.
- 2026-08-30 — Collections slice 2, on the user's ask: the tag schema
  dialog redesigned — live views strip (Board/Calendar hints from the
  board's and calendar's own predicates, extracted to
  `lib/tags/schema-views.ts`), one-click starter presets on an empty
  schema, options as colored chips, the frontmatter key folded behind a
  chip, typed glyphs in the type picker. Tag page (#116) merged the same
  session.
- 2026-08-30 — Collections slice 1: the tag page (tag as title +
  breadcrumb, tab renamed `#tag`, schema gear in the header for typed
  tags, "Create a collection" CTA for untyped ones; All Notes untouched).
  Preceded by the state-of-collections analysis (capability real,
  discoverability the deficit) and the user's decision to build the
  recommendations, with the tag-as-page UX theirs. v0.40.0 shipped
  mid-session (docs pass + advisory cleanup).
- 2026-08-30 — Backlog-B third slice: list-all-tabs menu (B05b) and the
  graph local view (B03a) as ⌥click-to-focus — chosen over changing the
  primary click, which stays "open the note". v0.39.0 shipped mid-session
  (S3 + the first two polish slices). Only B05c (preview tabs) remains,
  gated on the user.
- 2026-08-30 — Backlog-B pass: tab drag-reorder (B05a), browser Clip to
  note (B04d, riding the existing capture-envelope pipeline with a new
  `in-app-browser` source), graph tag colors + search highlight (B03b/c).
  Audited B03/B04/B05 against the code first: B04's controls were already
  shipped; B03a parked as a user UX call.
- 2026-08-30 — Implemented Now 4, the S3-minimal durable runtime (TDR 0007):
  cross-window run lock, durable in-flight marker + launch recovery, Stop on
  a running routine, native scheduler tick. S3 pulled from Next to Now by
  user decision (with a backlog-B polish pass queued next); v0.38.0 shipped
  earlier in the session (recall + skills).
- 2026-08-30 — Implemented Now 3a (automatic vault recall in chat, #104)
  and Now 3b (user-taught skills under `agents/skills/`, catalog in the
  prompt, teaching routed through the pending-approval queue). Scope for
  item 3 sharpened with the user before building (recall first, both
  halves).

- 2026-08-30 — Implemented Now 2 (attachments off base64, protocol carve-out,
  conversation-delete sweep) and ran the never-run native memory benchmark on
  the current build (peak 515 MB bounded).
- 2026-08-30 — Implemented Plan 27 (MCP tools in read-only chat) behind the
  per-conversation Tools opt-in; privacy.md updated; tests green on both
  browser engines.
- 2026-08-30 — Grilling session with the user: app-first decided; S1/S2/S3
  deferred to Next; mobile confirmed as capture/read companion (remote control
  later); semantic search desktop-only; S5 stays later; agent memory work
  scoped to recall + skills; first item = read-mode MCP with approval.
  Roadmap rewritten as Now/Next/Later.
- 2026-08-30 — S4 re-scoped by decision: no first-party universal-search
  subsystem; the agent is the query planner over capabilities, I12's Resource
  store dropped (sync cursors survive, deferred to I16), R11 resolved.
- 2026-08-30 — Roadmap/spec review and doc restructure; risk register added.
  No application code changed.
