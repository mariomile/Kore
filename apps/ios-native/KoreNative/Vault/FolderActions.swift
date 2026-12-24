import Foundation

/// A folder's own actions: rename, move and trash. The links into the folder
/// go with it, and so do those of its notes to what is outside.
extension Vault {
    /// Renames or moves `folder` to `destination` (both vault paths) and
    /// returns the notes whose links were rewritten.
    func moveFolder(_ folder: String, to destination: String) throws -> [String] {
        let clean = destination.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let name = (clean as NSString).lastPathComponent
        guard !folder.isEmpty, !clean.isEmpty, !name.hasPrefix("."), !clean.contains(".."), clean != folder,
              !clean.lowercased().hasPrefix(folder.lowercased() + "/") else { throw FileError.badName }
        return try relocate(folder, to: clean, taken: name)
    }

    /// Moves the folder to the vault's `.trash/`. Returns where it went.
    func trashFolder(_ folder: String) throws -> String {
        let trash = url(for: ".trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let stem = (folder as NSString).lastPathComponent
        var name = stem, n = 2
        while FileManager.default.fileExists(atPath: trash.appendingPathComponent(name).path) {
            name = "\(stem) \(n)"
            n += 1
        }
        try FileManager.default.moveItem(at: url(for: folder), to: trash.appendingPathComponent(name))
        Vault.wrote(url(for: folder))
        return ".trash/" + name
    }
}
