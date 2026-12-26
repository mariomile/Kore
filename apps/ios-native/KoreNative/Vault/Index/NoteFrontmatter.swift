import Foundation

/// A note split and typed as Kore reads it (`splitFrontmatter`,
/// `parseFrontmatter` in packages/core/src/markdown): the one reader behind
/// titles, types, tags and properties, on the list and in the index.
struct NoteFrontmatter {
    /// Where the body starts, in UTF-16 units.
    let bodyOffset: Int
    /// The keys in the order written; none when the YAML has a mistake.
    let entries: [(key: String, value: FrontmatterNode)]
    /// `private: true` or `sensitivity: private`: the note never leaves the
    /// device. A mistake elsewhere in the YAML must not send it out, so a
    /// block that can't be read is private when any top-level line says so.
    let isPrivate: Bool

    init(_ source: String) {
        guard let (yaml, body) = Self.split(source) else {
            (bodyOffset, entries, isPrivate) = (0, [], false)
            return
        }
        bodyOffset = source.utf16.distance(from: source.startIndex, to: body)
        let read = FrontmatterYAML.parse(String(source[yaml]))
        entries = read ?? []
        isPrivate = read.map(Self.isPrivate) ?? source[yaml].split(whereSeparator: \.isNewline).contains(where: Self.marksPrivate)
    }

    /// A line with no indent that says `private: true` or `sensitivity:
    /// private` (frontmatter.ts, `privacyOfUnreadable`).
    private static func marksPrivate(_ line: Substring) -> Bool {
        guard let colon = line.firstIndex(of: ":"), let first = line.first, first != " ", first != "\t" else { return false }
        let around = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'"))
        var value = line[line.index(after: colon)...]
        if let comment = value.range(of: "[ \\t]#", options: .regularExpression) { value = value[..<comment.lowerBound] }
        return isPrivate([(line[..<colon].trimmingCharacters(in: around), .string(value.trimmingCharacters(in: around)))])
    }

    private static func isPrivate(_ entries: [(key: String, value: FrontmatterNode)]) -> Bool {
        entries.contains { key, value in
            switch key.lowercased() {
            case "private": if case .number(1) = value { true } else { isOn(value) }
            case "sensitivity": value.string.map { TextRules.lowercase(TextRules.trim($0)) } == "private"
            default: false
            }
        }
    }

    /// The YAML between the fences and where the body starts; nil without both fences.
    static func split(_ source: String) -> (yaml: Range<String.Index>, body: String.Index)? {
        let text = source.utf8
        guard let open = fence(text, text.startIndex), open < text.endIndex else { return nil }
        var line = open
        while line < text.endIndex {
            if let after = fence(text, line) {
                // The line break before the closing fence belongs to neither side.
                var end = line
                if end > open { end = text.index(before: end) }
                if end > open, end < line, text[text.index(before: end)] == 13 { end = text.index(before: end) }
                return (open..<end, after)
            }
            guard let newline = text[line...].firstIndex(of: 10) else { return nil }
            line = text.index(after: newline)
        }
        return nil
    }

    /// Past a `---` line that starts at `start`.
    private static func fence(_ text: String.UTF8View, _ start: String.Index) -> String.Index? {
        guard text[start...].starts(with: "---".utf8) else { return nil }
        var i = text.index(start, offsetBy: 3)
        while i < text.endIndex, text[i] == 32 || text[i] == 9 { i = text.index(after: i) }
        if i == text.endIndex { return i }
        if text[i] == 13 { i = text.index(after: i) }
        return i < text.endIndex && text[i] == 10 ? text.index(after: i) : nil
    }

    subscript(key: String) -> FrontmatterNode? { entries.first { $0.key == key }?.value }

    /// `title:` when it is text (a bare number or date of another type is not).
    var title: String? {
        guard let title = self["title"]?.string.map(TextRules.trim), !title.isEmpty else { return nil }
        return title
    }

    /// `id:` when it is text, as Kore reads it (extract.ts `stringField`).
    var id: String? { self["id"]?.string }

    /// `aliases:` as a list of texts, all of them or none.
    var aliases: [String] {
        guard case .list(let items) = self["aliases"] else { return [] }
        let names = items.compactMap(\.string)
        return names.count == items.count ? names : []
    }

    /// Pinned, and its place among the pinned notes when it is a number.
    var pin: (isPinned: Bool, order: Double?) {
        if case .number(let order) = self["pinned"] { return order.isFinite ? (true, order) : (false, nil) }
        return (Self.isOn(self["pinned"]), nil)
    }

    private static func isOn(_ value: FrontmatterNode?) -> Bool {
        switch value {
        case .bool(let on): on
        case .string(let text): ["true", "yes", "on", "1"].contains(TextRules.lowercase(TextRules.trim(text)))
        default: false
        }
    }

