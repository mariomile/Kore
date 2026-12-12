import Foundation

extension VaultStore {
    /// How many notes live in `folder` and below.
    func noteCount(in folder: String) -> Int {
        let prefix = folder + "/"
        return notes.reduce(0) { $0 + ($1.folder == folder || $1.folder.hasPrefix(prefix) ? 1 : 0) }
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
            guard let handle = try? FileHandle(forReadingFrom: url(for: paths[i])) else { return }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
            guard head.hasPrefix("---"), let value = NoteText.frontmatterValues(head).first(where: { $0.key == key })?.value,
                  !value.items.isEmpty else { return }
            lock.lock(); found.insert(paths[i]); lock.unlock()
        }
        return found
    }

    /// The frontmatter of each note among `paths`, from the first 4 KB.
    func frontmatter(of paths: [String]) -> [String: [String: FrontmatterValue]] {
        var out: [String: [String: FrontmatterValue]] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            guard let handle = try? FileHandle(forReadingFrom: url(for: paths[i])) else { return }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
            guard head.hasPrefix("---") else { return }
            let values = Dictionary(NoteText.frontmatterValues(head).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            lock.lock(); out[paths[i]] = values; lock.unlock()
        }
        return out
    }
}
