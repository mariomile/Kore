import Foundation

/// Puts the files the old app handed over into a vault here, without ever
/// writing over one: a new file is copied, the same file is left alone, and
/// a different one stays beside the vault's own under a name that says where
/// it came from. Running it again adds nothing.
enum TauriFiles {
    /// The vault-relative path of every file in a handed-over vault, but its
    /// chats, which go elsewhere.
    static func paths(in root: URL) throws -> [String] {
        try files(in: root).filter { !$0.hasPrefix(".kore/index.sqlite") && !$0.hasPrefix(".kore/chat-attachments/") }
    }

    /// Where a file of the old app goes here: its deleted notes to this
    /// app's trash, everything else to the path it had.
    private static func place(of path: String) -> String {
        let oldTrash = ".kore/trash/"
        return path.hasPrefix(oldTrash) ? ".trash/" + path.dropFirst(oldTrash.count) : path
    }

    static func count(in folder: URL) throws -> Int {
        FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) ? try files(in: folder).count : 0
    }

    private static func files(in folder: URL) throws -> [String] {
        let base = folder.path(percentEncoded: false)
        return try FileManager.default.subpathsOfDirectory(atPath: base).filter { path in
            let kind = try FileManager.default.attributesOfItem(atPath: (base as NSString).appendingPathComponent(path))[.type] as? FileAttributeType
            return kind == .typeRegular
        }
    }

    /// Returns the paths it wrote in the vault at `root`.
    @discardableResult
    static func bring(from folder: URL, into root: URL) throws -> [String] {
        let paths = try paths(in: folder)
        guard !paths.isEmpty else { return [] }
        // Copied aside and renamed into place, so a move cut short never
        // leaves half a note in the vault.
        let staging = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: root, create: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var written: [String] = []
        for path in paths {
            let source = folder.appending(path: path)
            if path == ConnectorSettingsStore.vaultFile, try mergeVaultSettings(source, into: root) { continue }
            guard let free = freePath(for: place(of: path), like: source, in: root) else { continue }
            let target = root.appending(path: free)
            let copy = staging.appending(path: UUID().uuidString)
            try FileManager.default.copyItem(at: source, to: copy)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: copy, to: target)
            written.append(free)
        }
        return written
    }

    /// Where `source` goes: its own path, or the first free name beside it;
    /// nil when the vault holds the same file already.
    private static func freePath(for path: String, like source: URL, in root: URL) -> String? {
        let name = path as NSString, ext = name.pathExtension
        let stem = ext.isEmpty ? path : name.deletingPathExtension
        var candidate = path, copies = 1
        while true {
            let here = root.appending(path: candidate).path(percentEncoded: false)
            if !FileManager.default.fileExists(atPath: here) { return candidate }
            if FileManager.default.contentsEqual(atPath: source.path(percentEncoded: false), andPath: here) { return nil }
            candidate = stem + (copies == 1 ? " (old Kore)" : " (old Kore \(copies))") + (ext.isEmpty ? "" : "." + ext)
            copies += 1
        }
    }

    /// `.kore.json` is one document of independent choices (pins, daily
    /// notes, each connected app): the ones this vault never made are filled in.
    /// False when there is nothing to merge with, or it can't be read.
    private static func mergeVaultSettings(_ source: URL, into root: URL) throws -> Bool {
        let target = root.appending(path: ConnectorSettingsStore.vaultFile)
        guard FileManager.default.fileExists(atPath: target.path(percentEncoded: false)),
              let here = try? ConnectorSettingsStore.readVaultFile(root: root),
              let old = try? ConnectorSettingsStore.readVaultFile(root: source.deletingLastPathComponent()) else { return false }
        let merged = here.merging(old) { mine, theirs in
            guard let mine = mine as? [String: Any], let theirs = theirs as? [String: Any] else { return mine }
            return mine.merging(theirs) { mine, _ in mine }
        }
        if !(merged as NSDictionary).isEqual(to: here) {
            try (JSONText.stringify(merged) + "\n").write(to: target, atomically: true, encoding: .utf8)
        }
        return true
    }
}
