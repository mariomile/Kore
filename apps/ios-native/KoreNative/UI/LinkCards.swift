import UIKit

/// What a link card shows: a page's title, description, site and picture,
/// or an X post's author and words, as Tauri's link-preview.ts reads them.
struct LinkPreview: Codable {
    enum Kind: String, Codable { case page, post, video }
    var kind: Kind
    var title: String
    var description: String?
    var site: String
    var imageURL: String?
    /// A post's author handle (without `@`) and face.
    var handle: String?
    var avatarURL: String?
    var fetched: Date
}

/// Link previews by URL: fetched once (a page's OpenGraph tags, an X post
/// from the syndication endpoint X's own embeds read), kept on disk for a
/// week as Tauri keeps them, so a card reads offline. `onChange` asks the
/// editor to lay the cards out again when one arrives.
final class LinkPreviews {
    static let shared = LinkPreviews()
    static let changed = Notification.Name("koreLinkPreviewArrived")

    private var previews: [String: LinkPreview] = [:]
    private var failed: Set<String> = []
    private var loading: Set<String> = []
    private let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("kore-link-previews.json")
    private static let maxAge: TimeInterval = 7 * 24 * 3600

    private init() {
        if let data = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode([String: LinkPreview].self, from: data) {
            previews = stored.filter { Date().timeIntervalSince($0.value.fetched) < Self.maxAge }
        }
    }

    /// The preview for `url`, or nil while it loads (the fetch starts here)
    /// or when the page names itself nothing.
    func preview(_ url: String) -> LinkPreview? {
        if let preview = previews[url] { return preview }
        guard !failed.contains(url), !loading.contains(url), let target = URL(string: url) else { return nil }
        loading.insert(url)
        Task.detached(priority: .utility) {
            let preview = await Self.fetch(target)
            await MainActor.run { self.arrived(url, preview) }
        }
        return nil
    }

    @MainActor private func arrived(_ url: String, _ preview: LinkPreview?) {
        loading.remove(url)
        guard let preview else { failed.insert(url); return }
        previews[url] = preview
        if let data = try? JSONEncoder().encode(previews) { try? data.write(to: file, options: .atomic) }
        NotificationCenter.default.post(name: Self.changed, object: url)
    }

    // MARK: Fetch

    private static func fetch(_ url: URL) async -> LinkPreview? {
        if let id = xPostID(url) { return await fetchPost(id) }
        if EmbedSyntax.youtubeId(url.absoluteString) != nil { return await fetchVideo(url) }
        // A LinkedIn feed link goes to the sign-in wall; its embed page is public.
        let url = linkedInEmbed(url) ?? url
        guard var preview = await fetchPage(url) else { return nil }
        if isLinkedIn(url) {
            preview.title = cleanLinkedInTitle(preview.title)
            preview.site = "LinkedIn"
        }
        return preview
    }

    private static func fetchPage(_ url: URL) async -> LinkPreview? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        // Pages answer a browser with their tags; a bare client often gets less.
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { return nil }
        let html = String(decoding: data.prefix(512 * 1024), as: UTF8.self)
        // A `lnkd.in` short link that leaves LinkedIn answers with a "you are
        // leaving" page: the card is for the page it points to.
        if url.host?.lowercased() == "lnkd.in",
           let target = html.firstMatch(#"data-tracking-control-name="external_url_click"[^>]*href="([^"]+)""#) ?? html.firstMatch(#"href="([^"]+)"[^>]*data-tracking-control-name="external_url_click""#),
           let next = URL(string: decodeEntities(target)), next.host?.lowercased() != "lnkd.in" {
            return await fetchPage(next)
        }
        return parsePage(html, url: response.url ?? url)
    }

    /// LinkedIn, including its `lnkd.in` short links (Kore's isLinkedInUrl).
    static func isLinkedIn(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "linkedin.com" || host.hasSuffix(".linkedin.com") || host == "lnkd.in"
    }

