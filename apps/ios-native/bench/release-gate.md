# Kore Native release gate

Every Native build runs this gate. `scripts/testflight.sh` refuses to upload unless it passed on exactly the code being shipped. `scripts/gate-stamp.sh` hashes the commit plus every uncommitted change under `apps/ios-native`, ignoring only the two version lines the upload writes. Any edit made after a pass voids it.

```bash
apps/ios-native/scripts/release-gate.sh
```

Commit first, then run the gate, then upload. The gate uses the agreed simulator, one test at a time, and shuts it down at the end.

## End to end, on every build

From 0.3.30 (Mario, 2026-12-18: "devi fare i test end-to-end sull'app vera [...] altrimenti non devi più rilasciare nulla") no build uploads without it, beside the quick or the full gate:

```bash
apps/ios-native/scripts/e2e-gate.sh
```

It builds Release with the rights a TestFlight build holds (`scripts/app-group.entitlements`) and uses it as a person does, on a made-up vault in the app's own Documents, in light and dark (`KoreNativeUITests/EndToEndTests.swift`): typing in today, changing day, search, a long note to its end, a recording from a link, a pasted X link, and the real share sheet from Safari (a link, an X post with its photo into a picked note, the same post twice, a new note in a folder). In the simulator the share sheet can reach the app's files, on an iPhone it cannot: the tests close the vault while it saves, so the share has to come through the shared inbox. It reads example.com and one X post from the web. A pass prints a table and writes `build-e2e.stamp`.

`testflight.sh` also reads the exported app itself: the app, the share sheet and the widgets must each hold the App Group and their app identifier (the keychain), or nothing is sent.

## Quick gate between full passes

From 0.3.27 (Mario, 2026-12-17, card "Carico le build Native con il controllo rapido, e quello completo una volta al giorno?": "Sì, controllo rapido"), a batch of fixes ships after the quick gate instead of the full one:

```bash
apps/ios-native/scripts/quick-gate.sh
```

It runs in about 15 minutes: tokens and the design-system ratchet, the sync and save suites, the editor keys, the tests of every file changed since the last full pass (`Foo.swift` brings `FooTests`), then Daily, the caret in a long note and long property values in light and dark. A pass writes `build-quick.stamp`. `testflight.sh` uploads on a full pass of this exact code, or on a quick pass of it when `build-gate.full` (written by every full pass) names a commit this one grows from, less than 24 hours old. The full gate (Settings reach, every suite, perf budgets) runs once a day.

## What it checks

| # | Check | Where | Fails when |
|---|---|---|---|
| 1 | Pairing end to end on a fake Kore Cloud (a real HTTP Worker on 127.0.0.1) | `KoreNativeTests/PairingFlowTests` | The link Tauri's Add iPhone makes (`kore://pair?url=<form-encoded>&code=<48 hex>`) doesn't parse in each of its pasted forms: inside text, in quotes or brackets, wrapped over lines, upper case. Also when connect, the first pull or disconnect fails, or the device is still in `/devices` afterwards (Worker 0.8.8). Also when an older Worker (401) blocks the local disconnect, a dead Worker holds Disconnect up, or a folder opened from Files deletes anything on its first sync. |
| 2 | Sync suites | `MoveSync`, `SyncSafety`, `BackgroundSync`, `CloudFileSync`, `VaultSwitchSync`, `DeletionHold`, `SyncRow` | Any test fails |
| 3 | Editor suites | `EditorKeys`, `EditorUIRowsA`, `EditorUIRowsB`, `EditorIME`, `CollectionFence`, `EditorContent` | Any test fails |
| 4 | Fuzzers, and every other suite in `KoreNativeTests` | `EditorFuzz`, `FuzzShrink`, all the rest | Any test fails |
| 5 | Settings reach, light then dark | `KoreNativeUITests/ReachTests` | See below |
| 6 | Perf budgets, on the synthetic 5k vault | `scripts/perf-gate.sh`, `bench/perf-budgets.json` | A median (best of two attempts) is over its budget: launch, note open, search, scroll, typing, memory, CPU. A timing over its budget still passes when the last green build, measured in the same run on the same Mac, is over it too and this one is at most 5% slower; both numbers are printed. Budgets never rise. See [instant.md](instant.md) |

Check 5 covers Settings home, then each page: Sync, AI in Kore, Connect Agents (with Memory and the Connect Claude sheet), Connected apps, Appearance, Writing, About Kore, and Vault. It scrolls each one to the bottom. It fails if the last row ends under the floating tab bar, or if that row doesn't take a tap. It also checks that the Sync page's Kore Cloud card opens its join steps with a working Paste button. A screenshot of each page's bottom goes to `$TMPDIR/kore-native-gate/shots/gate-<page>-<scheme>.png`.

## Why it exists

Build 0.3.15 shipped with two bugs:

- The Sync page couldn't scroll to Connect GitHub. On every List page, the last rows sat under the tab bar.
- A pasted pairing link was refused.

No test opened those pages or pasted a link. The gate opens and pastes them on every build.

## One-time overrides

- **0.3.24, 2026-12-16: check 6 (speed) skipped once.** Mario chose "Sì, carica ora" for "Carico la 0.3.24 adesso, saltando il controllo di velocità per questa volta?". Checks 1 to 5 passed on this app code (commit 2a09fd6d5: 532 unit tests, settings reach in light and dark). The last speed run failed on one timing: typing in the 300 KB note, 95th percentile frame, 45.7 ms against a budget of 45.0, with 0.3.23 at 43.8 in the same run. Four earlier runs each stopped on timings that moved from run to run. Measured in turns, the two builds are level: typing 24 runs each, search 264 searches each (median about 24 ms). The next build passes all six checks.
