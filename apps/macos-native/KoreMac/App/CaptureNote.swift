import Foundation

/// A captured page as its own note, the shape Tauri's capture-note.ts and
/// capture-identity.ts write, so a capture made here or in Tauri reads, links
/// and enriches the same: `<notes>/capture-<day>-<time>-<ms>-<id>.md`, its
/// screenshot `<attachments>/<same name>.jpg`, `capture*` keys in its
/// frontmatter.
struct CaptureNote: Equatable, Sendable {
    /// `capture-2026-06-12-153022-845-7c9e`: file name, alias, picture name.
    let base: String
    let notePath: String
    let assetPath: String

    /// The name a capture gets: the local time it was made at, then the first
    /// four characters of its id.
    static func base(capturedAt: Date, id: String) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: capturedAt)
        // Rounded: a stamp's .845 is held as .84499999 in a Date.
        let ms = min(999, Int((Double(parts.nanosecond ?? 0) / 1_000_000).rounded()))
        return String(format: "capture-%04d-%02d-%02d-%02d%02d%02d-%03d-", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                      parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0, ms) + id.prefix(4).lowercased()
    }

    init(base: String, in vault: Vault) {
        self.base = base
        let notes = vault.newNoteFolder
        notePath = (notes.isEmpty ? "" : notes + "/") + base + ".md"
        assetPath = vault.attachmentFolder + "/" + base + ".jpg"
    }

    /// Whether `target` (a `[[link]]`'s, the last part of a path) names a capture note.
    static func isCapture(_ target: String) -> Bool {
        let name = target.split(separator: "/").last.map(String.init) ?? target
        return name.wholeMatch(of: /capture-\d{4}-\d{2}-\d{2}-\d{6}-\d{3}-[0-9a-f]{4}/) != nil
    }

    // MARK: The note

    /// What a capture shows before it is enriched; `pending` waits for the page's
    /// description, `skipped` (a private day) is never sent anywhere.
    enum Status: String, Sendable { case pending, done, skipped }

    /// The page title as a link can carry it, else the address's host.
    static func displayTitle(_ link: CaptureEnvelope.Link) -> String { displayTitle(title: link.title, url: link.url) }

    static func displayTitle(title: String, url address: String) -> String {
        let title = PastedResources.wikiLinkSafe(title)
        guard title.isEmpty else { return title }
        // `new URL(url).host`: the host with its port.
        guard let url = URL(string: address), let host = url.host(percentEncoded: false) else { return address }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    static let pageTextStart = "<!-- reflect-capture-page-text:start -->"
    static let pageTextEnd = "<!-- reflect-capture-page-text:end -->"

    /// The body `captureNoteBody` writes, byte for byte: its hash is how
    /// enrichment tells an untouched capture from one the user edited.
    func body(_ link: CaptureEnvelope.Link, hasScreenshot: Bool) -> String {
        let title = Self.displayTitle(link)
        var metadata = ["- URL: \(link.url)", Self.typeLine(link.url)]
        if let about = Self.trimmed(link.metaDescription) { metadata.append("- Description: " + Self.oneLine(about)) }
        var parts = ["# \(title)", metadata.joined(separator: "\n")]
        if let note = Self.trimmed(link.note) { parts.append("## Note\n\n\(note)") }
        if let selection = Self.trimmed(link.selection) { parts.append("## Selection\n\n\(selection)") }
        if let page = Self.trimmed(link.contentText) { parts.append("## Page Text\n\n\(Self.pageTextStart)\n\(page)\n\(Self.pageTextEnd)") }
        if hasScreenshot { parts.append("## Screenshot\n\n![\(title)](\(assetPath))") }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// The whole note: `body` under the frontmatter `captureNoteSource` sets, in
    /// its order. A page saved again (`existing`) keeps the properties the user
    /// gave its note, and starts its enrichment over.
    func source(_ link: CaptureEnvelope.Link, over existing: String? = nil, hasScreenshot: Bool, status: Status,
                selectionHash: String?, isPrivate: Bool) -> String {
        let body = self.body(link, hasScreenshot: hasScreenshot)
        let keys: [(String, FrontmatterValue?)] = [
            ("aliases", .list([base])),
            ("private", isPrivate ? .bool(true) : nil),
            ("captureUrl", .string(link.url)),
            ("capturedAt", .string(link.capturedAtText)),
            ("captureSource", .string(link.source)),
            ("captureStatus", .string(status.rawValue)),
            ("captureHash", .string(PastedResources.hash(body))),
            ("captureSelectionHash", selectionHash.map(FrontmatterValue.string)),
            ("captureScreenshot", hasScreenshot ? .string(assetPath) : nil),
            ("captureMetadataStatus", nil), ("captureProvider", nil), ("captureModel", nil),
            ("captureDailyFromTitle", nil), ("captureFinalizeStatus", nil),
        ]
        let start = existing.map { Self.replacingBody(of: $0, with: body) } ?? body
        // The first save set the alias: a refresh leaves the user's own beside it.
        return keys.dropFirst(existing == nil ? 0 : 1).reduce(start) { NoteText.settingProperty($0, key: $1.0, value: $1.1) }
    }

    /// `#capture`, and the tag of what the address points at when it is known (`linkKind`).
    static func typeLine(_ url: String) -> String {
        let tag = LinkKind.tag(of: url)
        return "- Type: #capture" + (tag.map { " #" + $0 } ?? "")
    }

    /// `source` with another body, its frontmatter kept as written.
    static func replacingBody(of source: String, with body: String) -> String {
        String(source[..<NoteText.splitFrontmatter(source).1.startIndex]) + body
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

/// What an address points at, from the address alone (core's link-kind.ts):
/// conservative, so anything it does not know is a plain link.
enum LinkKind {
    private static let extensions: [(Set<String>, String)] = [
        (["png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "bmp", "heic"], "image"),
        (["mp4", "webm", "mov", "m4v", "mkv"], "video"),
        (["mp3", "wav", "m4a", "aac", "ogg", "flac"], "audio"),
        (["pdf", "epub", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "csv", "rtf"], "document"),
    ]
    private static let hosts: [(String, String)] = [
        ("youtube.com", "video"), ("youtu.be", "video"), ("vimeo.com", "video"), ("twitch.tv", "video"),
        ("dailymotion.com", "video"), ("loom.com", "video"), ("soundcloud.com", "audio"), ("spotify.com", "audio"),
        ("podcasts.apple.com", "audio"), ("music.apple.com", "audio"), ("overcast.fm", "audio"),
        ("x.com", "post"), ("twitter.com", "post"), ("bsky.app", "post"), ("mastodon.social", "post"),
        ("threads.net", "post"), ("linkedin.com", "post"), ("reddit.com", "post"), ("instagram.com", "post"),
        ("imgur.com", "image"), ("flickr.com", "image"), ("arxiv.org", "document"), ("medium.com", "article"),
        ("substack.com", "article"), ("nytimes.com", "article"), ("theguardian.com", "article"), ("wikipedia.org", "article"),
    ]
    private static let forges = ["github.com", "gitlab.com", "codeberg.org", "bitbucket.org", "sr.ht"]
    private static let forgeSections: Set = ["about", "apps", "blog", "collections", "explore", "features", "issues", "marketplace",
                                             "notifications", "orgs", "pricing", "pulls", "search", "sponsors", "topics", "trending"]

    /// The tag a typed capture adds beside `#capture`, nil for a plain link.
    static func tag(of address: String) -> String? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host(percentEncoded: false)?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let path = url.path(percentEncoded: true)
        let suffix = path.hasSuffix("/") ? "" : (path as NSString).pathExtension.lowercased()
        if let hit = extensions.first(where: { $0.0.contains(suffix) }) { return hit.1 }
        let matches = { (suffix: String) in host == suffix || host.hasSuffix("." + suffix) }
        if forges.contains(where: matches) {
            let segments = path.split(separator: "/")
            return segments.count == 2 && !forgeSections.contains(segments[0].lowercased()) ? "repo" : nil
        }
        return hosts.first { matches($0.0) }?.1
    }
}

// MARK: - Enriching the body

/// The edits enrichment makes to a capture's drain-written body, as
/// capture-note.ts makes them: the caller has checked the body is unedited
/// (its hash), so a missing title or Type line is a bug, never user text.
extension CaptureNote {
    static let descriptionPrefix = "- Description: "
    private static let titleClip = 100
    private static let metaClip = 500

    /// The metadata lines: everything above the first `## ` section.
    private static func metadataEnd(_ body: String) -> String.Index {
        var index = body.startIndex
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") { return index }
            index = body.index(line.endIndex, offsetBy: 1, limitedBy: body.endIndex) ?? body.endIndex
        }
        return body.endIndex
    }

    /// The `- Description:` the body carries, nil when none (or empty).
    static func description(in body: String) -> String? {
        let head = body[..<metadataEnd(body)]
        guard let line = head.split(separator: "\n").first(where: { $0.hasPrefix(descriptionPrefix) }) else { return nil }
        let text = oneLine(String(line.dropFirst(descriptionPrefix.count)))
        return text.isEmpty ? nil : text
    }

    static func hasDescription(_ body: String) -> Bool {
        body[..<metadataEnd(body)].split(separator: "\n").contains { $0.hasPrefix(descriptionPrefix) }
    }

    /// The page text between the drain's markers, nil when the capture has none.
    static func pageText(in body: String) -> String? {
        let marker = "\n## Page Text\n\n\(pageTextStart)\n"
        guard let start = body.range(of: marker)?.upperBound,
              let end = body.range(of: pageTextEnd, range: start..<body.endIndex)?.lowerBound else { return nil }
        let text = body[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The body with its `- Description:` set, right below the Type line when new.
    static func withDescription(_ body: String, _ description: String) -> String {
        let end = metadataEnd(body)
        var lines = body[..<end].components(separatedBy: "\n")
        let line = descriptionPrefix + oneLine(description)
        if let index = lines.firstIndex(where: { $0.hasPrefix(descriptionPrefix) }) {
            lines[index] = line
        } else if let type = lines.firstIndex(where: { $0.hasPrefix("- Type: #capture") || $0.hasPrefix("- Type: #link") }) {
            lines.insert(line, at: type + 1)
        } else {
            return body
        }
        return lines.joined(separator: "\n") + body[end...]
    }

    /// The body under a new H1, its screenshot's alt text following.
    static func withTitle(_ body: String, _ title: String) -> String {
        guard body.hasPrefix("# ") else { return body }
        let lineEnd = body.firstIndex(of: "\n") ?? body.endIndex
        let old = String(body[body.index(body.startIndex, offsetBy: 2)..<lineEnd])
        guard old != title else { return body }
        var retitled = "# \(title)" + body[lineEnd...]
        let alt = "## Screenshot\n\n![\(old)]("
        if let range = retitled.range(of: alt, options: .backwards) {
            retitled.replaceSubrange(range, with: "## Screenshot\n\n![\(title)](")
        }
        return retitled
    }

    /// The body with a picture section at its end.
    static func withScreenshot(_ body: String, title: String, path: String) -> String {
        body + (body.hasSuffix("\n") ? "\n" : "\n\n") + "## Screenshot\n\n![\(title)](\(path))\n"
    }

    /// A page or model title as a capture shows it (`normalizedPageTitle`):
    /// link safe, cut at a word within 100 characters; nil when nothing is left.
    static func pageTitle(_ candidate: String) -> String? {
        let safe = clip(PastedResources.wikiLinkSafe(candidate), titleClip)
        return safe.isEmpty ? nil : safe
    }

    /// A scraped meta value: one line, at most 500 characters (`meta-scrape.ts`).
    static func metaValue(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let text = String(oneLine(raw).prefix(metaClip))
        return text.isEmpty ? nil : text
    }

    /// `clipAtWordBoundary`: the trailing partial word dropped, a hard cut
    /// when the first word alone is too long.
    static func clip(_ text: String, _ max: Int) -> String {
        guard text.count > max else { return text }
        let cut = String(text.prefix(max))
        let words = cut.replacing(/\s+\S*$/, with: "").trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? cut.trimmingCharacters(in: .whitespaces) : words
    }

    /// `[[base|from]]` in a day's note becomes `[[base|to]]`, only while the
    /// line still reads what Kore wrote (the user's own words win).
    static func retitled(_ daily: String, base: String, from: String, to: String) -> String {
        guard from != to, let range = daily.range(of: "[[\(base)|\(from)]]") else { return daily }
        return daily.replacingCharacters(in: range, with: "[[\(base)|\(to)]]")
    }
}
