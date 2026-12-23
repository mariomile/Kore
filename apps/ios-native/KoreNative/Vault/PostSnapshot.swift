import Foundation

/// An X post as a Preview shows it: what Tauri saves in the snapshot
/// comment after `![](https://x.com/…/status/…)` (Meowdown's `XPost`), or
/// what a fetch found when there is no comment. Platform-free, so the Mac
/// and the iPhone draw the same post.
final class PostSnapshot {
    struct Media {
        /// The photo, or a video's poster.
        let url: String
        let width: Double?
        let height: Double?
        let video: Bool
        /// Width over height, 16:9 when the post did not say.
        var ratio: Double {
            guard let width, let height, width > 0, height > 0 else { return 16.0 / 9.0 }
            return width / height
        }
    }

    let name: String
    let handle: String?
    let avatar: String?
    let created: Date?
    /// The post's words, links written out as text (Meowdown's body segments).
    let text: String
    let media: [Media]
    /// `Replying to @handle`.
    let replyTo: String?
    let quote: PostSnapshot?

    init(name: String, handle: String?, avatar: String?, created: Date?, text: String, media: [Media], replyTo: String?, quote: PostSnapshot?) {
        self.name = name
        self.handle = handle
        self.avatar = avatar
        self.created = created
        self.text = text
        self.media = media
        self.replyTo = replyTo
        self.quote = quote
    }

    /// Meowdown's `XPost` JSON, as Tauri writes it in the snapshot.
    convenience init?(_ data: [String: Any]) {
        let author = data["author"] as? [String: Any] ?? [:]
        let handle = (author["handle"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let name = (author["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? handle
        guard let name else { return nil }
        let words = ((data["body"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined()
        let media: [Media] = ((data["media"] as? [[String: Any]]) ?? []).compactMap { item in
            guard item["unavailable"] as? Bool != true else { return nil }
            let video = (item["type"] as? String).map { $0 != "photo" } ?? false
            guard let url = (video ? item["poster"] : item["url"]) as? String, url.lowercased().hasPrefix("https://") else { return nil }
            return Media(url: url, width: Self.number(item["width"]), height: Self.number(item["height"]), video: video)
        }
        self.init(name: name, handle: handle, avatar: (author["avatar"] as? String).flatMap { $0.lowercased().hasPrefix("https://") ? $0 : nil },
                  created: (data["createdAt"] as? String).flatMap(Self.date),
                  // The words as written, line breaks kept (Meowdown's pre-wrap body).
                  text: words.trimmingCharacters(in: .whitespacesAndNewlines),
                  media: media,
                  replyTo: ((data["replyTo"] as? [String: Any])?["handle"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                  quote: (data["quote"] as? [String: Any]).flatMap { PostSnapshot($0) })
    }

    /// A fetched post (no snapshot saved): the name, handle and words the
    /// preview found, its picture as the one photo.
    convenience init(_ preview: LinkPreview) {
        self.init(name: preview.title.isEmpty ? (preview.handle ?? "") : preview.title, handle: preview.handle, avatar: preview.avatarURL, created: nil,
                  text: preview.description ?? "", media: preview.imageURL.map { [Media(url: $0, width: nil, height: nil, video: false)] } ?? [],
                  replyTo: nil, quote: nil)
    }

    /// The post a Preview line shows: its saved snapshot, else what a fetch
    /// found (`remote`: never asked for from a private note).
    static func of(line: String, url: String, remote: Bool = true) -> PostSnapshot? {
        // Restyles and draws ask for the same line over and over: parse its
        // snapshot once.
        if let post = parsed.object(forKey: line as NSString) { return post }
        if let (kind, data) = EmbedSnapshot.parse(line), kind == "x-post", let post = PostSnapshot(data) {
            parsed.setObject(post, forKey: line as NSString)
            return post
        }
        guard remote, let preview = LinkPreviews.shared.preview(url), preview.kind == .post else { return nil }
        return PostSnapshot(preview)
    }

    /// Meowdown's date: month and day, the year too when it is not this
    /// year's ("17 Dec", "3 Mar 2025" in the reader's own order).
    /// Drawn on every frame a card is on screen, so its formatters are kept.
    static func dateLabel(_ date: Date, now: Date = Date(), locale: Locale = .current) -> String {
        let calendar = Calendar.current
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let template = sameYear ? "MMMd" : "MMMdyyyy"
        let key = "\(locale.identifier) \(template)" as NSString
        if let format = labels.object(forKey: key) { return format.string(from: date) }
        let format = DateFormatter()
        format.locale = locale
        format.setLocalizedDateFormatFromTemplate(template)
        labels.setObject(format, forKey: key)
        return format.string(from: date)
    }

    nonisolated(unsafe) private static let parsed = NSCache<NSString, PostSnapshot>()
    nonisolated(unsafe) private static let labels = NSCache<NSString, DateFormatter>()
    nonisolated(unsafe) private static let iso: (fractions: ISO8601DateFormatter, whole: ISO8601DateFormatter) = {
        let fractions = ISO8601DateFormatter()
        fractions.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        return (fractions, whole)
    }()

    private static func date(_ text: String) -> Date? {
        iso.fractions.date(from: text) ?? iso.whole.date(from: text)
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
    }
}

/// A YouTube video as a Preview shows it: the saved snapshot's title and
/// channel (oEmbed's fields), else what a fetch found.
struct VideoSnapshot: Equatable {
    let id: String
    let title: String
    let channel: String?

    /// YouTube's own still for the video.
    var poster: String { "https://i.ytimg.com/vi/\(id)/hqdefault.jpg" }

    static func of(line: String, url: String, remote: Bool = true) -> VideoSnapshot? {
        guard let id = LinkIDs.youtube(url) else { return nil }
        if let (kind, data) = EmbedSnapshot.parse(line), kind == "youtube-video", let title = data["title"] as? String, !title.isEmpty {
            return VideoSnapshot(id: id, title: title, channel: (data["author_name"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        }
        guard remote else { return nil }
        let preview = LinkPreviews.shared.preview(url)
        return VideoSnapshot(id: id, title: preview?.title ?? "", channel: preview?.handle)
    }
}
