import Foundation

/// The share sheet's two choices, **how** a link is written and **where** it
/// (or a shared file) goes, plus what it remembers between shares and the
/// note list it offers. Foundation only, so `ShareExtensionTests` compiles it
/// on macOS.

// MARK: - what was shared

/// What a shared link is, from its URL alone, for the kinds the sheet treats
/// differently. A conservative mirror of core's `linkKind`
/// (`packages/core/src/markdown/link-kind.ts`): X/Twitter posts and YouTube
/// videos draw as their own player, everything else as a page.
enum ShareContentKind: String {
    case post
    case video
    case page

    static func of(url: String) -> ShareContentKind {
        guard let host = URL(string: url)?.host?.lowercased() else {
            return .page
        }
        func on(_ domain: String) -> Bool {
            host == domain || host.hasSuffix(".\(domain)")
        }
        if (on("x.com") || on("twitter.com")) && xHandle(of: url) != nil {
            return .post
        }
        if on("youtube.com") || on("youtu.be") {
            return .video
        }
        return .page
    }

    /// The looks offered for this kind, in the order the sheet lists them.
    var looks: [ShareLook] {
        switch self {
        case .post: return [.link, .text, .embed]
        case .video: return [.link, .embed, .card, .text]
        case .page: return [.link, .compact, .card, .large, .text]
        }
    }

    /// The look a first share of this kind starts on. A post starts as its
    /// Markdown card (`text`): author, words and link, readable in any
    /// Markdown app and by any agent, where the embed is a bare URL outside
    /// Kore.
    var defaultLook: ShareLook {
        switch self {
        case .post: return .text
        case .video: return .embed
        case .page: return .card
        }
    }

    /// Where the last look picked for this kind is remembered. The post key
    /// moved when the default became the card: the old key mostly holds the
    /// old default (the embed), not a choice anyone made.
    var lookPreferenceKey: String {
        switch self {
        case .post: return "share.look.post-card"
        case .video, .page: return "share.look.\(rawValue)"
        }
    }

    /// The `@handle` of an X post URL (`x.com/<handle>/status/<id>`), or nil.
    static func xHandle(of url: String) -> String? {
        guard let parts = URL(string: url)?.pathComponents, parts.count >= 4,
            parts[2] == "status", !parts[1].isEmpty
        else {
            return nil
        }
        return parts[1]
    }
}

/// How the link is written, as `capture-envelope.ts`'s `captureLookSchema`.
enum ShareLook: String, Codable, CaseIterable {
    case link
    case compact
    case card
    case large
    case embed
    case text

    /// The chip label; `embed` names what it draws for the kind.
    func label(for kind: ShareContentKind) -> String {
        switch self {
        case .link: return "Link"
        case .compact: return "Compact"
        case .card: return "Card"
        case .large: return "Large"
        case .embed: return kind == .video ? "Video" : "Embed"
        case .text:
            switch kind {
            case .post: return "Post"
            case .video: return "Transcript"
            case .page: return "Text"
            }
        }
    }
}

// MARK: - where it goes

/// Where the link is written, encoded as `captureDestinationSchema`.
enum ShareDestination: Equatable {
    case daily
    case note(path: String, title: String)
    case new(title: String, folder: String)
    /// An X post as a note of the X type in `Input/X`, in the bookmark
    /// folder named (`raccolta`, empty for none). Only a sheet whose
    /// `CaptureInbox.writesXType` is on offers it (Kore Native).
    case x(collection: String)
}

extension ShareDestination: Encodable {
    private enum Keys: String, CodingKey {
        case kind, path, title, folder, collection
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .daily:
            try container.encode("daily", forKey: .kind)
        case let .note(path, _):
            try container.encode("note", forKey: .kind)
            try container.encode(path, forKey: .path)
        case let .new(title, folder):
            try container.encode("new", forKey: .kind)
            try container.encode(title, forKey: .title)
            try container.encode(folder, forKey: .folder)
        case let .x(collection):
            try container.encode("x", forKey: .kind)
            try container.encode(collection, forKey: .collection)
        }
    }
}

// MARK: - the note list

/// The note list the app publishes into the App Group container
/// (`packages/core/src/actions/share-targets.ts`, format version 1).
struct ShareTargets: Decodable {
    struct Note: Decodable, Equatable, Identifiable {
        let path: String
        let title: String
        let mtime: Double
        var id: String { path }

