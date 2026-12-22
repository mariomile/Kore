# KoreCore

What Kore Native for iPhone and for Mac share below their screens: the vault
and its index, search, sync, the editor's text model, connectors and memory.

```bash
cd apps/native-core
swift build --build-tests
swift test --skip-build --parallel
```

On Linux install `libsqlite3-dev` and `libxml2-dev` first, and run the tests
as a normal user: some lock a folder and expect the write to fail. CI does the
same on every push (`.github/workflows/native-core.yml`), without a Mac.

## Where the code is

`Sources/KoreCore` links to the files in `apps/ios-native/KoreNative`, and
`Tests` to those in `apps/ios-native/KoreNativeTests`. Edit them there: both
apps still compile the same files as part of their own target.

- A new file in `Vault`, `Search`, `Sync`, `EditorCore`, `Memory` or
  `Connectors` joins by itself.
- A file from `UI` joins with its own link in `Sources/KoreCore/UI`, once it
  draws nothing and knows no screen.
- A test joins with a link in `Tests`, once every type it names is in the core.

## What may live here

Code that runs without a screen. It may not name a view, a color or anything
of SwiftUI, UIKit or AppKit: the Linux build fails when it does.

What only an Apple system can do stays behind a name the core calls and each
side answers, such as `Keychain`, `Perf` or `TaskReminders`. The Apple files
are in `appleOnly` in `Package.swift`; their Linux stand-ins are in
`Sources/KoreCore/Linux`. That list only gets shorter: split a file so its
plain half compiles everywhere before you add one.

`Linux/` holds the system modules Linux lacks (`CryptoKit`, `os`, `Network`),
under the same names and with only what the core uses.

A green run here says the logic is right. It says nothing about speed, the
keyboard or the look: those are checked in the apps.
