import Foundation

/// A shared link saved as a note of its own in a folder, one note per source,
/// as Tauri's `sourceNoteSource` (placed-capture.ts) writes it: what it is in
/// the properties, then the link in its look, the thought, and the whole
/// content under its own section. The share sheet writes it without the
/// content, at once; the app reads the content later and writes it again whole
/// (`PendingSourceNotes`).
struct SourceNote: Codable, Equatable, Sendable {
    /// The link a text share means: the whole text when it is one web
    /// address (many apps share a link that way), or the X post inside it
    /// (X shares "words https://x.com/…/status/…").
    static func link(sharedAs text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed), url.scheme?.lowercased().hasPrefix("http") == true, url.host() != nil { return url }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        return detector.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed))
            .lazy.compactMap(\.url).first { LinkIDs.xPost($0) != nil }
    }

    /// The note's `id` property.
    var id = SourceNote.newID()
    let url: URL
    var title: String
    let look: ShareLook
    var selection = ""
    var thought = ""
    /// When it was shared.
    var captured = Date()
    /// The page's own description, quoted when its text cannot be read.
    var about: String?

    /// What was behind the link, once read.
    struct Content: Sendable {
        enum Body: Sendable {
            case transcript(String)
            case article(String)
            case post(Post)
        }
        var body: Body
        var author: String?
        /// As the page states it; kept when it is an ISO date.
        var published: String?
    }

    struct Post: Sendable {
        var name: String
        var handle: String
        /// The author's picture, a file of the vault.
        var avatar: String?
        var posted: Date?
        /// Markdown: the words, their links kept.
        var words: String
        /// Files of the vault, or X's own address for one that could not be kept.
        var images: [String] = []
    }

    // MARK: The link

    private var isPost: Bool { LinkIDs.xPost(url) != nil }

    /// A YouTube video as its plain watch link, whatever page it was shared
    /// from (`m.youtube.com/…&ra=m`, `youtu.be`); any other link as shared.
    var address: String {
        LinkIDs.youtube(url.absoluteString).map { "https://www.youtube.com/watch?v=\($0)" } ?? url.absoluteString
    }

    /// The service for the ones Kore knows, else the host without `www.`.
    var source: String {
        if isPost { return "X" }
        if LinkIDs.youtube(url.absoluteString) != nil { return "YouTube" }
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Whether there is content to read behind the link: LinkedIn answers a
    /// sign-in wall, and a post drawn as a link or an embed keeps no words here.
    var hasContent: Bool {
        isPost ? look == .text : !LinkIDs.isLinkedIn(url)
    }

    /// Whether `block` gets more once the link is read: a post's card, or the
    /// whole text of a page shared as Text without a selection.
    var blockWaits: Bool { look == .text && hasContent && (isPost || selection.isEmpty) }

    // MARK: The note

    func markdown(with content: Content? = nil) -> String {
        var properties = [("id", id), ("url", address), ("source", source)]
        if let author = content?.author ?? LinkIDs.xHandle(url).map({ "@" + $0 }) { properties.append(("author", author)) }
        if let day = content?.published?.prefixMatch(of: /\d{4}-\d{2}-\d{2}/) { properties.append(("published", String(day.output))) }
        properties.append(("captured", Self.day(captured)))
        let yaml = properties.map { "\($0.0): \(NoteText.quoted($0.1))" }.joined(separator: "\n")
        return "---\n\(yaml)\n---\n# \(title)\n\n" + blocks(content).joined(separator: "\n\n") + "\n"
    }

    private func blocks(_ content: Content?) -> [String] {
        if isPost, look == .text {
            if case .post(let post) = content?.body { return [card(post)] }
            return [card(nil)]
        }
        var blocks = [link(to: address)]
        if !selection.isEmpty { blocks.append(Self.quoted(selection)) }
        if !thought.isEmpty { blocks.append(thought) }
        switch content?.body {
        case .transcript(let text): blocks += ["## Transcript", text]
        case .article(let text): blocks += ["## Page Text", text]
        case .post, nil: break
        }
        return blocks
    }

    private func link(to address: String) -> String {
        switch look {
        case .link: Self.link(title, address)
        case .card, .text: address
        case .compact, .large: "```embed\n\(address)\nlayout: \(look.rawValue)\n```"
        case .embed: "![](\(Self.destination(address)))"
        }
    }

    /// The share as a block in a note it does not own: today's, or one picked
    /// (Tauri's placedCaptureBlock). The link in its look, for Text the words
    /// quoted under it, then the thought.
    func block(with content: Content? = nil) -> String {
        if isPost, look == .text {
            if case .post(let post) = content?.body { return card(post) }
            return card(nil)
        }
        var blocks = [link(to: url.absoluteString)]
        if look == .text {
            let read: String? = switch content?.body {
            case .article(let text), .transcript(let text): Self.bounded(text, to: Self.longestQuote)
            case .post, nil: nil
            }
            let words = selection.isEmpty ? read ?? about ?? "" : selection
            if !words.isEmpty { blocks.append(Self.quoted(words)) }
        }
        if !thought.isEmpty { blocks.append(thought) }
        return blocks.joined(separator: "\n\n")
    }

    /// The longest text quoted in a note: the note is about more than the page.
    private static let longestQuote = 60_000

    /// An X post as a plain Markdown card any reader shows as the post: a list
    /// item that says who wrote it and when and links the [[X posts]] note,
    /// under it, quoted, the words and the photos, then the thought. Until
    /// the post is read, the link alone.
    private func card(_ post: Post?) -> String {
        var byline: [String] = []
        if let post {
            if let avatar = post.avatar { byline.append("![|40](\(Self.destination(avatar)))") }
            let name = post.name.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/[\\*_`\[\]]/) { "\\" + $0.output }
            if !name.isEmpty { byline.append("**\(name)**") }
            byline.append(Self.link("@" + post.handle, "https://x.com/\(post.handle)"))
            byline.append(Self.link(post.posted.map(Self.postDay) ?? "Post on X", address))
        } else {
            byline.append(Self.link(LinkIDs.xHandle(url).map { "@" + $0 } ?? "Post on X", address))
        }
        let words = selection.isEmpty ? post?.words ?? "" : selection
        let quote = (words.isEmpty ? [] : [words]) + (post?.images ?? []).map { "![](\(Self.destination($0)))" }
        var inside = quote.isEmpty ? [] : [Self.quoted(quote.joined(separator: "\n\n"))]
        if !thought.isEmpty { inside.append(thought) }
        let head = "- " + (byline + ["[[X posts]]"]).joined(separator: " ")
        guard !inside.isEmpty else { return head }
        let body = inside.joined(separator: "\n\n").components(separatedBy: "\n").map { $0.isEmpty ? "" : "  " + $0 }
        return head + "\n\n" + body.joined(separator: "\n")
    }

    // MARK: Pieces

    /// `text` cut at the last paragraph that fits.
    static func bounded(_ text: String, to longest: Int) -> String {
        guard let limit = text.index(text.startIndex, offsetBy: longest, limitedBy: text.endIndex), limit < text.endIndex else { return text }
        let cut = text.range(of: "\n\n", options: .backwards, range: text.startIndex..<limit)?.lowerBound ?? limit
        return text[..<cut] + "\n\n*Text cut at \(longest) characters.*"
    }

    /// The link today's note gets: `[[slug|Title]]`, or `[[Title]]` when the
    /// file is named by it.
    static func wikiLink(to path: String, title: String) -> String {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let label = title.replacing(/[\[\]|\s]+/, with: " ").trimmingCharacters(in: .whitespaces)
        return label == stem || label.isEmpty ? "[[\(stem)]]" : "[[\(stem)|\(label)]]"
    }

    /// `[label](address)`, the label's own brackets escaped.
    static func link(_ label: String, _ address: String) -> String {
        "[\(label.replacing(/[\[\]\\]/) { "\\" + $0.output })](\(destination(address)))"
    }

    /// Core's `markdownLinkDestination`: what would end or split a link's
    /// address, encoded.
    static func destination(_ address: String) -> String {
        address.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }

    private static func quoted(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
            .map { $0.allSatisfy(\.isWhitespace) ? ">" : "> " + $0 }.joined(separator: "\n")
    }

    private static func day(_ date: Date) -> String {
        formatted(date, "yyyy-MM-dd", .current)
    }

    /// The UTC day: the same post reads the same whichever device saved it.
    private static func postDay(_ date: Date) -> String {
        formatted(date, "d MMM yyyy", .gmt)
    }

    private static func formatted(_ date: Date, _ format: String, _ zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    /// A ULID in lower case, as Kore's `newNoteId`: the time, then 80 random bits.
    static func newID(at date: Date = .now) -> String {
        let alphabet = Array("0123456789abcdefghjkmnpqrstvwxyz")
        let time = UInt64(date.timeIntervalSince1970 * 1000)
        let stamp = (0..<10).reversed().map { alphabet[Int(time >> UInt64($0 * 5) & 31)] }
        return String(stamp + (0..<16).map { _ in alphabet[Int.random(in: 0..<32)] })
    }
}

/// Notes the share sheet wrote with the link alone, waiting for the app to
/// read what is behind it: one small file each in the App Group, so the sheet
/// and the app never write over each other.
struct PendingSourceNotes {
    struct Item: Codable, Equatable, Sendable {
        let note: SourceNote
        /// Where the sheet wrote it, in the vault.
        let path: String
        /// A post's card the sheet added to a note it did not make (today's,
        /// or one picked), as first written: the app writes the read card in its place.
        var card: String? = nil
    }

    /// Older than this, the page is not coming back.
    static let maxAge: TimeInterval = 7 * 24 * 3600
    let folder: URL

    /// Nil without the App Group (an unsigned build).
    static var shared: PendingSourceNotes? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup)
            .map { PendingSourceNotes(folder: $0.appendingPathComponent("Library/Application Support/SourceNotes", isDirectory: true)) }
    }

    func add(_ item: Item) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(item).write(to: file(item), options: .atomic)
    }

    func remove(_ item: Item) { try? FileManager.default.removeItem(at: file(item)) }

    /// Oldest first; the ones past `maxAge` are forgotten here.
    func items(now: Date = .now) -> [Item] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let items = files.compactMap { try? JSONDecoder().decode(Item.self, from: Data(contentsOf: $0)) }
        for old in items where now.timeIntervalSince(old.note.captured) > Self.maxAge { remove(old) }
        return items.filter { now.timeIntervalSince($0.note.captured) <= Self.maxAge }.sorted { $0.note.id < $1.note.id }
    }

    private func file(_ item: Item) -> URL { folder.appendingPathComponent(item.note.id + ".json") }
}
