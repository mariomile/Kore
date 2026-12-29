import Foundation

/// What an HTML file in the vault says of itself. One that carries
///
///     <meta name="kore:page" content='{"name":"People","reads":{"types":["person"],"daily":true}}'>
///
/// is a live page: it may ask Kore about the notes it names there, and about
/// no others (LivePageDoor). Any other file stays a sealed page that knows
/// nothing of the vault.
enum LivePageFile: Equatable, Sendable {
    case sealed
    case live(LivePageManifest)
    /// Marked as a live page, with a mark that does not read: why, in one line.
    case broken(String)

    static let mark = "kore:page"
    /// The mark belongs at the top: a file is not read further for it.
    static let head = 64 * 1024

    /// The whole page a guide ends with.
    static func example(in guide: String) -> String? {
        guard let start = guide.range(of: "```html\n<!doctype html>"), let end = guide.range(of: "\n```", range: start.upperBound..<guide.endIndex) else { return nil }
        return guide[start.lowerBound..<end.lowerBound].replacingOccurrences(of: "```html\n", with: "")
    }

    init(html: String) {
        var scanner = MetaScanner(Array(html.utf8.prefix(Self.head)))
        guard let content = scanner.content(named: Self.mark) else { self = .sealed; return }
        do { self = .live(try LivePageManifest(json: content)) } catch let problem as LivePageManifest.Problem {
            self = .broken(problem.words)
        } catch { self = .broken("The page's mark is not valid JSON.") }
    }

    /// The page with `name` in its mark, and nothing else changed; nil when it
    /// has no mark to write it in.
    static func renamed(_ html: String, to name: String) -> String? {
        let bytes = Array(html.utf8)
        var scanner = MetaScanner(Array(bytes.prefix(head)))
        guard let json = scanner.content(named: mark), let place = scanner.contentPlace,
              var object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        object["name"] = name
        // Sorted, so the same mark is always written the same way.
        guard let next = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        let value = [("&", "&amp;"), ("'", "&#39;"), ("<", "&lt;")].reduce(String(decoding: next, as: UTF8.self)) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        return String(decoding: bytes[..<place.lowerBound] + Array("'\(value)'".utf8) + bytes[place.upperBound...], as: UTF8.self)
    }

    /// Whether two versions of a page are one, whatever name each goes by.
    static func isSame(_ one: String, _ other: String) -> Bool {
        if one == other { return true }
        guard let one = renamed(one, to: ""), let other = renamed(other, to: "") else { return false }
        return one == other
    }

    /// From the head of the file at `url`; nil when there is none to read.
    init?(headOf url: URL) {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let head = try? file.read(upToCount: Self.head) else { return nil }
        self.init(html: String(decoding: head, as: UTF8.self))
    }
}

/// The name a live page goes by and the notes it may read.
struct LivePageManifest: Equatable, Sendable {
    struct Scope: Codable, Equatable, Sendable {
        /// Types by name (`person` or `type/person`), those nested under them included.
        var types: [String] = []
        /// Vault folders, with everything inside.
        var folders: [String] = []
        /// The daily notes, wherever this vault keeps them.
        var daily = false

        var isEmpty: Bool { types.isEmpty && folders.isEmpty && !daily }

        func covers(_ other: Scope) -> Bool {
            Set(other.types).isSubset(of: types) && Set(other.folders).isSubset(of: folders) && (daily || !other.daily)
        }
    }

    /// What it may change in the notes it reads, one tap at a time and once
    /// the person let it (LivePageActs). There is nothing else it could.
    struct Changes: Codable, Equatable, Sendable {
        /// Tick a task, or open it again.
        var tasks = false
        /// Give one of these frontmatter keys another of its values.
        var properties: [String] = []

        var isEmpty: Bool { !tasks && properties.isEmpty }

        func covers(_ other: Changes) -> Bool { (tasks || !other.tasks) && Set(other.properties).isSubset(of: properties) }

        /// Kore's own keys, in any case: it reads `Private` and
        /// `sensitivity: private` as `private` (NoteFrontmatter).
        fileprivate static let reserved = Set(NoteField.reserved.map { $0.lowercased() } + ["sensitivity"])
    }

