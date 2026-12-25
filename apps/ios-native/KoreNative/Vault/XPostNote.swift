import Foundation

/// The X type, as core writes it (packages/core/src/x/post-note.ts and
/// post-card.ts): one note per X post in `Input/X`, tagged `X`, so the folder
/// is the type's table. The bookmark sync on Kore Cloud, Tauri's share sheet
/// and this app write the same note, byte for byte. Pure: no file is read or
/// written here, so the share sheet and the tests use it as they are.
enum XPostNote {
    /// The type's tag, on every post note.
    static let tag = "X"
    /// Where every post note lives, and the type's own folder.
    static let folder = "Input/X"
    /// The section under the card that is the user's own.
    static let ownNotesHeading = "Le mie note"
    /// The note every card links, so its backlinks list every post.
    static let postsNote = "X posts"
    /// The daily section a saved post's line goes under.
    static let dailySection = "Links"

    /// How a post reached the vault (`XPostOrigin`).
    enum Origin: String { case bookmark, share }

    // MARK: Title

    /// At most this many UTF-16 units of the post's words go in a title, as core counts them.
    private static let titleWordsChars = 48

    /// What a file name or a wiki link cannot hold (`UNSAFE_TITLE_CHARS`).
    private static let unsafe = #"[\\/:*?"<>|#^\[\]]"#

