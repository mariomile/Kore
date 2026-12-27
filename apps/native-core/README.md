# KoreCore

What Kore Native for iPhone and for Mac share below their screens: the vault
and its index, search, sync, the editor's text model, the AI chat behind its
page, connectors and memory.

It builds on Linux, so the logic gets its answer in minutes and without a Mac;
on a Mac the apps themselves compile and test the same files.

```bash
cd apps/native-core
swift build --build-tests
swift test --skip-build --parallel
```

Install `libsqlite3-dev` and `libxml2-dev` first, and run the tests as a normal
user: some lock a folder and expect the write to fail. CI does the same when a
push to a `claude/` branch touches the shared code
(`.github/workflows/native-core.yml`).

## Where the code is

`Sources/KoreCore` links to the files in `apps/ios-native/KoreNative`, and
`Tests` to those in `apps/ios-native/KoreNativeTests`. Edit them there: both
apps still compile the same files as part of their own target.

- A new file in `Vault`, `Search`, `Sync`, `EditorCore`, `Chat`, `Memory` or
  `Connectors` joins by itself.
- `Graph` is the map of the Mac app (`apps/macos-native/KoreMac/Graph`), linked
  as a folder: its drawing stays in that app.
- A file from `UI` or `Speed` joins with its own link in
  `Sources/KoreCore/UI` or `Speed`, once it draws nothing and knows no screen.
- A test joins with a link in `Tests`, once every type it names is in the core.

## What may live here

Code that runs without a screen. It may not name a view, a color or anything
of SwiftUI, UIKit or AppKit: the Linux build fails when it does.

What only an Apple system can do stays behind a name the core calls and each
system answers, such as `Keychain`, `Perf` or `TaskReminders`. The apps bring
the Apple half; `Sources/KoreCore/Linux` brings a small one, together with the
few parts of Foundation Linux lacks. Files of the shared folders that only
Apple can compile are named in `appleOnly` in `Package.swift`. That list only
gets shorter: split a file so its plain half compiles everywhere before you add
one.

`Linux/` holds the system modules (`Accelerate`, `CryptoKit`, `Network`,
`os`, `SQLite3`, `libxml2`) under Apple's names, with only what the core uses.

A green run here is about the logic. Speed, the keyboard, the look, iCloud and
a disk that ignores capitals are checked in the apps.