    struct Problem: Error, Equatable { let words: String }

    let name: String
    let icon: String?
    /// Who made it, as it says: shown, never trusted.
    let author: String?
    let reads: Scope
    let changes: Changes

    static let nameLimit = 80
    /// Far more than any page needs: a mark longer than this is a mistake.
    static let scopeLimit = 50

    init(json: String) throws {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw Problem(words: "The page's mark is not valid JSON.")
        }
        guard let name = Self.text(object["name"]) else { throw Problem(words: "The page's mark has no name.") }
        guard let reads = object["reads"] as? [String: Any] else { throw Problem(words: "The page's mark does not say what it reads.") }
        self.name = String(name.prefix(Self.nameLimit))
        icon = Self.text(object["icon"])
        author = Self.text(object["author"]).map { String($0.prefix(Self.nameLimit)) }

        var scope = Scope()
        scope.types = try Self.list(reads["types"], "types").map { TagMembership.fold($0.hasPrefix("#") ? String($0.dropFirst()) : $0) }
        scope.folders = try Self.list(reads["folders"], "folders").map { folder in
            guard let safe = DailyLayout.normalize(folder), !safe.isEmpty else {
                throw Problem(words: "“\(folder)” is not a folder inside the vault.")
            }
            return safe
        }
        scope.daily = try Self.flag(reads["daily"], "daily")
        guard !scope.isEmpty else { throw Problem(words: "The page's mark does not say what it reads.") }
        self.reads = scope

        guard let changes = object["changes", default: [String: Any]()] as? [String: Any] else {
            throw Problem(words: "“changes” in the page's mark does not say what it changes.")
        }
        self.changes = Changes(tasks: try Self.flag(changes["tasks"], "tasks"), properties: try Self.list(changes["properties"], "properties"))
        if let key = self.changes.properties.first(where: { Changes.reserved.contains($0.lowercased()) }) {
            throw Problem(words: "“\(key)” is Kore's own: a page can't change it.")
        }
    }

    /// A type's name without the folder of types it may be written with.
    static func bare(_ type: String) -> String { type.hasPrefix("type/") ? String(type.dropFirst(5)) : type }

    /// What it reads, for the person: `person and meeting notes, daily notes`.
    var readsInWords: String {
        let types = reads.types.map(Self.bare)
        var parts = types.isEmpty ? [] : [types.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) + " notes"]
        parts += reads.folders.map { "everything in \($0)" }
        if reads.daily { parts.append("daily notes") }
        return parts.joined(separator: ", ")
    }

    /// What it does to them: `tick tasks and change status`.
    var changesInWords: String {
        let properties = changes.properties.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return [changes.tasks ? "tick tasks" : nil, properties.isEmpty ? nil : "change \(properties)"].compactMap { $0 }.joined(separator: " and ")
    }

    /// What the foot of its menu says of it, by whether the person lets it
    /// change notes.
    func about(acts: Bool) -> [String] {
        let limits = acts ? "When you \(LivePageActs.press), it can \(changesInWords). It sends nothing on its own." : "It can’t change them, and sends nothing on its own."
        return (author.map { ["Made by \($0)"] } ?? []) + ["Reads \(readsInWords). \(limits)"]
    }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        // One line, whatever it holds: it is drawn in menus and lists.
        let line = TextRules.string(TextRules.collapse(Array(text.utf16)))
        return line.isEmpty ? nil : line
    }

    private static func flag(_ value: Any?, _ key: String) throws -> Bool {
        guard let value else { return false }
        guard let flag = value as? Bool else { throw Problem(words: "“\(key)” in the page's mark is not true or false.") }
        return flag
    }

    private static func list(_ value: Any?, _ key: String) throws -> [String] {
        guard let value else { return [] }
        guard let items = value as? [Any], items.count <= scopeLimit else { throw Problem(words: "“\(key)” in the page's mark is not a short list.") }
        return try items.map { item in
            guard let text = text(item) else { throw Problem(words: "“\(key)” in the page's mark is not a list of names.") }
            return text
        }
    }
}

