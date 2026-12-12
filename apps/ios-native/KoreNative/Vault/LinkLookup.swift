import Foundation

/// A `[[link]]` the note list has no claim for, answered from the files on
/// disk (Tauri #968): while a vault is first read the list is still empty
/// or partial, and a miss then must never make an empty copy of a note
/// that is already there.
enum LinkLookup: Equatable {
    /// One note is named after the target.
    case found(String)
    /// More than one note is: Kore opens the first by path and creates nothing.
    case ambiguous([String])
    /// A matching note is an iCloud placeholder not yet on this device:
    /// unavailable, never missing. Its vault path (without `.icloud`).
    case placeholder(String)
    case missing
}

extension Vault {
    /// Notes whose file name is `target` (case-folded, any folder), the
    /// templates folder left out. Reads no note: the file listing only.
    func lookupNoteFile(named target: String, templates: String = "templates") -> LinkLookup {
        let key = Self.foldedName(target)
        guard !key.isEmpty else { return .missing }
        let templatePrefix = templates.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/"
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else { return .missing }
        let rootPath = root.standardizedFileURL.path
        var found: [String] = []
        var placeholders: [String] = []
        for case let url as URL in walker {
            let name = url.lastPathComponent
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            let folder = (path as NSString).deletingLastPathComponent
            // Hidden folders (`.kore`, `.obsidian`, `.git`, `.trash`) hold no notes.
            if name.hasPrefix("."), !name.hasSuffix(".md.icloud") {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { walker.skipDescendants() }
                continue
            }
            if (path.lowercased() + "/").hasPrefix(templatePrefix) { continue }
            if name.hasPrefix("."), name.hasSuffix(".md.icloud") {
                // The legacy stub `.Name.md.icloud` stands for `Name.md`.
                let real = String(name.dropFirst().dropLast(".icloud".count))
                if Self.foldedName((real as NSString).deletingPathExtension) == key {
                    placeholders.append(folder.isEmpty ? real : folder + "/" + real)
                }
                continue
            }
            guard name.lowercased().hasSuffix(".md"), Self.foldedName((name as NSString).deletingPathExtension) == key else { continue }
            // A dataless file (the modern placeholder) is not readable yet.
            let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
            if let status, status == .notDownloaded { placeholders.append(path) } else { found.append(path) }
        }
        if let first = placeholders.sorted().first { return .placeholder(first) }
        let sorted = found.sorted()
        if sorted.count == 1 { return .found(sorted[0]) }
        return sorted.isEmpty ? .missing : .ambiguous(sorted)
    }

    /// A name as links compare it: case- and accent-folded, trimmed.
    static func foldedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// What a tapped `[[link]]` does (Tauri #968's resolveOrCreateNote).
enum LinkOpening: Equatable {
    case open(String)
    /// A matching note is still in iCloud: download it, then open it.
    case download(String)
    /// The first read of the vault is not done: a miss proves nothing yet.
    case notYet
    case create

    /// `listed` is the note list's own answer; `onDisk` the file listing's.
    static func plan(listed: String?, onDisk: LinkLookup, firstReadDone: Bool) -> LinkOpening {
        if let listed { return .open(listed) }
        switch onDisk {
        case .found(let path): return .open(path)
        case .ambiguous(let paths): return .open(paths[0])
        case .placeholder(let path): return .download(path)
        case .missing: return firstReadDone ? .create : .notYet
        }
    }

    /// The notice for a miss while the vault is first read.
    static func notYet(_ title: String) -> String {
        "Kore is still preparing your notes. Try “\(title)” again in a moment."
    }
}
