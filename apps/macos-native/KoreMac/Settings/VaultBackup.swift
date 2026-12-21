import Foundation

/// A whole vault in one zip, and a zip opened back as a new vault, never over
/// one that exists (Tauri's `src-tauri/src/db/backup.rs`). Restore reads
/// three kinds of archive:
/// - **Kore app (Tauri)**: the vault's files at the root, `.kore/backup.json`
///   (`{version: 1, automations}`) and a snapshot of `.kore/index.sqlite`
///   holding the saved chats, their files under `.kore/chat-attachments/`.
/// - **Kore Native**: the vault's files at the root and
///   `.kore/native-backup/` with the saved chats (one JSON file each), their
///   photos and files, and the vault's automations (`manifest.json`).
/// - **Earlier Native backups**: the vault's folder zipped whole by Finder's
///   `ditto --keepParent`, notes only.
/// Chats come back into the chat history; automations come back paused and
/// bound to the restored vault, to be reviewed before they run again.
enum VaultBackup {
    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// What a restore brought back, for the caller to adopt.
    struct Restored {
        let root: URL
        let conversations: [Conversation]
        let routines: [Routine]
    }

    static let tauriManifest = ".kore/backup.json"
    static let tauriDatabase = ".kore/index.sqlite"
    static let tauriAttachments = ".kore/chat-attachments/"
    static let nativeFolder = ".kore/native-backup"
    static let maxEntries = 100_000

    private struct NativeManifest: Codable {
        var version = 1
        var routines: [Routine]
    }

    // MARK: Export