/// Finds one `<meta name=… content=…>` in the head of an HTML file. Comments,
/// scripts and styles are stepped over, so a mark quoted in one is not a mark.
private struct MetaScanner {
    private let bytes: [UInt8]
    private var at = 0
    /// Where the tag last read has its `content`, quotes included.
    private(set) var contentPlace: Range<Int>?

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    mutating func content(named wanted: String) -> String? {
        while let open = bytes[at...].firstIndex(of: UInt8(ascii: "<")) {
            at = open + 1
            if starts("!--") {
                at += 3
                guard skip(past: "-->") else { return nil }
                continue
            }
            let name = word()
            switch name {
            case "body": return nil
            case "script", "style", "title", "template", "noscript", "textarea":
                guard skip(past: "</" + name) else { return nil }
            case "meta":
                let found = attributes()
                if found["name"]?.lowercased() == wanted, let content = found["content"] { return content }
            default: break
            }
        }
        return nil
    }

    private static func lower(_ byte: UInt8) -> UInt8 { byte >= 65 && byte <= 90 ? byte + 32 : byte }
    private static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (byte >= 9 && byte <= 13) }

    private func starts(_ text: String) -> Bool {
        let text = Array(text.utf8)
        return at + text.count <= bytes.count && zip(bytes[at...], text).allSatisfy { Self.lower($0) == $1 }
    }

    private mutating func skip(past text: String) -> Bool {
        while at < bytes.count {
            if starts(text) { at += text.utf8.count; return true }
            at += 1
        }
        return false
    }

    /// The tag's name, lowercased.
    private mutating func word() -> String {
        let start = at
        while at < bytes.count, !Self.isSpace(bytes[at]), bytes[at] != UInt8(ascii: ">"), bytes[at] != UInt8(ascii: "/") { at += 1 }
        return String(decoding: bytes[start..<at].map(Self.lower), as: UTF8.self)
    }

    /// The tag's attributes up to its `>`; the first of a name wins, as in a browser.
    private mutating func attributes() -> [String: String] {
        var found: [String: String] = [:]
        contentPlace = nil
        while at < bytes.count, bytes[at] != UInt8(ascii: ">") {
            guard !Self.isSpace(bytes[at]), bytes[at] != UInt8(ascii: "/") else { at += 1; continue }
            let start = at
            while at < bytes.count, !Self.isSpace(bytes[at]), bytes[at] != UInt8(ascii: "="), bytes[at] != UInt8(ascii: ">") { at += 1 }
            let name = String(decoding: bytes[start..<at].map(Self.lower), as: UTF8.self)
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            var value = ""
            if at < bytes.count, bytes[at] == UInt8(ascii: "=") {
                at += 1
                while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
                let start = at
                value = self.value()
                if name == "content", contentPlace == nil { contentPlace = start..<at }
            } else if at == start {
                at += 1
            }
            if found[name] == nil { found[name] = value }
        }
        return found
    }

    private mutating func value() -> String {
        guard at < bytes.count else { return "" }
        let quote = bytes[at]
        if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
            let end = bytes[(at + 1)...].firstIndex(of: quote) ?? bytes.count
            defer { at = min(end + 1, bytes.count) }
            return Self.unescaped(String(decoding: bytes[(at + 1)..<end], as: UTF8.self))
        }
        let start = at
        while at < bytes.count, !Self.isSpace(bytes[at]), bytes[at] != UInt8(ascii: ">") { at += 1 }
        return Self.unescaped(String(decoding: bytes[start..<at], as: UTF8.self))
    }

    /// The entities an attribute needs to hold JSON.
    private static func unescaped(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "&")) else { return text }
        return [("&quot;", "\""), ("&#34;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}

/// A web page file of the vault as it was last read, and what it says of itself.
struct LivePageDocument: Equatable, Sendable {
    let path: String
    /// Empty, and the page sealed, when the file is gone or not text.
    let html: String
    let kind: LivePageFile
    /// The last version this device kept that opened well and is not this one.
    let before: String?

    static func isWeb(_ path: String) -> Bool { VaultFile.Kind(extension: (path as NSString).pathExtension) == .web }
}
