# The share sheet, as Tauri's

`share-sheet-kn-share.patch` is the work of 2026-12-18 (local branch `kn-share`, 4fc51190e and ecaffed2f), not merged into the app. `git am apps/ios-native/bench/patches/share-sheet-kn-share.patch` applies cleanly to this branch. It was built and tested only on top of the 0.3.28 branch (fe0504ec0), which is not here yet, so build it first. Its `CHANGELOG.md` lines for the sheet are not in the patch; write them when it lands.

**What it does.** KoreShare compiles the Tauri extension's own files (`apps/desktop/src-tauri/gen/apple/ShareExtension`). Only two files are Native's: `CaptureInbox.swift` (where a share is saved) and `ShareViewController.swift` (how the sheet opens). A share waits in the App Group (`ShareInbox`) and goes into the vault at once, or when the app opens if the extension was stopped. The Markdown is the one `placed-capture.ts` and `file-capture.ts` write. The capture inbox is part of it.

**Checked.** 52 tests of the five share suites after the first commit; after the second, the 21 of `ShareInboxTests` and `SharedItemsTests`. Side by side on the simulator in light mode: pixel-identical for an X post, a link, a photo and a PDF, and each of them, plus plain text, saved to today's note.

**Open.**
- Real dark mode: the first dark run came out light. `Compare.swift` now sets the appearance itself, but has not run since.
- Saving to a note and to a folder from the real sheet. Covered by unit tests only.
- An independent review: started, then stopped before any finding.
- Plain text shared by another app came out as archive bytes instead of its words. Fixed in the second commit (`SharedItems.plainText`) and seen working. The shipped extension reads text the same way, so it probably has the fault.
- An X post shared as words around its address is saved as the post; Tauri saves the words. Kept on purpose.
- Other file types (Word, zip) are no longer offered, as in Tauri.

`share-compare/` is the small app used for the comparison: it holds Tauri's extension as it is and shares one of each kind. `xcodegen`, then run its `Compare` scheme with `TEST_RUNNER_SHOTS`, `TEST_RUNNER_SCHEME` (light or dark) and `TEST_RUNNER_VAULT` (a synthetic vault), and Kore Native installed.