    /// The post's first words, plain: links and markup out, cut at a word (`firstWords`).
    static func firstWords(_ words: String) -> String {
        let plain = words
            .replacing(/!\[[^\]]*\]\([^)]*\)/, with: " ")
            .replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) }
            .replacing(/https?:\/\/\S+/, with: " ")
            .replacingOccurrences(of: "[*_`~>]", with: "", options: .regularExpression)
            .replacingOccurrences(of: unsafe, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let units = plain as NSString
        guard units.length > titleWordsChars else { return trimmedEnd(plain) }
        let cut = units.substring(to: titleWordsChars + 1) as NSString
        let space = cut.range(of: " ", options: .backwards).location
        return trimmedEnd(space != NSNotFound && space > 12 ? cut.substring(to: space) : cut.substring(to: titleWordsChars))
    }

    private static func trimmedEnd(_ text: String) -> String {
        text.replacingOccurrences(of: #"[\s.,;!?…-]+$"#, with: "", options: .regularExpression)
    }

    /// "Andrej Karpathy, There's a new kind of coding" (`xPostTitle`); with no
    /// words, who and the day; with no name, the `@handle`.
    static func title(name: String, handle: String, words: String, day: String?) -> String {
        let named = name.replacingOccurrences(of: unsafe, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let who = named.isEmpty ? "@\(handle)" : named
        let what = firstWords(words)
        if !what.isEmpty { return "\(who), \(what)" }
        return day.map { "\(who), \($0)" } ?? who
    }

    /// The title with the post's day, for the second post that would share one.
    static func dated(_ title: String, day: String) -> String { "\(title) (\(day))" }

    /// The titles to try for a post, in order (`xPostTitles`): the title, then
    /// with the post's day, then with its id, which no other post shares.
    static func titles(_ title: String, day: String?, id: String) -> [String] {
        [title] + (day.map { [dated(title, day: $0)] } ?? []) + ["\(title) (\(id))"]
    }

    /// The line today's daily gets for a post saved that day (`xDailyLine`).
    static func dailyLine(_ title: String) -> String { "- 𝕏 [[\(title)]]" }

    // MARK: Card

    struct Author: Equatable, Sendable {
        var name: String
        var handle: String
        var posted: Date?
        /// The profile picture to draw 40px wide: a vault path, or X's own address.
        var avatar: String?
    }

    /// The post an author quoted, drawn inside the quote under the words.
    struct Quoted: Codable, Equatable, Sendable {
        var url: String
        var name: String
        var handle: String
        var words: String
    }

    /// Kore's one Markdown card for an X post (`xPostCard`): a list item whose
    /// line says who wrote it and when and links [[X posts]]; quoted under it
    /// the words, the pictures, a video's link and the quoted post; then the
    /// user's own words. `author` nil (a post that could not be read): the link alone.
    static func card(url: String, author: Author?, words: String, images: [String], video: Bool = false,
                     quoted: Quoted? = nil, note: String = "") -> String {
        var quote: [String] = []
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { quote.append(words) }
        quote += images.map { "![](\(SourceNote.destination($0)))" }
        if video { quote.append(link(url, "▶ Watch the video on X")) }
        if let quoted { quote.append(block(quoted)) }
        var children = quote.isEmpty ? [] : [quotedText(quote.joined(separator: "\n\n"))]
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { children.append(note) }
        let head = "- " + byline(url: url, author: author)
        // Two spaces in on every line with text: the item's own children.
        let body = children.joined(separator: "\n\n").components(separatedBy: "\n").map { $0.isEmpty ? $0 : "  " + $0 }.joined(separator: "\n")
        // A blank line under the byline, as the editor writes the item back.
        return body.isEmpty ? head : head + "\n\n" + body
    }

    /// What the post's link says when nobody knows its day.
    static let noDay = "Post on X"

    private static func byline(url: String, author: Author?) -> String {
        guard let author else {
            return "\(link(url, urlHandle(url).map { "@" + $0 } ?? noDay)) [[\(postsNote)]]"
        }
        let name = escaped(author.name)
        return ((author.avatar.map { ["![|40](\(SourceNote.destination($0)))"] } ?? []) + (name.isEmpty ? [] : ["**\(name)**"]) + [
            link("https://x.com/\(author.handle)", "@\(author.handle)"),
            link(url, author.posted.map(day) ?? noDay),
            "[[\(postsNote)]]",
        ]).joined(separator: " ")
    }

    private static func block(_ post: Quoted) -> String {
        let name = escaped(post.name)
        let head = ((name.isEmpty ? [] : ["**\(name)**"]) + [link(post.url, "@\(post.handle)")]).joined(separator: " ")
        let words = post.words.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? head : head + "\n" + words
    }

    /// `[label](url)`, the label's own brackets escaped (`markdownLink`).
    private static func link(_ url: String, _ label: String) -> String {
        "[\(label.replacing(/[\[\]\\]/) { "\\" + $0.output })](\(url))"
    }

    private static func escaped(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/[\\*_`\[\]]/) { "\\" + $0.output }
    }

    /// `text` as a Markdown quote, one `> ` per line, blank lines kept as `>`.
    static func quotedText(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: /\r?\n/, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> " + String($0) }.joined(separator: "\n")
    }

    /// The `@handle` an `x.com/<handle>/status/<id>` link names; nil for `/i/status/…`.
    static func urlHandle(_ url: String) -> String? {
        let handle = URL(string: url)?.path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
        return handle.isEmpty || handle == "i" ? nil : handle
    }

    /// The post's own link, whatever address it was shared with (`statusUrl`).
    static func statusURL(handle: String, id: String) -> String { "https://x.com/\(handle)/status/\(id)" }

    // MARK: Days

    /// `24 Feb 2025`, the UTC day: the same post reads the same wherever it was saved (`xPostDay`).
    static func day(_ date: Date) -> String { formatted(date, "d MMM yyyy", .gmt) }

    /// `2025-02-24`, the UTC day the post was written, as the `published` property.
    static func published(_ date: Date) -> String { formatted(date, "yyyy-MM-dd", .gmt) }

    /// `2026-12-21`, the day it reached the vault where the user is, as `captured`.
    static func captured(_ date: Date, in zone: TimeZone = .current) -> String { formatted(date, "yyyy-MM-dd", zone) }

    private static func formatted(_ date: Date, _ format: String, _ zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    // MARK: Note

    /// The note's source (`xPostNoteSource`): the columns the type shows, the
    /// H1, the card and the user's own section, with `note` under it.
    static func source(title: String, card: String, url: String, name: String, handle: String, published: String?,
                       collection: String?, origin: Origin, captured: String, note: String = "", id: String = SourceNote.newID()) -> String {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "# \(title)\n\n\(card.trimmingCharacters(in: .whitespacesAndNewlines))\n\n## \(ownNotesHeading)\n" + (note.isEmpty ? "" : "\n\(note)\n")
        let named = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let properties: [(String, FrontmatterValue?)] = [
            ("id", .string(id)),
            ("tags", .list([tag])),
            ("url", .string(url)),
            ("author", .string(named.isEmpty ? "@\(handle)" : named)),
            ("handle", .string("@\(handle)")),
            ("published", published.map(FrontmatterValue.string)),
            ("raccolta", collection.flatMap { $0.isEmpty ? nil : .string($0) }),
            ("source", .string(origin.rawValue)),
            ("captured", .string(captured)),
        ]
        for (key, value) in properties where value != nil { text = NoteText.settingProperty(text, key: key, value: value) }
        return text
    }
}
