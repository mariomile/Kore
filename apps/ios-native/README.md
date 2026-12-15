# Kore Native (prototype)

A throwaway, fully native iPhone Kore (SwiftUI shell, TextKit 2 editor) built
to compare feel and timings with the Tauri iOS app. Not in CI; lives on its
own branch until Mario decides. Internal TestFlight builds go up with
`scripts/testflight.sh <version>` (next: 0.2.0): it raises the version, sets a
UTC date-based build number like the Tauri workflow, archives and uploads.

What it shares with Kore today:

- **The vault.** Plain Markdown files, read and written in place (atomic
  write, compare-before-write like #437: if the file changed under you, your
  edit goes to a conflict copy).
- **The index's rules.** The app keeps its own index of the vault in
  Application Support (`KoreNative/Vault/Index/`), since a synced vault brings
  none. It answers as `packages/core/src/indexing` does:
  `ci/index-fixture.ts` writes what Kore says of three made-up vaults, and
  `VaultIndexParityTests` holds the app to it. Run it again when those rules
  change.
- **The design tokens.** `UI/Theme.swift` mirrors `design-system/tokens/`,
  and the fonts are static cuts of the same InterVariable.

## Run

```bash
brew install xcodegen          # once
cd apps/ios-native && xcodegen
xcodebuild -project KoreNative.xcodeproj -scheme KoreNative -configuration Release \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
xcrun simctl install booted "build/Build/Products/Release-iphonesimulator/Kore Native.app"
# Point it at a vault on the Mac (the simulator can read host paths):
xcrun simctl launch --console booted app.kore.native.proto -KoreVaultPath /tmp/kore-bench-vault
```

Without `-KoreVaultPath` it uses `Documents/Vault` and seeds two notes.

## Timings

Every measurement prints `[kore-native] <name> <ms>` on the console and shows
in the gauge sheet (top left): `launch_to_list` (process start to list on
screen), `list_load`, `note_open` (tap to first frame of the note),
`keystroke` (key to the next runloop turn after layout), `save` (disk write).

Harness hooks: `xcrun simctl openurl booted 'korenative://open?path=<path>'`
opens a note like a tap; `korenative://report` prints median and p95.
