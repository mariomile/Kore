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
        let ms = min(999, Int((Double(parts.nanosecond ?? 0) / 1_000_000).rounded(.down)))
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
    static func displayTitle(_ link: CaptureEnvelope.Link) -> String {
        let title = PastedResources.wikiLinkSafe(link.title)
        guard title.isEmpty else { return title }
        // `new URL(url).host`: the host with its port.
        guard let url = URL(string: link.url), let host = url.host(percentEncoded: false) else { return link.url }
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

    /// The whole note: `body` under the frontmatter `captureNoteSource` sets, in its order.
    func source(_ link: CaptureEnvelope.Link, hasScreenshot: Bool, status: Status, selectionHash: String?, isPrivate: Bool) -> String {
        let body = body(link, hasScreenshot: hasScreenshot)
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
        ]
        return keys.reduce(body) { text, key in key.1.map { NoteText.settingProperty(text, key: key.0, value: $0) } ?? text }
    }

    /// `#capture`, and the tag of what the address points at when it is known (`linkKind`).
    static func typeLine(_ url: String) -> String {
        let tag = LinkKind.tag(of: url)
        return "- Type: #capture" + (tag.map { " #" + $0 } ?? "")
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
    private static let extensions: [(Regex<Substring>, String)] = [
        (try! Regex(#"\.(png|jpe?g|gif|webp|avif|svg|bmp|heic)$"#).ignoresCase(), "image"),
        (try! Regex(#"\.(mp4|webm|mov|m4v|mkv)$"#).ignoresCase(), "video"),
        (try! Regex(#"\.(mp3|wav|m4a|aac|ogg|flac)$"#).ignoresCase(), "audio"),
        (try! Regex(#"\.(pdf|epub|docx?|pptx?|xlsx?|csv|rtf)$"#).ignoresCase(), "document"),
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
        if let hit = extensions.first(where: { path.firstMatch(of: $0.0) != nil }) { return hit.1 }
        let matches = { (suffix: String) in host == suffix || host.hasSuffix("." + suffix) }
        if forges.contains(where: matches) {
            let segments = path.split(separator: "/")
            return segments.count == 2 && !forgeSections.contains(segments[0].lowercased()) ? "repo" : nil
        }
        return hosts.first { matches($0.0) }?.1
    }
}
