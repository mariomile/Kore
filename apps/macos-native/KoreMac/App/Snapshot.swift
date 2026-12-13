import AppKit
import SwiftUI

/// CI and review screenshots: `-KoreSnapshot <dir>` walks Today, All notes,
/// Tasks and one note (`-KoreSnapshotNote <path>`) in light and dark, writes
/// `<mode>-<page>.png` of the window, then quits. Never on in normal use.
extension Notification.Name {
    static let koreSnapshotSettings = Notification.Name("kore.mac.snapshotSettings")
}

extension MacSession {
    func snapshotIfAsked() async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-KoreSnapshot"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let note = args.firstIndex(of: "-KoreSnapshotNote").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        try? await Task.sleep(for: .seconds(2))
        NSApp.activate()
        let window = NSApp.windows.first { $0.isVisible && $0.contentView != nil }
        let visible = window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        window?.setFrame(NSRect(x: visible.minX, y: visible.minY, width: min(1280, visible.width), height: min(820, visible.height)), display: true)
        print("[kore-mac] snapshot_window \(window?.windowNumber ?? 0) screen \(visible) frame \(window?.frame ?? .zero)")
        var pages: [(String, MacRoute)] = [("today", .today), ("all", .allNotes), ("tasks", .tasks), ("graph", .graph), ("chat", .chat)]
        if let note { pages.append(("note", .note(note))) }
        if let folder = store?.notes.first(where: { !$0.folder.isEmpty })?.folder.split(separator: "/").first { pages.append(("folder", .folder(String(folder)))) }
        // A type's collection: its table view, then its board (the CI vault's `project`).
        if store?.type("project") != nil { pages += [("type", .type("project")), ("graph", .graph), ("board", .type("project"))] }
        // The boards (the CI vault's Boards/Launch.canvas).
        if FileManager.default.fileExists(atPath: store?.vault.url(for: "Boards/Launch.canvas").path ?? "") {
            pages += [("canvases", .canvases), ("canvas", .canvas("Boards/Launch.canvas"))]
        }
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            for (name, route) in pages {
                if name == "type" || name == "board" {
                    UserDefaults.standard.set(name == "board" ? "board" : "all", forKey: "kore.type.activeView.project")
                }
                go(route)
                if route == .chat, chat.isEmpty, let store {
                    // The demo engine (-KoreDemoChat) answers with no key.
                    chat.send("What's on my plate today?", vault: store.vault) { _ in }
                    try? await Task.sleep(for: .seconds(6))
                }
                try? await Task.sleep(for: .milliseconds(1500))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-\(name).png")) }
            }
            if let note, let summary = store?.notes.first(where: { $0.path == note }) {
                // The rail's "Ask about this note", as a press leaves it.
                go(.note(note))
                let kept = chat.current.id
                chat.newChat()
                chat.attached = [summary]
                askingOn = "note:" + note
                try? await Task.sleep(for: .milliseconds(1500))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-ask.png")) }
                askingOn = nil
                chat.open(kept)
            }
            showsQuickOpen = true
            try? await Task.sleep(for: .milliseconds(1200))
            if let shown = window?.attachedSheet ?? window { Self.capture(shown, to: dir.appendingPathComponent("\(mode)-search.png")) }
            showsQuickOpen = false
            try? await Task.sleep(for: .milliseconds(600))
            // Settings (⌘,), its own window.
            NotificationCenter.default.post(name: .koreSnapshotSettings, object: nil)
            try? await Task.sleep(for: .milliseconds(1500))
            if let settings = NSApp.windows.first(where: { $0.isVisible && $0 !== window && $0.contentView != nil && $0.frame.width > 200 }) {
                Self.capture(settings, to: dir.appendingPathComponent("\(mode)-settings.png"))
                settings.close()
            }
        }
        for (name, ms) in Perf.shared.summary().map({ ($0.name, $0.median) }) { print("[kore-mac] perf \(name) \(ms)") }
        NSApp.terminate(nil)
    }

    /// The window as the screen shows it, Liquid Glass and sheets included:
    /// `screencapture` of the window by its number. An offscreen `cacheDisplay` cannot draw
    /// glass (it comes out as a flat placeholder), so it is only the fallback.
    static func capture(_ window: NSWindow, to url: URL) {
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        try? shot.run()
        shot.waitUntilExit()
        if !FileManager.default.fileExists(atPath: url.path), let view = window.contentView?.superview ?? window.contentView,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        print("[kore-mac] snapshot \(url.lastPathComponent)")
    }
}
