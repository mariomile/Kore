import Foundation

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
    /// The site's own icon (`<link rel="icon">`), for a mention's pill.
    var iconURL: String? = nil
    /// A post's replies and likes, as X counts them: "1.2K replies · 48K likes".
    var stats: String? = nil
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
            // A short link read before it was followed kept LinkedIn's name: read again.
            previews = stored.filter {
                Date().timeIntervalSince($0.value.fetched) < Self.maxAge
                    && !(URL(string: $0.key)?.host?.lowercased() == "lnkd.in" && $0.value.site == "LinkedIn")
            }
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
        // A `lnkd.in` short link that leaves LinkedIn is a card for the page
        // it points to: a video, a post or a page like any pasted link.
        if url.host?.lowercased() == "lnkd.in", let target = await shortLinkTarget(url) {
            return await fetch(target)
        }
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
        guard let (html, final) = await load(url) else { return nil }
        return parsePage(html, url: final)
    }

    /// The page's HTML (the first 512 KB) and where it ended up.
    private static func load(_ url: URL) async -> (String, URL)? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        // Pages answer a browser with their tags; a bare client often gets less.
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { return nil }
        return (String(decoding: data.prefix(512 * 1024), as: UTF8.self), response.url ?? url)
    }

    /// Where a `lnkd.in` link goes: it answers with a "you are leaving
    /// LinkedIn" page whose button holds the address. Nil for a link that
    /// stays on LinkedIn (the page itself is the card then).
    private static func shortLinkTarget(_ url: URL) async -> URL? {
        guard let (html, final) = await load(url) else { return nil }
        if final.host?.lowercased() != "lnkd.in", !isLinkedIn(final) { return final }
        return shortLinkTarget(in: html)
    }

    static func shortLinkTarget(in html: String) -> URL? {
        guard let target = html.firstMatch(#"data-tracking-control-name="external_url_click"[^>]*href="([^"]+)""#)
            ?? html.firstMatch(#"href="([^"]+)"[^>]*data-tracking-control-name="external_url_click""#),
            let next = URL(string: decodeEntities(target)), next.host?.lowercased() != "lnkd.in",
            next.scheme?.hasPrefix("http") == true else { return nil }
        return next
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
                           site: meta("og:site_name") ?? host, imageURL: image, fetched: Date(), iconURL: icon(html, url: url))
    }

    /// The post id an X (or twitter.com) status link addresses.
    static func xPostID(_ url: URL) -> String? { LinkLooks.xPostID(url) }

    /// The page's touch icon or favicon, else the site's `/favicon.ico`.
    static func icon(_ html: String, url: URL) -> String? {
        for rel in ["apple-touch-icon", "icon", "shortcut icon"] {
            for pattern in [#"<link[^>]+rel=["']\#(rel)["'][^>]*href=["']([^"']+)["']"#, #"<link[^>]+href=["']([^"']+)["'][^>]*rel=["']\#(rel)["']"#] {
                if let r = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
                   let href = String(html[r]).firstMatch(#"href=["']([^"']+)["']"#),
                   let resolved = URL(string: decodeEntities(href), relativeTo: url)?.absoluteURL, resolved.scheme?.hasPrefix("http") == true {
                    return resolved.absoluteString
                }
            }
        }
        guard let scheme = url.scheme, let host = url.host else { return nil }
        return "\(scheme)://\(host)/favicon.ico"
    }

    /// The post or video a snapshot comment Tauri saved describes, so a
    /// Preview reads offline before (or without) a fetch.
    func seed(_ url: String, snapshot line: String) {
        guard previews[url] == nil, let (kind, data) = LinkLooks.snapshot(line) else { return }
        switch kind {
        case "x-post":
            let author = data["author"] as? [String: Any] ?? [:]
            let words = ((data["body"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined()
            let photo = ((data["media"] as? [[String: Any]])?.first).flatMap { ($0["url"] as? String) ?? ($0["thumbnail"] as? String) }
            previews[url] = LinkPreview(kind: .post, title: author["name"] as? String ?? "", description: words, site: "x.com", imageURL: photo,
                                        handle: author["handle"] as? String, avatarURL: author["avatar"] as? String, fetched: .distantPast)
        case "youtube-video":
            guard let title = data["title"] as? String else { return }
            previews[url] = LinkPreview(kind: .video, title: title, description: nil, site: "YouTube", imageURL: data["thumbnail_url"] as? String,
                                        handle: data["author_name"] as? String, avatarURL: nil, fetched: .distantPast)
        default: return
        }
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
        let counts = [(json["conversation_count"] as? Int, "replies"), (json["favorite_count"] as? Int, "likes")]
            .compactMap { n, word in n.map { "\(Self.count($0)) \(word)" } }
        return LinkPreview(kind: .post, title: name, description: decodeEntities(words).trimmingCharacters(in: .whitespacesAndNewlines),
                           site: "x.com", imageURL: photo, handle: handle, avatarURL: avatar, fetched: Date(),
                           stats: counts.isEmpty ? nil : counts.joined(separator: "   "))
    }

    /// 1234 → "1.2K", 48000 → "48K", as X writes counts.
    static func count(_ n: Int) -> String {
        func short(_ v: Double, _ unit: String) -> String {
            let text = v < 10 ? String(format: "%.1f", v) : String(format: "%.0f", v)
            return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + unit
        }
        if n >= 1_000_000 { return short(Double(n) / 1_000_000, "M") }
        if n >= 1_000 { return short(Double(n) / 1_000, "K") }
        return "\(n)"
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
