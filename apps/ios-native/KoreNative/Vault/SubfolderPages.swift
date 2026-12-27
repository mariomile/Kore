import Foundation

/// The folders whose page also lists the notes of their subfolders: off unless
/// turned on for that folder, and remembered on this device by its path.
enum SubfolderPages {
    static let key = "kore.folder.withSubfolders"
    nonisolated(unsafe) static var defaults = UserDefaults.standard

    static func folders(in stored: String) -> Set<String> { Set(stored.split(separator: "\n").map(String.init)) }

    static func stored(_ folders: Set<String>) -> String { folders.sorted().joined(separator: "\n") }

    /// `folder` moved to `destination`, or went away (nil): its choice and its
    /// subfolders' go with it.
    static func moved(_ folder: String, to destination: String?) {
        let before = folders(in: defaults.string(forKey: key) ?? "")
        let after = Set(before.compactMap { path in
            guard path == folder || path.hasPrefix(folder + "/") else { return path }
            return destination.map { $0 + path.dropFirst(folder.count) }
        })
        if after != before { defaults.set(stored(after), forKey: key) }
    }
}
