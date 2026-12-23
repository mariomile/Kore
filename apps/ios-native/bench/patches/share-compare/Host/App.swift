import SwiftUI

/// Holds Tauri's share extension, built from its own sources, for a side by
/// side with Kore Native. Publishes the note list Tauri's app would.
@main struct HostApp: App {
    init() {
        guard let vault = ProcessInfo.processInfo.environment["VAULT"], let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.app.kore.dev") else { return }
        var notes: [[String: Any]] = [], counts: [String: Int] = [:]
        let root = URL(fileURLWithPath: vault)
        for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)! where url.pathExtension == "md" {
            let path = String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
            if path.hasPrefix("daily/") { continue }
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let title = text.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? url.deletingPathExtension().lastPathComponent
            notes.append(["path": path, "title": title, "mtime": mtime.timeIntervalSince1970 * 1000])
            var folder = (path as NSString).deletingLastPathComponent
            while !folder.isEmpty { counts[folder, default: 0] += 1; folder = (folder as NSString).deletingLastPathComponent }
        }
        notes.sort { $0["mtime"] as! Double > $1["mtime"] as! Double }
        let list: [String: Any] = ["version": 1, "notes": notes, "folders": counts.map { ["path": $0.key, "count": $0.value] }, "newNoteFolder": "notes"]
        try! JSONSerialization.data(withJSONObject: list).write(to: group.appendingPathComponent("share-targets.json"))
    }
    var body: some Scene {
        WindowGroup {
            if let sheet = ProcessInfo.processInfo.environment["OPEN"] { Opener(sheet: sheet) } else { SharePage() }
        }
    }
}