    /// Writes the vault at `root` to `target`: every file but `.git` and
    /// Kore's index, plus the saved chats with their photos and files, and
    /// the vault's automations. Refuses a target inside the vault and a
    /// linked file, as Tauri does.
    static func export(_ root: URL, to target: URL, conversations: [Conversation], routines: [Routine],
                       image: (String) -> Data? = ChatImages.data, file: (ChatFileRef) -> Data? = ChatFiles.data) throws {
        let vault = root.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let parent = target.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        if parent == vault || parent.hasPrefix(vault.hasSuffix("/") ? vault : vault + "/") {
            throw Failure("Save the backup outside the vault folder.")
        }
        if let link = firstLink(in: root, skip: [".git", ".kore"]) { throw Failure("The backup can’t include the linked file \(link).") }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appending(path: "kore-backup-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        let extra = staging.appending(path: nativeFolder)
        for folder in ["chats", "images", "files"] { try fm.createDirectory(at: extra.appending(path: folder), withIntermediateDirectories: true) }
        let encoder = JSONEncoder()
        try encoder.encode(NativeManifest(routines: routines)).write(to: extra.appending(path: "manifest.json"))
        for conversation in conversations {
            try encoder.encode(conversation).write(to: extra.appending(path: "chats/\(conversation.id.uuidString).json"))
            for message in conversation.messages {
                for name in message.images ?? [] where !name.contains("/") {
                    try image(name)?.write(to: extra.appending(path: "images/\(name)"))
                }
                for ref in message.files ?? [] where !ref.file.contains("/") {
                    try file(ref)?.write(to: extra.appending(path: "files/\(ref.file)"))
                }
            }
        }
        // Written beside the target, then moved over it: a failed export
        // never leaves half a zip under the chosen name.
        let partial = target.deletingLastPathComponent().appending(path: ".\(target.lastPathComponent).\(UUID().uuidString).partial")
        defer { try? fm.removeItem(at: partial) }
        guard zip(["-r", "-q", "-X", partial.path(percentEncoded: false), ".kore"], in: staging) == 0 else {
            throw Failure("The backup could not be written.")
        }
        // 12 is zip's "nothing to do": a vault with no files yet.
        let files = zip(["-r", "-q", "-X", partial.path(percentEncoded: false), ".", "-x", ".git", ".git/*", ".kore", ".kore/*"], in: root)
        guard files == 0 || files == 12 else { throw Failure("The vault’s files could not be added to the backup.") }
        // Read as a restore reads it: a backup that could not come back
        // (too many files) fails now, not the day it is needed.
        _ = try listing(partial)
        if fm.fileExists(atPath: target.path(percentEncoded: false)) {
            _ = try fm.replaceItemAt(target, withItemAt: partial)
        } else {
            try fm.moveItem(at: partial, to: target)
        }
    }

    /// The first linked file under `root` (vault-relative), outside `skip`.
    private static func firstLink(in root: URL, skip: Set<String> = []) -> String? {
        let base = root.standardizedFileURL.path(percentEncoded: false)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return nil }
        for case let url as URL in walker {
            let path = String(url.standardizedFileURL.path(percentEncoded: false).dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if skip.contains(path) { walker.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { return path }
        }
        return nil
    }

    // MARK: Restore

    /// Opens `archive` as a new vault in `parent`, named after the backup
    /// (with a number when the name is taken). Nothing is written outside
    /// that new folder but the chats' photos and files; an archive that
    /// climbs out of it, holds a link or isn't a Kore backup leaves nothing.
    /// Chats whose id is in `known` are already in the history: they are
    /// left out, their files not copied again.
    static func restore(_ archive: URL, into parent: URL, sink: ChatFileSink = .live, known: Set<UUID> = []) throws -> Restored {
        let entries = try listing(archive)
        let fm = FileManager.default
        let staging = parent.appending(path: ".kore-restoring-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        guard ditto(["-x", "-k", archive.path(percentEncoded: false), staging.path(percentEncoded: false)]) == 0 else {
            throw Failure("The backup could not be opened.")
        }
        if firstLink(in: staging) != nil { throw Failure("The backup holds a link, which Kore never writes.") }
        let stem = name(of: archive)
        // Of Kore's own folder, a backup carries only what restoring reads.
        func onlyKore(_ allowed: (String) -> Bool) throws {
            if let stray = entries.first(where: { ($0 == ".kore" || $0.hasPrefix(".kore/")) && !allowed($0) }) {
                throw Failure("The backup holds an unsafe entry: \(stray)")
            }
        }
        if entries.contains(tauriManifest) {
            try onlyKore { [".kore", tauriManifest, tauriDatabase, String(tauriAttachments.dropLast())].contains($0) || $0.hasPrefix(tauriAttachments) }
            return try restoreTauri(staging, entries: entries, into: parent, name: stem, sink: sink, known: known)
        }
        if entries.contains(nativeFolder + "/manifest.json") {
            try onlyKore { $0 == ".kore" || $0 == nativeFolder || $0.hasPrefix(nativeFolder + "/") }
            return try restoreNative(staging, into: parent, name: stem, sink: sink, known: known)
        }
        // An earlier Native backup: one folder, the vault, zipped whole.
        let tops = Set(entries.compactMap { $0.split(separator: "/").first.map(String.init) }).subtracting(["__MACOSX"])
        guard tops.count == 1, let top = tops.first, entries.contains(where: { $0.hasPrefix(top + "/") }) else {
            throw Failure("This file isn’t a Kore backup.")
        }
        let root = try place(staging.appending(path: top), in: parent, name: top)
        return Restored(root: root, conversations: [], routines: [])
    }

    private static func restoreTauri(_ staging: URL, entries: [String], into parent: URL, name: String, sink: ChatFileSink, known: Set<UUID>) throws -> Restored {
        guard let data = try? Data(contentsOf: staging.appending(path: tauriManifest)),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure("The backup’s manifest can’t be read.")
        }
        guard manifest["version"] as? Int == 1 else { throw Failure("This backup comes from a newer Kore. Update Kore Native to restore it.") }
        // Read before the vault takes its place: chats that can't be read
        // fail the restore instead of going missing from it.
        guard entries.contains(tauriDatabase), let conversations = TauriChats.read(root: staging, sink: sink, skipping: known) else {
            throw Failure("The backup’s saved chats can’t be read.")
        }
        let root = try place(staging, in: parent, name: name)
        let routines = (manifest["automations"] as? [[String: Any]] ?? []).compactMap { entry -> Routine? in
            var entry = entry
            entry["id"] = UUID().uuidString
            entry["graphRoot"] = root.standardizedFileURL.path
            entry["enabled"] = false
            return TauriSettingsImport.routine(entry).map(paused)
        }
        return Restored(root: root, conversations: conversations, routines: routines)
    }

    private static func restoreNative(_ staging: URL, into parent: URL, name: String, sink: ChatFileSink, known: Set<UUID>) throws -> Restored {
        let extra = staging.appending(path: nativeFolder)
        let decoder = JSONDecoder()
        guard let manifest = try? decoder.decode(NativeManifest.self, from: Data(contentsOf: extra.appending(path: "manifest.json"))) else {
            throw Failure("The backup’s manifest can’t be read.")
        }
        guard manifest.version == 1 else { throw Failure("This backup comes from a newer Kore. Update Kore Native to restore it.") }
        let fm = FileManager.default
        let chats = (try? fm.contentsOfDirectory(at: extra.appending(path: "chats"), includingPropertiesForKeys: nil)) ?? []
        let conversations = chats.filter { $0.pathExtension == "json" }.compactMap { url -> Conversation? in
            guard var conversation = try? decoder.decode(Conversation.self, from: Data(contentsOf: url)),
                  !known.contains(conversation.id) else { return nil }
            // A photo or file comes back under a new name: the one in the
            // backup may still be here, held by the chat it came from.
            for index in conversation.messages.indices {
                let message = conversation.messages[index]
                // A name in the backup's own JSON is never a path that climbs out.
                conversation.messages[index].images = message.images?.filter { !$0.contains("/") }.compactMap { stored in
                    (try? Data(contentsOf: extra.appending(path: "images/\(stored)"))).flatMap { sink.image($0, (stored as NSString).pathExtension) }
                }
                conversation.messages[index].files = message.files?.filter { !$0.file.contains("/") }.compactMap { ref in
                    (try? Data(contentsOf: extra.appending(path: "files/\(ref.file)"))).flatMap { sink.file($0, ref.name, ref.mediaType) }
                }
            }
            return conversation
        }
        try fm.removeItem(at: extra)
        let root = try place(staging, in: parent, name: name)
        let routines = manifest.routines.map { routine -> Routine in
            var routine = paused(routine)
            routine.id = UUID()
            routine.vaultRoot = root.standardizedFileURL.path
            return routine
        }
        return Restored(root: root, conversations: conversations, routines: routines)
    }

    /// A restored automation waits to be reviewed: off, with no run history.
    private static func paused(_ routine: Routine) -> Routine {
        var routine = routine
        routine.enabled = false
        routine.lastRun = nil
        routine.inFlight = nil
        routine.runs = []
        routine.retryAt = nil
        routine.failures = 0
        routine.retryContext = nil
        return routine
    }

    /// Moves the extracted vault to its own folder in `parent`, without
    /// Finder's `__MACOSX` leftovers.
    private static func place(_ vault: URL, in parent: URL, name: String) throws -> URL {
        let fm = FileManager.default
        try? fm.removeItem(at: vault.appending(path: "__MACOSX"))
        var target = parent.appending(path: name)
        var number = 2
        while fm.fileExists(atPath: target.path(percentEncoded: false)) {
            target = parent.appending(path: "\(name) \(number)")
            number += 1
        }
        try fm.moveItem(at: vault, to: target)
        return target
    }

    /// The vault name a backup's file name suggests, without its date:
    /// Tauri's `marioverse-2026-12-21.zip`, Native's `marioverse backup 2026-12-21.zip`.
    static func name(of archive: URL) -> String {
        var stem = archive.deletingPathExtension().lastPathComponent
        if let range = stem.range(of: #"(-| backup )\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) { stem = String(stem[..<range.lowerBound]) }
        let cleaned = stem.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty || cleaned.hasPrefix(".") ? "Restored vault" : cleaned
    }

    // MARK: Archive checks

    /// The archive's entry names, refused when one climbs out, is absolute,
    /// is a link or reaches into a Git repository (Tauri's `allowed_path`).
    /// A backslash is a plain character in a Mac file name, so a note named
    /// with one still restores.
    static func listing(_ archive: URL) throws -> [String] {
        guard let names = run("/usr/bin/zipinfo", ["-1", archive.path(percentEncoded: false)]), names.code == 0 else {
            throw Failure("This file isn’t a zip archive.")
        }
        let entries = names.out.split(separator: "\n").map { $0.hasSuffix("/") ? String($0.dropLast()) : String($0) }
        guard entries.count <= maxEntries else { throw Failure("The backup holds more than 100,000 files.") }
        for entry in entries {
            let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }), parts.first != ".git" else {
                throw Failure("The backup holds an unsafe entry: \(entry)")
            }
        }
        // `zipinfo -s` lists each entry's mode first: a link starts with `l`.
        guard let modes = run("/usr/bin/zipinfo", ["-s", archive.path(percentEncoded: false)]), modes.code == 0 else {
            throw Failure("This file isn’t a zip archive.")
        }
        if modes.out.split(separator: "\n").contains(where: { $0.hasPrefix("l") && $0.count > 10 && $0.dropFirst().prefix(9).allSatisfy { "rwxsStT-".contains($0) } }) {
            throw Failure("The backup holds a link, which Kore never writes.")
        }
        return entries
    }

    // MARK: Tools

    private static func zip(_ args: [String], in folder: URL) -> Int32? { run("/usr/bin/zip", args, in: folder)?.code }
    private static func ditto(_ args: [String]) -> Int32? { run("/usr/bin/ditto", args)?.code }

    private static func run(_ tool: String, _ args: [String], in folder: URL? = nil) -> (code: Int32, out: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        if let folder { process.currentDirectoryURL = folder }
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