    /// The public embed page for a `/feed/update/urn:li:…` link.
    static func linkedInEmbed(_ url: URL) -> URL? {
        guard isLinkedIn(url), let urn = url.path.firstMatch(#"^/feed/update/(urn:li:(?:activity|share|ugcPost):\d+)/?$"#) else { return nil }
        return URL(string: "https://www.linkedin.com/embed/feed/update/\(urn)")
    }

    /// LinkedIn titles carry their own chrome ("<post> | <name> posted on the topic | LinkedIn").
    static func cleanLinkedInTitle(_ title: String) -> String {
        var parts = title.components(separatedBy: " | ")
        if parts.count > 1, parts.last?.trimmingCharacters(in: .whitespaces) == "LinkedIn" { parts.removeLast() }
        if parts.count > 1, parts.last?.hasSuffix(" posted on the topic") == true { parts.removeLast() }
        let joined = parts.joined(separator: " | ").trimmingCharacters(in: .whitespaces)
        return joined.isEmpty ? title : joined
    }

    /// `og:title` (else `<title>`), `og:description`, `og:site_name` (else
    /// the host without `www.`) and `og:image`, resolved against the page.
    static func parsePage(_ html: String, url: URL) -> LinkPreview? {
        func meta(_ key: String) -> String? {
            for pattern in [
                #"<meta[^>]+(?:property|name)=["']\#(key)["'][^>]*content=["']([^"']*)["']"#,
                #"<meta[^>]+content=["']([^"']*)["'][^>]*(?:property|name)=["']\#(key)["']"#,
            ] {
                if let r = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
                   let value = String(html[r]).firstMatch(#"content=["']([^"']*)["']"#) {
                    let clean = decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { return clean }
                }
            }
            return nil
        }
        let titleTag = html.firstMatch(#"<title[^>]*>([^<]*)</title>"#).map(decodeEntities)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let title = meta("og:title") ?? meta("twitter:title") ?? titleTag.flatMap({ $0.isEmpty ? nil : $0 }) else { return nil }
        let host = (url.host ?? "").replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
        let image = (meta("og:image") ?? meta("twitter:image")).flatMap { URL(string: $0, relativeTo: url)?.absoluteURL.absoluteString }
        return LinkPreview(kind: .page, title: title, description: meta("og:description") ?? meta("description"),
                           site: meta("og:site_name") ?? host, imageURL: image, fetched: Date())
    }

    /// The post id an X (or twitter.com) status link addresses.
    static func xPostID(_ url: URL) -> String? {
        guard let host = url.host?.lowercased(), ["x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com"].contains(host) else { return nil }
        return url.path.firstMatch(#"^/(?:\w{1,15}|i(?:/web)?)/status(?:es)?/(\d{1,20})(?:/|$)"#)
    }

    /// A positive number in base 36 as JavaScript's `toString(36)` writes
    /// it (V8's DoubleToRadixCString): the fraction runs only as long as it
    /// takes to tell the number apart from its neighbours.
    static func base36(_ value: Double) -> String {
        let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        var integer = value.rounded(.down)
        var fraction = value - integer
        var delta = max(0.5 * (value.nextUp - value), Double.leastNonzeroMagnitude)
        var digits: [Character] = []
        if fraction >= delta {
            repeat {
                fraction *= 36
                delta *= 36
                let digit = Int(fraction)
                digits.append(chars[digit])
                fraction -= Double(digit)
                if fraction > 0.5 || (fraction == 0.5 && digit & 1 == 1), fraction + delta > 1 {
                    // Round up, carrying through trailing z's into the integer.
                    while true {
                        guard let last = digits.popLast() else { integer += 1; break }
                        let d = chars.firstIndex(of: last)!
                        if d + 1 < 36 { digits.append(chars[d + 1]); break }
                    }
                    break
                }
            } while fraction >= delta
        }
        var whole = integer == 0 ? "0" : ""
        while integer >= 1 {
            let d = Int(integer.truncatingRemainder(dividingBy: 36))
            whole.insert(chars[d], at: whole.startIndex)
            integer = (integer / 36).rounded(.down)
        }
        return digits.isEmpty ? whole : whole + "." + String(digits)
    }

    /// A YouTube video from YouTube's oEmbed answer, as core's `resolveYouTubeEmbed`:
    /// its title, channel and thumbnail. Nothing but the link is sent.
    private static func fetchVideo(_ url: URL) async -> LinkPreview? {
        var parts = URLComponents(string: "https://www.youtube.com/oembed")!
        parts.queryItems = [URLQueryItem(name: "url", value: url.absoluteString), URLQueryItem(name: "format", value: "json")]
        guard let request = parts.url,
              let (data, response) = try? await URLSession.shared.data(from: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? String else { return nil }
        return LinkPreview(kind: .video, title: decodeEntities(title), description: nil, site: "YouTube",
                           imageURL: json["thumbnail_url"] as? String, handle: json["author_name"] as? String, avatarURL: nil, fetched: Date())
    }

    private static func fetchPost(_ id: String) async -> LinkPreview? {
        // The widget's own token derivation from the id, as Tauri's xSyndicationUrl.
        let token = base36((Double(id) ?? 0) / 1e15 * Double.pi).replacingOccurrences(of: #"0+|\."#, with: "", options: .regularExpression)
        guard let url = URL(string: "https://cdn.syndication.twimg.com/tweet-result?id=\(id)&lang=en&token=\(token)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["text"] as? String, let user = json["user"] as? [String: Any],
              let name = user["name"] as? String, let handle = user["screen_name"] as? String else { return nil }
        var words = text
        if let range = json["display_text_range"] as? [Int], range.count == 2 {
            let points = Array(text.unicodeScalars)
            let lo = max(0, min(range[0], points.count)), hi = max(lo, min(range[1], points.count))
            words = String(String.UnicodeScalarView(points[lo..<hi]))
        }
        for link in ((json["entities"] as? [String: Any])?["urls"] as? [[String: Any]]) ?? [] {
            if let short = link["url"] as? String, let shown = link["display_url"] as? String { words = words.replacingOccurrences(of: short, with: shown) }
        }
        let photo = ((json["photos"] as? [[String: Any]])?.first?["url"] as? String)
            ?? ((json["mediaDetails"] as? [[String: Any]])?.first?["media_url_https"] as? String)
        let avatar = (user["profile_image_url_https"] as? String)?.replacingOccurrences(of: "_normal.", with: "_bigger.")
        return LinkPreview(kind: .post, title: name, description: decodeEntities(words).trimmingCharacters(in: .whitespacesAndNewlines),
                           site: "x.com", imageURL: photo, handle: handle, avatarURL: avatar, fetched: Date())
    }

    private static func decodeEntities(_ text: String) -> String {
        var out = text
        for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " ")] {
            out = out.replacingOccurrences(of: entity, with: char)
        }
        return out
    }
}

private extension String {
    /// The first capture group of `pattern`, case-insensitive.
    func firstMatch(_ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: self, range: NSRange(location: 0, length: (self as NSString).length)),
              m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else { return nil }
        return (self as NSString).substring(with: m.range(at: 1))
    }
}

/// A link card laid out at one width: the room it takes above its line and
/// how it draws there. A page: title, description and site, its picture on
/// the right. A post: the face, name and handle, then the words and photo.
final class LinkCard: NSObject {
    let url: String
    let preview: LinkPreview
    let size: CGSize
    let indent: CGFloat
    /// `compact` is one row, `large` puts the picture across the top (an `embed` fence says which).
    let layout: EmbedSyntax.Layout

    private static let pad = Tokens.space3
    private static let thumb: CGFloat = 64
    private static let face: CGFloat = 36

    init(url: String, preview: LinkPreview, width: CGFloat, indent: CGFloat, layout: EmbedSyntax.Layout = .card) {
        self.url = url
        self.preview = preview
        self.indent = indent
        self.layout = preview.kind == .page ? layout : .card
        let text = Self.textWidth(preview, width, self.layout)
        var height = Self.pad * 2
        switch preview.kind {
        case .page where self.layout == .compact:
            height += 20
        case .page where self.layout == .large && preview.imageURL != nil:
            height += (width - Self.pad * 2) * 9 / 16 + Tokens.space2 + Self.measure(Self.title(preview), text) + Tokens.space1 + Self.measure(Self.site(preview), text)
            if let d = Self.description(preview) { height += Tokens.space1 + Self.measure(d, text) }
        case .page:
            height += Self.measure(Self.title(preview), text) + Tokens.space1 + Self.measure(Self.site(preview), text)
            if let d = Self.description(preview) { height += Tokens.space1 + Self.measure(d, text) }
            if preview.imageURL != nil { height = max(height, Self.thumb + Self.pad * 2) }
        case .post:
            height += Self.face
            if let d = Self.description(preview) { height += Tokens.space2 + Self.measure(d, text) }
            if preview.imageURL != nil { height += Tokens.space2 + (width - Self.pad * 2) * 9 / 16 }
        case .video:
            // The thumbnail across the top, the title and the channel under it.
            height += (width - Self.pad * 2) * 9 / 16 + Tokens.space2 + Self.measure(Self.title(preview), text)
            if preview.handle != nil { height += Tokens.space1 + Self.measure(Self.site(preview), text) }
        }
        size = CGSize(width: width, height: ceil(height))
    }

    private static func textWidth(_ p: LinkPreview, _ width: CGFloat, _ layout: EmbedSyntax.Layout) -> CGFloat {
        width - pad * 2 - (p.kind == .page && p.imageURL != nil && layout == .card ? thumb + pad : 0)
    }

    private static func measure(_ s: NSAttributedString, _ width: CGFloat) -> CGFloat {
        ceil(s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil).height)
    }

    private static func title(_ p: LinkPreview) -> NSAttributedString {
        NSAttributedString(string: limited(p.title, lines: 2, chars: 110), attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text])
    }

    private static func description(_ p: LinkPreview) -> NSAttributedString? {
        guard let d = p.description, !d.isEmpty else { return nil }
        let post = p.kind == .post
        return NSAttributedString(string: limited(d, lines: post ? 8 : 2, chars: post ? 420 : 140), attributes: [
            .font: Tokens.inter(post ? 15 : 13), .foregroundColor: post ? Tokens.text : Tokens.textSecondary,
        ])
    }

    private static func site(_ p: LinkPreview) -> NSAttributedString {
        NSAttributedString(string: p.site, attributes: [.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted])
    }

    /// Long text cut at a word with an ellipsis, so the card's height is known.
    private static func limited(_ text: String, lines: Int, chars: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n\n", with: "\n")
        guard flat.count > chars else { return flat }
        let cut = flat.prefix(chars)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    /// The card's frame from the top-left of its paragraph's fragment.
    var frame: CGRect { CGRect(x: indent, y: Tokens.space1, width: size.width, height: size.height) }

    func draw(at origin: CGPoint, images: EditorImages?, traits: UITraitCollection) {
        let rect = frame.offsetBy(dx: origin.x, dy: origin.y)
        Tokens.surfaceHover.resolvedColor(with: traits).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: Tokens.radiusXl).fill()
        let inner = rect.insetBy(dx: Self.pad, dy: Self.pad)
        let textWidth = Self.textWidth(preview, size.width, layout)
        func picture(_ source: String?, in frame: CGRect, round: Bool, initials: String? = nil) {
            let path = round ? UIBezierPath(ovalIn: frame) : UIBezierPath(roundedRect: frame, cornerRadius: Tokens.radiusLg)
            guard let source, let image = images?.image(source, width: frame.width) else {
                // No picture yet (or none at all): the author's initials, never an empty circle.
                if round, let initials, !initials.isEmpty {
                    Initials.drawDisc(initials, in: frame, traits: traits)
                } else {
                    Tokens.surfaceActive.resolvedColor(with: traits).setFill()
                    path.fill()
                }
                return
            }
            UIGraphicsGetCurrentContext()?.saveGState()
            path.addClip()
            let scale = max(frame.width / image.size.width, frame.height / image.size.height)
            let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: frame.midX - drawn.width / 2, y: frame.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
            UIGraphicsGetCurrentContext()?.restoreGState()
        }
        func text(_ s: NSAttributedString, at y: CGFloat, x: CGFloat = inner.minX, width: CGFloat = textWidth) -> CGFloat {
            let h = Self.measure(s, width)
            s.draw(with: CGRect(x: x, y: y, width: width, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            return y + h
        }
        switch preview.kind {
        case .page where layout == .compact:
            let line = NSMutableParagraphStyle()
            line.lineBreakMode = .byTruncatingTail
            let site = Self.site(preview)
            let room = inner.width - min(site.size().width, 110) - Tokens.space2
            NSAttributedString(string: preview.title, attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text, .paragraphStyle: line])
                .draw(with: CGRect(x: inner.minX, y: inner.minY, width: room, height: 20), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            site.draw(at: CGPoint(x: inner.maxX - min(site.size().width, 110), y: inner.minY + 2))
        case .page where layout == .large && preview.imageURL != nil:
            let thumb = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.width * 9 / 16)
            picture(preview.imageURL, in: thumb, round: false)
            var y = text(Self.title(preview), at: thumb.maxY + Tokens.space2) + Tokens.space1
            if let d = Self.description(preview) { y = text(d, at: y) + Tokens.space1 }
            _ = text(Self.site(preview), at: y)
        case .page:
            var y = text(Self.title(preview), at: inner.minY) + Tokens.space1
            if let d = Self.description(preview) { y = text(d, at: y) + Tokens.space1 }
            _ = text(Self.site(preview), at: y)
            if preview.imageURL != nil {
                picture(preview.imageURL, in: CGRect(x: inner.maxX - Self.thumb, y: inner.minY, width: Self.thumb, height: Self.thumb), round: false)
            }
        case .video:
            let thumb = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.width * 9 / 16)
            picture(preview.imageURL, in: thumb, round: false)
            // A play button over the picture: a round scrim with the glyph.
            let disc = CGRect(x: thumb.midX - 26, y: thumb.midY - 26, width: 52, height: 52)
            Tokens.scrim.withAlphaComponent(0.55).setFill()
            UIBezierPath(ovalIn: disc).fill()
            UIImage.kore("Play", size: 24)?.withTintColor(Tokens.textOnAccent, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: disc.midX - 11, y: disc.midY - 12, width: 24, height: 24))
            let after = text(Self.title(preview), at: thumb.maxY + Tokens.space2) + Tokens.space1
            if let author = preview.handle {
                _ = text(NSAttributedString(string: author + " · YouTube", attributes: [.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted]), at: after)
            }
        case .post:
            picture(preview.avatarURL, in: CGRect(x: inner.minX, y: inner.minY, width: Self.face, height: Self.face), round: true, initials: Initials.of(preview.title.isEmpty ? (preview.handle ?? "") : preview.title))
            let name = NSAttributedString(string: preview.title, attributes: [.font: Tokens.inter(15, .semibold), .foregroundColor: Tokens.text])
            let handle = NSAttributedString(string: "@" + (preview.handle ?? ""), attributes: [.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted])
            let x = inner.minX + Self.face + Tokens.space2
            let after = text(name, at: inner.minY, x: x, width: inner.width - Self.face - Tokens.space2)
            _ = text(handle, at: after, x: x, width: inner.width - Self.face - Tokens.space2)
            var y = inner.minY + Self.face + Tokens.space2
            if let d = Self.description(preview) { y = text(d, at: y) + Tokens.space2 }
            if preview.imageURL != nil {
                picture(preview.imageURL, in: CGRect(x: inner.minX, y: y, width: inner.width, height: inner.width * 9 / 16), round: false)
            }
        }
    }
}

/// One or two letters for a person with no picture: "Ada Lovelace" → "AL".
enum Initials {
    static func of(_ name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }

    /// A round face with no picture: the initials in the accent on an
    /// accent-tinted disc (a disc alone when there are no letters).
    static func drawDisc(_ initials: String, in frame: CGRect, traits: UITraitCollection) {
        Tokens.accentSoft.resolvedColor(with: traits).setFill()
        UIBezierPath(ovalIn: frame).fill()
        guard !initials.isEmpty else { return }
        let mark = NSAttributedString(string: initials, attributes: [.font: Tokens.inter(frame.height * 0.4, .semibold), .foregroundColor: Tokens.accent.resolvedColor(with: traits)])
        let size = mark.size()
        mark.draw(at: CGPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
    }
}
