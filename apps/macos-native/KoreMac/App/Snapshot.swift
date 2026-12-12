import AppKit
import SwiftUI

/// CI and review screenshots: `-KoreSnapshot <dir>` walks Today, All notes,
/// Tasks and one note (`-KoreSnapshotNote <path>`) in light and dark, writes
/// `<mode>-<page>.png` of the window, then quits. Never on in normal use.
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
        window?.setContentSize(NSSize(width: 1280, height: 820))
        window?.center()
        print("[kore-mac] snapshot_window \(window?.windowNumber ?? 0)")
        var pages: [(String, MacRoute)] = [("today", .today), ("all", .allNotes), ("tasks", .tasks)]
        if let note { pages.append(("note", .note(note))) }
        if let folder = store?.notes.first(where: { !$0.folder.isEmpty })?.folder.split(separator: "/").first { pages.append(("folder", .folder(String(folder)))) }
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            for (name, route) in pages {
                go(route)
                try? await Task.sleep(for: .milliseconds(1500))
                if let window { Self.capture(window, to: dir.appendingPathComponent("\(mode)-\(name).png")) }
            }
            showsQuickOpen = true
            try? await Task.sleep(for: .milliseconds(1200))
            if let sheet = window?.attachedSheet ?? window { Self.capture(window ?? sheet, to: dir.appendingPathComponent("\(mode)-search.png")) }
            showsQuickOpen = false
            try? await Task.sleep(for: .milliseconds(600))
        }
        for (name, ms) in Perf.shared.summary().map({ ($0.name, $0.median) }) { print("[kore-mac] perf \(name) \(ms)") }
        NSApp.terminate(nil)
    }

    /// The window's frame view (title bar and toolbar included) as a PNG.
    static func capture(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("[kore-mac] snapshot \(url.lastPathComponent)")
    }
}
