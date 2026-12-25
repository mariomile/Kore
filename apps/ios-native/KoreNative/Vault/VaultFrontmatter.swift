import Foundation

extension VaultStore {
    /// How many notes live in `folder` and below, days included.
    func noteCount(in folder: String) -> Int {
        let prefix = folder + "/"
        return filed.reduce(0) { $0 + ($1.folder == folder || $1.folder.hasPrefix(prefix) ? 1 : 0) }
    }

    /// Kore's own folders, and any folder that holds one, can't be renamed,
    /// moved or trashed (Tauri's `isProtectedFolder`).
    func isProtected(folder: String) -> Bool {
        let name = folder.lowercased()
        return ([daily.folder, "weekly", "notes", "tags", "templates", "assets", "audio-memos"] as [String])
            .contains { !$0.isEmpty && ($0.lowercased() == name || $0.lowercased().hasPrefix(name + "/")) }
    }

    /// The glyph a folder shows: its type's, Daily's sun, the inbox tray, or a folder.
    func folderIcon(_ folder: String) -> String {
        if let symbol = type(homedIn: folder)?.symbol { return symbol }
        let name = folder.lowercased()
        if !daily.folder.isEmpty, name == daily.folder.lowercased() { return "Sun" }
        if (folder as NSString).lastPathComponent.lowercased() == "inbox" { return "Inbox" }
        return "Folder"
    }

    /// A folder's name, or the label its pin gives it.
    func folderLabel(_ folder: String) -> String {
        if let label = pins.first(where: { $0.kind == .folder && $0.target == folder })?.label { return label }
        return folder.isEmpty ? "Vault" : (folder as NSString).lastPathComponent
    }
}

extension Vault {
    /// The notes among `paths` whose frontmatter holds a value for `key`.
    func paths(holding key: String, among paths: [String]) -> Set<String> {
        var found = Set<String>()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            guard let head = frontmatterHead(of: paths[i]), let value = NoteText.frontmatterValues(head).first(where: { $0.key == key })?.value,
                  !value.items.isEmpty else { return }
            lock.lock(); found.insert(paths[i]); lock.unlock()
        }
        return found
    }

    /// A note's first 4 KB, or all of it when its frontmatter runs on past
    /// them; nil when it has none.
    private func frontmatterHead(of path: String) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url(for: path)) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: NoteText.headLength)) ?? Data()
        let head = String(decoding: data, as: UTF8.self)
        guard head.hasPrefix("---") else { return nil }
        guard data.count == NoteText.headLength, NoteText.splitFrontmatter(head).0 == nil else { return head }
        return try? read(path)
    }

    /// The frontmatter of each note among `paths`.
    func frontmatter(of paths: [String]) -> [String: [String: FrontmatterValue]] {
        var out: [String: [String: FrontmatterValue]] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            guard let head = frontmatterHead(of: paths[i]) else { return }
            let values = Dictionary(NoteText.frontmatterValues(head).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            lock.lock(); out[paths[i]] = values; lock.unlock()
        }
        return out
    }
}
