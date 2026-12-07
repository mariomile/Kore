import Foundation

/// Readwise (books, articles, tweets, podcasts: everything synced to
/// Readwise) through its export API, one note per source document. A
/// highlight's identity is its `readwise.io/open/<id>` link, so a later run
/// appends only highlights the note does not already carry: edits, reordering
/// and deletions the user made stay untouched. A port of
/// packages/core/src/connectors/readwise.ts, note format included.
///
/// API reference: https://readwise.io/api_deets
enum Readwise {
    private static let apiBase = "https://readwise.io/api/v2"

    struct Tag: Decodable { let name: String }

    struct Highlight: Decodable {
        let id: Int
        let external_id: String?
        let text: String
        let note: String?
        let location: Double?
        let highlighted_at: String?
        let is_discard: Bool?
        let tags: [Tag]?
    }

    struct Book: Decodable {
        let user_book_id: Int
        let title: String?
        let readable_title: String?
        let author: String?
        let category: String?
        let source_url: String?
        let unique_url: String?
        let summary: String?
        let book_tags: [Tag]?
        let highlights: [Highlight]
    }

    struct ExportPage: Decodable {
        let nextPageCursor: String?
        let results: [Book]

        enum CodingKeys: String, CodingKey { case nextPageCursor, results }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            results = try c.decode([Book].self, forKey: .results)
            // The cursor is a string or a number.
            if let s = try? c.decodeIfPresent(String.self, forKey: .nextPageCursor) { nextPageCursor = s }
            else if let n = try? c.decodeIfPresent(Int.self, forKey: .nextPageCursor) { nextPageCursor = String(n) }
            else { nextPageCursor = nil }
        }
    }

    private static func authHeaders(_ token: String) -> [String: String] { ["Authorization": "Token \(token)"] }

    /// The canonical link of one highlight, also its identity inside a note.
    static func highlightURL(_ id: Int) -> String { "https://readwise.io/open/\(id)" }

    private static func comparable(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static func tagSlug(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
    }

    private static func liveHighlights(_ book: Book) -> [Highlight] {
        book.highlights
            .filter { $0.is_discard != true && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { ($0.location ?? .greatestFiniteMagnitude) < ($1.location ?? .greatestFiniteMagnitude) }
    }

    private static func render(_ h: Highlight) -> String {
        let tags = (h.tags ?? []).map { " #\(tagSlug($0.name))" }.joined()
        var lines = ["- \(ConnectorMarkdown.indentContinuation(h.text, "  ")) ([View highlight](\(highlightURL(h.id))))\(tags)"]
        if let note = h.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            lines.append("  - **Note:** \(ConnectorMarkdown.indentContinuation(note, "    "))")
        }
        return lines.joined(separator: "\n")
    }

    /// A category as a `{category}` value (`articles` becomes `Articles`).
    static func categoryName(_ category: String?) -> String {
        let name = (category ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "" : name.prefix(1).uppercased() + name.dropFirst()
    }

    private static func bookURL(_ book: Book) -> String? { book.source_url ?? book.unique_url }

    private static func bookTitle(_ book: Book) -> String {
        let t = ConnectorMarkdown.headingText(book.readable_title ?? book.title ?? "")
        return t.isEmpty ? "Readwise \(book.user_book_id)" : t
    }

    /// The full markdown for a book's first sync; `tags` lead its tag list.
    static func renderBook(_ book: Book, tags: [String]) -> String {
        let title = bookTitle(book)
        let url = bookURL(book)
        var sections = ["# \(title)"]
        if let author = book.author, !author.isEmpty { sections.append("**Author:** \(ConnectorMarkdown.headingText(author))") }
        if let url, !url.isEmpty { sections.append("**Source:** <\(url)>") }
        if let summary = book.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty { sections.append(summary) }
        sections.append("## Highlights")
        sections.append(liveHighlights(book).map(render).joined(separator: "\n"))
        var allTags: [String] = []
        for t in tags + (book.book_tags ?? []).map({ tagSlug($0.name) }) where !allTags.contains(t) { allTags.append(t) }
        return ConnectorMarkdown.note([
            ("readwise_id", .text(String(book.user_book_id))),
            ("author", book.author.map { .text($0) }),
            ("category", book.category.map { .text($0) }),
            ("url", url.map { .text($0) }),
            ("tags", .list(allTags)),
        ], body: sections.joined(separator: "\n\n") + "\n")
    }

    /// Append the highlights `existing` does not carry yet, under a dated
    /// `### New highlights added` heading; nil when none are new.
    static func mergeBook(_ existing: String, _ book: Book, now: Date = Date()) -> String? {
        let ids = Set(MemoryText.matches(#"readwise\.io/open/(\d+)"#, in: existing).compactMap { $0[1].flatMap(Int.init) })
        let readerIds = Set(MemoryText.matches(#"read\.readwise\.io/read/([0-9a-z]+)"#, in: existing, options: .caseInsensitive).compactMap { $0[1]?.lowercased() })
        let text = comparable(existing)
        let fresh = liveHighlights(book).filter { h in
            if ids.contains(h.id) { return false }
            if let reader = h.external_id?.lowercased(), !reader.isEmpty, readerIds.contains(reader) { return false }
            let own = comparable(h.text)
            return own.isEmpty || !text.contains(own)
        }
        guard !fresh.isEmpty else { return nil }
        return ConnectorMarkdown.appendBlock(existing, "### New highlights added \(ConnectorEngine.day(now))\n\n\(fresh.map(render).joined(separator: "\n"))")
    }

    /// Whether `existing`, a file without a `readwise_id` at this book's path,
    /// is the Obsidian plugin's note for it: same source URL, or the plugin's marks.
    static func adopts(_ existing: String, _ book: Book) -> Bool {
        let (yaml, _) = MiniYAML.split(existing)
        if let url = MiniYAML.parse(yaml)["url"]?.string, !url.isEmpty, url == bookURL(book) { return true }
        return existing.contains("![rw-book-cover]") || existing.contains("readwise.io/")
    }

    private static func bookNote(_ book: Book, tags: [String]) -> ConnectorNote? {
        guard !liveHighlights(book).isEmpty else { return nil }
        return ConnectorNote(
            sourceId: String(book.user_book_id),
            fields: ["title": bookTitle(book), "category": categoryName(book.category), "author": ConnectorMarkdown.headingText(book.author ?? "")],
            source: renderBook(book, tags: tags),
            merge: { mergeBook($0, book) },
            adopts: { adopts($0, book) },
            day: nil,
            title: bookTitle(book))
    }

    private static func verify(_ token: String, _ fetch: HTTPFetch) async throws {
        var request = URLRequest(url: URL(string: "\(apiBase)/auth/")!)
        for (k, v) in authHeaders(token) { request.setValue(v, forHTTPHeaderField: k) }
        let (_, response) = try await fetch(request)
        if response.statusCode == 401 || response.statusCode == 403 { throw ConnectorError(kind: .auth, message: "Readwise rejected the access token") }
        guard (200..<300).contains(response.statusCode) else { throw ConnectorError(kind: .network, message: "Readwise: request failed (\(response.statusCode))") }
    }

    private static func fetchNotes(_ input: ConnectorFetchInput) -> AsyncThrowingStream<ConnectorNote, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var cursor: String?
                    repeat {
                        var items: [String] = []
                        if let since = input.since { items.append("updatedAfter=" + (isoString(since).addingPercentEncoding(withAllowedCharacters: HTTP.queryAllowed) ?? "")) }
                        if let cursor { items.append("pageCursor=" + (cursor.addingPercentEncoding(withAllowedCharacters: HTTP.queryAllowed) ?? "")) }
                        let query = items.joined(separator: "&")
                        let page = try await HTTP.getJSON(input.fetch, "\(apiBase)/export/" + (query.isEmpty ? "" : "?\(query)"),
                                                          headers: authHeaders(input.token), as: ExportPage.self, what: "Readwise export")
                        for book in page.results { if let note = bookNote(book, tags: input.tags) { continuation.yield(note) } }
                        cursor = page.nextPageCursor
                    } while cursor != nil && !input.isStale()
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func isoString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    static let definition = ConnectorDef(
        id: .readwise, label: "Readwise",
        detail: "Highlights from books, articles and podcasts, one note per source.",
        idKey: "readwise_id", defaultFolder: "Readwise", defaultPattern: "{title}",
        patternFields: ["title", "category", "author"],
        exampleFields: ["title": "Atomic Habits", "category": "Books", "author": "James Clear"],
        defaultTags: ["readwise"], options: [], dailyHeading: "Reading",
        tokenURL: URL(string: "https://readwise.io/access_token")!, tokenHint: nil,
        tokenLabel: "Access token", tokenNoun: "access token",
        overlap: 10 * 60, verify: verify, fetchNotes: fetchNotes)
}

extension ConnectorDef {
    static let readwise = Readwise.definition
}