        /// The folder it sits in, for the row's second line (`''` at the root).
        var folder: String {
            let parts = path.split(separator: "/").dropLast()
            return parts.joined(separator: "/")
        }
    }

    struct Folder: Decodable, Equatable, Identifiable {
        let path: String
        let count: Int
        var id: String { path }
    }

    let version: Int
    let notes: [Note]
    let folders: [Folder]
    let newNoteFolder: String
    /// The bookmark folders the X type's notes name (`raccolta`), most used
    /// first; absent from an app that has no X type.
    var xCollections: [String]? = nil

    /// The file the app writes (`SHARE_TARGETS_FILE` in `capture.rs`).
    static let fileName = "share-targets.json"

    static let empty = ShareTargets(version: 1, notes: [], folders: [], newNoteFolder: "")

    /// Read the list from the App Group container; empty when the app has not
    /// published one yet, or published a format this build cannot read.
    static func load() -> ShareTargets {
        guard
            let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: CaptureInbox.groupId),
            let data = try? Data(contentsOf: container.appendingPathComponent(fileName)),
            let targets = try? JSONDecoder().decode(ShareTargets.self, from: data),
            targets.version == 1
        else {
            return .empty
        }
        return targets
    }

    /// Notes whose title matches `query` (case- and accent-insensitive),
    /// titles that start with it first, then the most recently edited. An
    /// empty query lists the most recent notes.
    func search(_ query: String, limit: Int = 50) -> [Note] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return Array(notes.prefix(limit))
        }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var leading: [Note] = []
        var inside: [Note] = []
        for note in notes {
            guard let range = note.title.range(of: needle, options: options) else {
                continue
            }
            if range.lowerBound == note.title.startIndex {
                leading.append(note)
            } else {
                inside.append(note)
            }
            if leading.count >= limit {
                break
            }
        }
        return Array((leading + inside).prefix(limit))
    }
}

// MARK: - the folder tree

/// The vault's folders as the sheet browses them: one level at a time from
/// the top, or searched by name at any depth. A mirror of the app's folder
/// pickers (`apps/desktop/src/lib/folders/folder-options.ts`): set-aside
/// folders (archives, `_system`, `.obsidian`) sink below the rest, never hidden.
extension ShareTargets {
    /// The last part of a folder path (`Videos` for `Input/Videos`).
    static func folderName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// A folder path as a breadcrumb (`Input › Videos`); the root is "Vault".
    static func breadcrumb(_ path: String) -> String {
        path.isEmpty ? "Vault" : path.split(separator: "/").joined(separator: " \u{203A} ")
    }

    /// Names that hold what is set aside rather than worked in.
    private static let setAsideNames: Set<String> = ["archive", "archives", "archived", "archivio", "old", "trash"]

    static func isSetAside(name: String) -> Bool {
        name.hasPrefix("_") || name.hasPrefix(".") || setAsideNames.contains(name.lowercased())
    }

    static func isInsideSetAside(_ path: String) -> Bool {
        path.split(separator: "/").contains { isSetAside(name: String($0)) }
    }

