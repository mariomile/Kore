# Kore for Mac

A fully native Mac Kore: SwiftUI for the window, AppKit and TextKit 2 for
the editor, for macOS 27. It is the Mac sibling of `apps/ios-native` (Kore
Native for iPhone). The Tauri Mac app is the spec: same vault, same
features, the UX renewed only where native does better (the system's
sidebar and inspector panes with Liquid Glass, real menus and shortcuts,
Finder, the system text engine).

## What it shares

- **The vault**: plain Markdown in a folder you pick (an Obsidian vault
  opens as it is), written in place, atomically, with Kore's
  compare-before-write rule (#437).
- **The model code**: the iPhone app's `Vault/`, `Search/`, `Sync/` and the
  platform-free editor syntax files compile here in place (see
  `project.yml`). Nothing is copied. Those folders stay free of UIKit and
  SwiftUI; anything with a UI is written for the Mac in `KoreMac/`.
- **The index**: `.kore/index.sqlite`, when the Tauri app has written one
  (full-text search, backlinks, tags, tasks).
- **The design tokens**: `KoreMac/UI/MacTokens.swift` mirrors
  `design-system/tokens/` at the Mac's sizes; icons are Kore's Solar set.

## Run

```bash
brew install xcodegen          # once
cd apps/macos-native && xcodegen
scripts/heavy xcodebuild -project KoreMac.xcodeproj -scheme KoreMac -configuration Release \
  -derivedDataPath build build
open "build/Build/Products/Release/Kore Native.app" --args -KoreVaultPath /path/to/vault
```

A build you make yourself is a test build: only the DMG workflow marks an app
as released. It keeps its keys, the vault it opened last, its Kore Cloud pairing
and its sync record apart from those of the Kore installed on the same Mac
(`AppBuild`), so it syncs with no Kore Cloud until you pair it in Settings > Sync with a pairing
link. Without a team in its signature its keys belong to that one compile, so
the next one asks for the link again; one signed with a team goes on syncing
until you disconnect it there. The other settings are shared with the
installed Kore. A DMG held for the check by hand is a released build: it uses
the installed Kore's keys and Kore Cloud, so open it on a vault made for the
check (`-KoreVaultPath`).

`-KoreSnapshot <dir>` writes light and dark screenshots of the main pages
and quits (CI uses it). `korenativemac://today`, `//all`, `//tasks` and
`//open?path=<path>` navigate. Kore Cloud's sign-in page opens
`korenative://approve?url=&id=`, the scheme both apps answer.

## The install window

`dmg/` holds the window people see when they open the downloaded disk image:
`window.py` its measures, `draw.py` the background (the site's night sky) and
the disk's icon,
`build.py` the image itself (called by `macos-native-dmg.yml`).
