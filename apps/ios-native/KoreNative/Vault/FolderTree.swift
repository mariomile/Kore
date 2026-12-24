import Foundation

/// The vault's folders as a picker browses them: one level at a time from the
/// top, or searched at any depth, as Tauri's share sheet does
/// (ShareExtension/ShareChoices.swift). Set-aside folders (archives,
/// `_system`) sink below the rest, never hidden. Folders are paths; `""` is
/// the vault's top.
struct FolderTree: Sendable {
    /// Where this vault keeps new notes.
    let newNoteFolder: String
    private let paths: Set<String>
    private let children: [String: [String]]
    /// Notes right in a folder, and anywhere under it.
    private let direct: [String: Int]
    private let total: [String: Int]

    static let empty = FolderTree(folders: [], notes: [], newNoteFolder: "")

    /// `folders` may be empty of notes; `notes` are vault paths.
    init(folders: [String], notes: [String], newNoteFolder: String) {
        var known = Set<String>()
        var direct: [String: Int] = [:], total: [String: Int] = [:]
        func add(_ folder: String) {
            var folder = folder
            while !folder.isEmpty, known.insert(folder).inserted { folder = Self.parent(of: folder) }
        }
        folders.forEach(add)
        for note in notes {
            var folder = Self.parent(of: note)
            add(folder)
            direct[folder, default: 0] += 1
            while !folder.isEmpty {
                total[folder, default: 0] += 1
                folder = Self.parent(of: folder)
            }
        }
        self.newNoteFolder = newNoteFolder
        self.direct = direct
        self.total = total
        children = Dictionary(grouping: known, by: Self.parent).mapValues { level in
            level.sorted { first, second in
                let aside = (Self.isSetAside(Self.name(of: first)), Self.isSetAside(Self.name(of: second)))
                if aside.0 != aside.1 { return aside.1 }
                return first.localizedStandardCompare(second) == .orderedAscending
            }
        }
        paths = known
    }

    /// The vault's folders as they are on disk, empty ones too; the folder
    /// attachments go in only when it holds a note. Reads the whole folder:
    /// call it off the main thread.
    static func load(_ vault: Vault) -> FolderTree {
        let notes = vault.markdownPaths().map(\.path)
        let attachments = vault.attachmentFolder
        let folders = vault.folders().filter { $0 != attachments && !$0.hasPrefix(attachments + "/") }
        return FolderTree(folders: folders, notes: notes, newNoteFolder: vault.newNoteFolder)
    }

    func contains(_ folder: String) -> Bool { folder.isEmpty || paths.contains(folder) }

    /// The folders right under `parent`, set-aside ones last, by name otherwise.
    func subfolders(of parent: String) -> [String] { children[parent] ?? [] }

    /// Every folder with its subfolders under it and how deep it sits, top
    /// level 0. A folder being moved leaves itself and what is inside it out.
    func nested(excluding: String? = nil) -> [(path: String, depth: Int)] {
        var rows: [(path: String, depth: Int)] = []
        func add(_ parent: String, _ depth: Int) {
            for folder in subfolders(of: parent) where folder != excluding {
                rows.append((folder, depth))
                add(folder, depth + 1)
            }
        }
        add("", 0)
        return rows
    }

    // MARK: Names

    /// The last part of a path (`Videos` for `Input/Videos`); the top is "Vault".
    static func name(of folder: String) -> String {
        folder.split(separator: "/").last.map(String.init) ?? "Vault"
    }

    /// `Input › Videos`; the top is "Vault".
    static func breadcrumb(_ folder: String) -> String {
        folder.isEmpty ? "Vault" : folder.split(separator: "/").joined(separator: " \u{203A} ")
    }

    private static func parent(of path: String) -> String {
        path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
    }

    private static let setAsideNames: Set<String> = ["archive", "archives", "archived", "archivio", "old", "trash"]

    private static func isSetAside(_ name: String) -> Bool {
        name.hasPrefix("_") || name.hasPrefix(".") || setAsideNames.contains(name.lowercased())
    }

