import Foundation

/// A file made only to be sent: under a name of its own in the temporary
/// folder, and gone within the hour, which is longer than a share sheet takes
/// to copy it.
enum SentFile {
    private static let life: TimeInterval = 3600
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)

    static func write(_ data: Data, named name: String, in folder: URL = folder) throws -> URL {
        sweep(folder)
        let home = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let file = home.appendingPathComponent(name)
        try data.write(to: file, options: .atomic)
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(life))
            remove(file)
        }
        return file
    }

    static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    /// Kore just opened: nobody waits any more for what it sent before.
    static func clear() { Task.detached(priority: .background) { sweep(now: .distantFuture) } }

    /// Those whose hour is over.
    static func sweep(_ folder: URL = folder, now: Date = Date()) {
        for home in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let made = (try? home.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(made) > life { try? FileManager.default.removeItem(at: home) }
        }
    }

    /// `title` as a file's name: what a path can't hold as dashes.
    static func name(_ title: String, ending: String) -> String {
        let safe = title.replacingOccurrences(of: #"[\\/:]"#, with: "-", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return (safe.isEmpty ? "note" : safe) + "." + ending
    }
}
