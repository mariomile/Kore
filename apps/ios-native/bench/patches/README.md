# The share sheet, as Tauri's

KoreShare compiles the Tauri extension's own files (`apps/desktop/src-tauri/gen/apple/ShareExtension`). Only two files are Native's: `CaptureInbox.swift` (where a share is saved) and `ShareViewController.swift` (how the sheet opens). A share waits in the App Group (`ShareInbox`) and goes into the vault at once, or when the app opens if the extension was stopped. The Markdown is the one `placed-capture.ts` and `file-capture.ts` write.

Two differences are on purpose: an X post shared as words around its address is saved as the post (Tauri saves the words), and Word or zip files are not offered, as in Tauri.

`share-compare/` is the small app that shows the two sheets side by side: it holds Tauri's extension as it is and shares one of each kind. `xcodegen`, then run its `Compare` scheme with `TEST_RUNNER_SHOTS`, `TEST_RUNNER_SCHEME` (light or dark) and `TEST_RUNNER_VAULT` (a synthetic vault), and Kore Native installed. `.github/workflows/ios-native-share.yml` runs it.
