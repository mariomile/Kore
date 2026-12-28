import Foundation

/// A file made only to be sent: under a name of its own in the temporary
/// folder, and gone within the hour, which is longer than a share sheet takes
/// to copy it.
enum SentFile {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)

    static func write(_ data: Data, named name: String, in folder: URL = folder, lasting life: Duration = .seconds(3600)) throws -> URL {
        let home = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let file = home.appendingPathComponent(name)
        try data.write(to: file, options: .atomic)
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: life)
            remove(file)
        }
        return file
    }

    static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    /// Kore just opened, or is about to quit: nobody waits for what it sent.
    static func clear(_ folder: URL = folder) { try? FileManager.default.removeItem(at: folder) }

    /// `title` as a file's name: what a path can't hold as dashes.
    static func name(_ title: String, ending: String) -> String {
        let safe = title.replacingOccurrences(of: #"[\\/:]"#, with: "-", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return (safe.isEmpty ? "note" : safe) + "." + ending
    }
}