    /// `tags:` as a list or one text, without their `#` (`frontmatterTagNames`).
    var tags: [String] {
        let names: [String] = switch self["tags"] {
        case .string(let text): text.unicodeScalars.split { TextRules.isWhite($0) || $0 == "," }.map { String($0) }
        case .list(let items): items.compactMap(\.string)
        default: []
        }
        return names.map { String(TextRules.trim($0).unicodeScalars.drop { $0 == "#" }) }.filter(TextRules.isTagName)
    }

    /// Marked `kore: tag`: the definition of a type.
    var definesTag: Bool { self["kore"]?.string == "tag" || self["lore"]?.string == "tag" }

    /// Keys with a meaning of their own, never a property.
    private static let reserved: Set<String> = [
        "id", "title", "aliases", "private", "pinned", "gist", "ignoredContacts", "lore", "properties", "template",
        "cover", "cover_y", "icon", "kore", "tags",
    ]

    /// What filters and collections read (`extractNoteProperties`).
    var properties: [IndexedNote.Property] {
        entries.compactMap { key, value in
            if Self.reserved.contains(key) { return nil }
            switch value {
            case .string(let text): return .init(key: key, value: text, kind: "string")
            case .bool: return .init(key: key, value: value.scalarText ?? "", kind: "boolean")
            case .number: return value.scalarText.map { .init(key: key, value: $0, kind: "number") }
            case .list(let items):
                let texts = items.compactMap(\.scalarText)
                guard !items.isEmpty, texts.count == items.count else { return nil }
                return .init(key: key, value: Self.json(texts), kind: "list")
            default: return nil
            }
        }
    }

    /// `JSON.stringify` of a list of texts.
    static func json(_ texts: [String]) -> String {
        "[" + texts.map { text in
            var out = "\""
            for scalar in text.unicodeScalars {
                switch scalar {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                case "\n": out += "\\n"
                case "\r": out += "\\r"
                case "\t": out += "\\t"
                case "\u{8}": out += "\\b"
                case "\u{C}": out += "\\f"
                case _ where scalar.value < 32: out += String(format: "\\u%04x", scalar.value)
                default: out.unicodeScalars.append(scalar)
                }
            }
            return out + "\""
        }.joined(separator: ",") + "]"
    }

    /// The image `cover:` names in the vault (`noteCoverAssetPath`).
    var coverAttachment: String? {
        guard let raw = self["cover"]?.string else { return nil }
        var target = TextRules.trim(raw)
        let text = target as NSString
        if let match = Self.coverLink.first(text) { target = TextRules.trim(text.substring(with: match.range(at: 1))) }
        guard !target.contains("://"), let path = NoteReference.embeddedAttachment(target),
              Self.images.contains((path as NSString).pathExtension.lowercased()) else { return nil }
        return path
    }

    private static let coverLink = UnitPattern("^!?\\[\\[([^\\]|#\\n]+)(?:#[^\\]|\\n]*)?(?:\\|[^\\]]*)?\\]\\]\\z")
    private static let images: Set<String> = ["avif", "bmp", "gif", "heic", "jpeg", "jpg", "png", "svg", "tif", "tiff", "webp"]
}

/// The part of a vault's settings a note's meaning depends on.
struct NoteLayout: Equatable, Sendable {
    let daily: DailyLayout
    let templates: String
    let byFileName: Bool

    static let standard = NoteLayout(daily: .standard, templates: "templates", byFileName: false)

    static func load(root: URL) -> NoteLayout {
        NoteLayout(daily: DailyLayout.load(root: root),
                   templates: CloudLayout.load(root: root)?.templates ?? ObsidianSettings(root: root).templates ?? "templates",
                   byFileName: NoteNaming.namesFilesByTitle(root: root))
    }

    var naming: NoteNaming { NoteNaming(byFileName: byFileName, daily: daily) }

    func isTemplate(_ path: String) -> Bool { path.utf8.starts(with: (templates + "/").utf8) && VaultPath.isNote(path) }

    func kind(of path: String, definesTag: Bool) -> IndexedNote.Kind {
        if daily.day(of: path) != nil { return .daily }
        if isTemplate(path) { return .template }
        if definesTag, path.utf8.starts(with: "tags/".utf8), path.utf8.reversed().starts(with: "dm.".utf8),
           TextRules.isTagName(String(path.unicodeScalars.dropFirst(5).dropLast(3))) { return .tag }
        return .note
    }

    /// Changes whenever the same files would read differently.
    var key: String { "daily=\(daily.folder)/\(daily.format);templates=\(templates);files=\(byFileName)" }
}