    private static func parent(of path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// The folders right under `parent` (`""` is the vault's top), set-aside
    /// ones last, alphabetical otherwise.
    func subfolders(of parent: String) -> [Folder] {
        folders
            .filter { Self.parent(of: $0.path) == parent && !$0.path.isEmpty }
            .sorted { first, second in
                let firstAside = Self.isSetAside(name: Self.folderName(first.path))
                let secondAside = Self.isSetAside(name: Self.folderName(second.path))
                if firstAside != secondAside { return !firstAside }
                return first.path.localizedStandardCompare(second.path) == .orderedAscending
            }
    }

    /// How many folders sit right under `path`.
    func subfolderCount(of path: String) -> Int {
        folders.filter { !$0.path.isEmpty && Self.parent(of: $0.path) == path }.count
    }

    /// How many notes sit in `path` and under it (0 for a folder the list does not know).
    func noteCount(in path: String) -> Int {
        folders.first(where: { $0.path == path })?.count ?? 0
    }

    /// Folders whose path holds every word of `query`, best first: the name
    /// is the last word, starts with it, holds it, or only a parent matched;
    /// shallower before deeper; anything inside a set-aside folder last.
    func searchFolders(_ query: String, limit: Int = 60) -> [Folder] {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let last = words.last else {
            return []
        }
        func score(_ folder: Folder) -> Int {
            let name = Self.folderName(folder.path)
            let fit: Int
            if name.compare(last, options: options) == .orderedSame {
                fit = 0
            } else if name.range(of: last, options: options.union(.anchored)) != nil {
                fit = 1
            } else if name.range(of: last, options: options) != nil {
                fit = 2
            } else {
                fit = 3
            }
            let depth: Int = min(folder.path.split(separator: "/").count, 99)
            let setAside: Int = Self.isInsideSetAside(folder.path) ? 1000 : 0
            return setAside + fit * 100 + depth
        }
        let matches: [Folder] = folders.filter { folder in
            !folder.path.isEmpty && words.allSatisfy { folder.path.range(of: $0, options: options) != nil }
        }
        let scored: [(folder: Folder, score: Int)] = matches.map { (folder: $0, score: score($0)) }
        let ranked = scored.sorted { first, second in
            first.score != second.score ? first.score < second.score : first.folder.path < second.folder.path
        }
        return ranked.prefix(limit).map { $0.folder }
    }
}

// MARK: - what the sheet remembers

/// The last choices, so a repeat share is one tap. Kept in the App Group's
/// defaults; nothing here is content, only paths and look names.
struct SharePreferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults? = UserDefaults(suiteName: CaptureInbox.groupId)) {
        self.defaults = defaults ?? .standard
    }

    func look(for kind: ShareContentKind) -> ShareLook {
        guard let raw = defaults.string(forKey: kind.lookPreferenceKey),
            let look = ShareLook(rawValue: raw), kind.looks.contains(look)
        else {
            return kind.defaultLook
        }
        return look
    }

    func remember(look: ShareLook, for kind: ShareContentKind) {
        defaults.set(look.rawValue, forKey: kind.lookPreferenceKey)
    }

    /// The last destination, re-checked against the current note list. A new
    /// note's title is the page's own each time, so only its folder is kept.
    func destination(pageTitle: String, targets: ShareTargets) -> ShareDestination {
        switch defaults.string(forKey: "share.where") {
        case "note":
            guard let path = defaults.string(forKey: "share.note"),
                let note = targets.notes.first(where: { $0.path == path })
            else {
                return .daily
            }
            return .note(path: note.path, title: note.title)
        case "new":
            return .new(title: pageTitle, folder: folder(targets: targets))
        default:
            return .daily
        }
    }

    /// The folder a new note goes in: the last one used, else the vault's own.
    func folder(targets: ShareTargets) -> String {
        defaults.string(forKey: "share.folder") ?? targets.newNoteFolder
    }

    /// How many recent folders the folder page lists on top.
    static let recentFolderLimit = 3
    /// The folders new notes went in, newest first (kept up to ten).
    private static let recentFoldersKey = "share.folders.recent"

    /// The folders new notes went in last, newest first, that the vault still
    /// has; the vault's own new-note folder fills in when there are few.
    func recentFolders(targets: ShareTargets) -> [String] {
        let known = Set(targets.folders.map(\.path)).union([""])
        var ordered: [String] = []
        for folder in (defaults.stringArray(forKey: Self.recentFoldersKey) ?? []) + [targets.newNoteFolder]
        where known.contains(folder) && !ordered.contains(folder) {
            ordered.append(folder)
        }
        return Array(ordered.prefix(Self.recentFolderLimit))
    }

    func remember(destination: ShareDestination) {
        if case let .new(_, folder) = destination {
            let recent = defaults.stringArray(forKey: Self.recentFoldersKey) ?? []
            defaults.set(Array(([folder] + recent.filter { $0 != folder }).prefix(10)), forKey: Self.recentFoldersKey)
        }
        switch destination {
        case .daily:
            defaults.set("daily", forKey: "share.where")
        case let .note(path, _):
            defaults.set("note", forKey: "share.where")
            defaults.set(path, forKey: "share.note")
        case let .new(_, folder):
            defaults.set("new", forKey: "share.where")
            defaults.set(folder, forKey: "share.folder")
        case .x:
            // A post's own place: where other links go stays as it was.
            break
        }
    }
}