    // MARK: Detail lines

    /// What a folder holds, for its row on a level: `7 folders · 1,904 notes`.
    func contents(of folder: String) -> String {
        if folder.isEmpty { return "The vault\u{2019}s top folder" }
        let folders = subfolders(of: folder).count
        return folders == 0 ? notes(in: folder) : "\(Self.count(folders, "folder")) \u{00B7} \(notes(in: folder))"
    }

    /// Where a folder is, for a recent or found one: `Input › Videos · 52 notes`.
    /// A top-level folder's breadcrumb is its own name, already the row's title.
    func place(of folder: String) -> String {
        if folder.isEmpty { return "The vault\u{2019}s top folder" }
        return folder.contains("/") ? "\(Self.breadcrumb(folder)) \u{00B7} \(notes(in: folder))" : notes(in: folder)
    }

    /// The "Save in Input" row of a level: the notes right in the folder.
    func itself(_ folder: String) -> String {
        guard let own = direct[folder] else { return "The folder itself" }
        return "The folder itself \u{00B7} \(Self.count(own, "note"))"
    }

    private func notes(in folder: String) -> String {
        total[folder].map { Self.count($0, "note") } ?? "No notes yet"
    }

    private static func count(_ value: Int, _ noun: String) -> String {
        "\(value.formatted(.number.locale(Locale(identifier: "en_US")))) \(noun)\(value == 1 ? "" : "s")"
    }

    // MARK: Search

    /// Folders under `scope` whose path holds every word of `query`, best
    /// first: the name is the last word, starts with it, holds it, or only a
    /// parent matched; shallower before deeper; anything set aside last.
    func search(_ query: String, under scope: String = "", limit: Int = 60) -> [String] {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let last = words.last else { return [] }
        func score(_ folder: String) -> Int {
            let parts = folder.split(separator: "/").map(String.init), name = Self.name(of: folder)
            let fit = name.compare(last, options: options) == .orderedSame ? 0
                : name.range(of: last, options: options.union(.anchored)) != nil ? 1
                : name.range(of: last, options: options) != nil ? 2 : 3
            return (parts.contains(where: Self.isSetAside) ? 1000 : 0) + fit * 100 + min(parts.count, 99)
        }
        let found = paths.filter { folder in
            (scope.isEmpty || folder.hasPrefix(scope + "/")) && words.allSatisfy { folder.range(of: $0, options: options) != nil }
        }
        let ranked = found.map { (path: $0, score: score($0)) }
            .sorted { $0.score != $1.score ? $0.score < $1.score : $0.path < $1.path }
        return ranked.prefix(limit).map(\.path)
    }
}

/// The folders new notes went in, from the share sheet and the app's New
/// note alike. Kept in the App Group's defaults; only paths.
struct RecentFolders {
    static let shown = 3
    private static let recentKey = "share.folders.recent"
    private static let kept = 10
    var defaults = Vault.shared

    func remember(_ folder: String) {
        let recent = defaults?.stringArray(forKey: Self.recentKey) ?? []
        defaults?.set(Array(([folder] + recent.filter { $0 != folder }).prefix(Self.kept)), forKey: Self.recentKey)
    }

    /// The picker's top group: the folder chosen now, even one that holds no
    /// note yet, then the last ones the vault still has, newest first, the
    /// vault's own new-note folder filling in.
    func list(in tree: FolderTree, chosen: String) -> [String] {
        var listed = [chosen]
        for folder in used(in: tree) + [tree.newNoteFolder].filter(tree.contains) where !listed.contains(folder) { listed.append(folder) }
        return Array(listed.prefix(Self.shown))
    }

    /// The last folder something went in, if the vault still has it.
    func last(in tree: FolderTree) -> String? { used(in: tree).first }

    private func used(in tree: FolderTree) -> [String] {
        (defaults?.stringArray(forKey: Self.recentKey) ?? []).filter(tree.contains)
    }
}
