import Foundation

/// How one web link reads in a note. The look is the Markdown's own shape
/// (links-storage.md), so the file stays readable in Tauri and Obsidian:
///
/// - **Mention** `[Title](url)`: a pill with the site's icon, inside a sentence.
/// - **Card** a bare URL on its own line: title, site and thumbnail.
/// - **Preview** `![](url)` for a YouTube video (the playable video), an X
///   post's Markdown card (`XPostCard`), an ` ```embed ` fence with
///   `layout: large` for any other page (its picture across the top).
/// - **Plain** `<url>`: the address as a link, never a card.
enum LinkLook: String, CaseIterable {
    case mention, card, preview, plain

    var title: String {
        switch self {
        case .mention: "Mention"
        case .card: "Card"
        case .preview: "Preview"
        case .plain: "Plain link"
        }
    }
}

/// One link found in a note: where its Markdown sits and how it reads now.
struct LinkSpot: Equatable {
    var url: String
    /// A mention's own words.
    var title: String?
    /// The characters the link's Markdown takes (a fence's every line).
    var range: NSRange
    var look: LinkLook
    /// Nothing else on its line but a list or quote marker: it may become a card.
    var ownLine: Bool
    /// The line starts with a list or quote marker (a fence cannot live there).
    var marked: Bool
}

enum LinkLooks {
    /// A video or a post Kore can show as the real thing.
    static func isPreviewable(_ url: String) -> Bool {
        LinkIDs.youtube(url) != nil || URL(string: url).flatMap(LinkIDs.xPost) != nil
    }

    /// A post on X.
    static func isPost(_ url: String) -> Bool {
        URL(string: url).flatMap(LinkIDs.xPost) != nil
    }

    /// `![](url)` (or `![words](url)`) of a video or a post, alone on its line, with the snapshot
    /// comment Tauri writes right after it (`<!-- {"snapshot":…} -->`).
    /// Returns the URL and where the comment starts (NSNotFound without one).
    static func preview(_ line: String) -> (url: String, comment: Int)? {
        guard line.contains("![") else { return nil }
        let text = line.trimmingCharacters(in: .whitespaces)
        let ns = text as NSString
        guard let m = previewPattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let url = ns.substring(with: m.range(at: 1))
        guard isPreviewable(url) else { return nil }
        let comment = m.range(at: 2).location == NSNotFound ? NSNotFound : (line as NSString).range(of: "<!--").location
        return (url, comment)
    }
    private static let previewPattern = try! NSRegularExpression(pattern: #"^!\[[^\]\n]*\]\((https?://[^)\s]+)\)(<!--\s*\{"snapshot".*-->)?$"#, options: .caseInsensitive)

    /// The JSON inside a snapshot comment: its kind (`x-post`, `youtube-video`) and data.
    static func snapshot(_ line: String) -> (kind: String, data: [String: Any])? {
        guard let start = line.range(of: "<!--"), let end = line.range(of: "-->", options: .backwards), start.upperBound <= end.lowerBound else { return nil }
        let body = line[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespaces)
        guard let data = body.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let snapshot = json["snapshot"] as? [String: Any],
              let kind = snapshot["kind"] as? String, let payload = snapshot["data"] as? [String: Any] else { return nil }
        return (kind, payload)
    }

    /// `<https://…>`: an address that reads as a plain link.
    static let plain = try! NSRegularExpression(pattern: #"<(https?://[^>\s]+)>"#, options: .caseInsensitive)
    /// `[words](https://…)`, not a picture.
    static let mention = try! NSRegularExpression(pattern: #"(?<!!)\[([^\]\n]+)\]\((https?://(?:[^()\s]|\([^()\s]*\))+)\)"#, options: .caseInsensitive)
    /// A list or quote marker in front of a line's words.
    private static let lead = try! NSRegularExpression(pattern: #"^\s*(?:[-*+] (?:\#(TaskMarks.box) )?|\d+\. |> )?"#)

    /// The link at `offset` (or just before it), and how it reads.
    static func spot(in text: NSString, at offset: Int) -> LinkSpot? {
        guard text.length > 0 else { return nil }
        let at = min(max(0, offset), text.length - 1)
        let line = text.lineRange(for: NSRange(location: at, length: 0))
        var content = line
        while content.length > 0, [10, 13].contains(text.character(at: NSMaxRange(content) - 1)) { content.length -= 1 }
        if let fence = fence(in: text, around: content) { return fence }
        let lineText = text.substring(with: content)
        let local = lineText as NSString
        let leadLength = lead.firstMatch(in: lineText, range: NSRange(location: 0, length: local.length))?.range.length ?? 0
        let words = NSRange(location: content.location + leadLength, length: content.length - leadLength)
        let rest = text.substring(with: words)
        let trimmed = rest.trimmingCharacters(in: .whitespaces)
        let wordsTrimmed = NSRange(location: words.location + ((rest as NSString).range(of: trimmed).location), length: (trimmed as NSString).length)
        let marked = leadLength > 0 && local.substring(to: leadLength).trimmingCharacters(in: .whitespaces) != ""
        if let found = preview(rest) {
            return LinkSpot(url: found.url, title: nil, range: wordsTrimmed, look: .preview, ownLine: true, marked: marked)
        }
        if let url = EditorSyntax.cardURL(rest) {
            return LinkSpot(url: url, title: nil, range: wordsTrimmed, look: .card, ownLine: true, marked: marked)
        }
        let inLine = at - content.location
        func hit(_ r: NSRange) -> Bool { NSLocationInRange(inLine, r) || (inLine == NSMaxRange(r) && inLine > 0) }
        let all = NSRange(location: 0, length: local.length)
        let alone = { (r: NSRange) in NSEqualRanges(NSRange(location: r.location + content.location, length: r.length), wordsTrimmed) }
        for m in mention.matches(in: lineText, range: all) where hit(m.range) {
            let url = local.substring(with: m.range(at: 2)), words = local.substring(with: m.range(at: 1))
            return LinkSpot(url: url, title: words,
                            range: NSRange(location: content.location + m.range.location, length: m.range.length),
                            look: namesItself(words, url) ? .plain : .mention, ownLine: alone(m.range), marked: marked)
        }
        for m in plain.matches(in: lineText, range: all) where hit(m.range) {
            return LinkSpot(url: local.substring(with: m.range(at: 1)), title: nil,
                            range: NSRange(location: content.location + m.range.location, length: m.range.length), look: .plain, ownLine: alone(m.range), marked: marked)
        }
        for m in EditorSyntax.bareURL.matches(in: lineText, range: all) where hit(m.range) {
            return LinkSpot(url: local.substring(with: m.range), title: nil,
                            range: NSRange(location: content.location + m.range.location, length: m.range.length), look: .plain, ownLine: alone(m.range), marked: marked)
        }
        return nil
    }

    /// The ` ```embed ` fence holding one URL that `line` belongs to.
    private static func fence(in text: NSString, around line: NSRange) -> LinkSpot? {
        var lines: [NSRange] = []
        var start = line.location
        // Up to the fence's opening line (a link fence is a few lines long).
        for _ in 0..<5 {
            let r = text.lineRange(for: NSRange(location: start, length: 0))
            lines.insert(r, at: 0)
            if text.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines) == "```embed" || r.location == 0 { break }
            start = r.location - 1
        }
        guard let open = lines.first, text.substring(with: open).trimmingCharacters(in: .whitespacesAndNewlines) == "```embed" else { return nil }
        var end = NSMaxRange(open)
        var body: [String] = []
        for _ in 0..<5 where end < text.length {
            let r = text.lineRange(for: NSRange(location: end, length: 0))
            let t = text.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            end = NSMaxRange(r)
            if t == "```" {
                var whole = NSRange(location: open.location, length: end - open.location)
                while whole.length > 0, text.character(at: NSMaxRange(whole) - 1) == 10 { whole.length -= 1 }
                guard NSLocationInRange(line.location, whole) || line.location == NSMaxRange(whole),
                      case .url(let url, let layout)? = EmbedSyntax.embedFence(body.joined(separator: "\n")) else { return nil }
                return LinkSpot(url: url, title: nil, range: whole, look: layout == .large ? .preview : .card, ownLine: true, marked: false)
            }
            body.append(t)
        }
        return nil
    }

    /// Whether `spot` may take `look`: a card or a preview needs the link on
    /// its own line, and a page's preview (a fence) a line with no list marker.
    static func allows(_ look: LinkLook, for spot: LinkSpot) -> Bool {
        switch look {
        case .mention, .plain: true
        case .card: spot.ownLine
        // An X post's preview is a list item of its own (XPostCard): never inside another.
        case .preview: spot.ownLine && (isPreviewable(spot.url) && !isPost(spot.url) || !spot.marked)
        }
    }

    /// The Markdown that draws `spot` as `look`. A mention's words are its
    /// own, else the page's title, else the site.
    static func markdown(_ spot: LinkSpot, as look: LinkLook, title: String?) -> String {
        switch look {
        case .mention:
            let words = [spot.title, title].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? host(spot.url)
            return "[\(words.replacingOccurrences(of: #"([\[\]\\])"#, with: #"\\$1"#, options: .regularExpression))](\(spot.url))"
        case .card:
            return spot.url
        case .preview:
            // An X post as the share sheet writes it, its card read in after (XPostCard).
            if let card = XPostCard.head(spot.url) { return card }
            return isPreviewable(spot.url) ? "![](\(spot.url))" : "```embed\n\(spot.url)\nlayout: large\n```"
        case .plain:
            return "<\(spot.url)>"
        }
    }

    /// `stripe.com` for `https://www.stripe.com/pricing`.
    static func host(_ url: String) -> String {
        (URL(string: url)?.host ?? url).replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression)
    }

    /// `github.com/mariomile/Kore` for `https://www.github.com/mariomile/Kore/`
    /// (embedded-link-card.tsx `readableUrl`): host, path and query, no scheme.
    static func readable(_ url: String) -> String {
        guard let parts = URLComponents(string: url), let host = parts.host else { return url }
        let query = parts.percentEncodedQuery.map { "?" + $0 } ?? ""
        let path = (parts.percentEncodedPath + query).replacingOccurrences(of: #"/$"#, with: "", options: .regularExpression)
        return host.replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression) + path
    }

    /// The look a pasted address takes on a line of its own, by site
    /// (Settings, Links): YouTube and X read as the real thing by default.
    static func defaultLook(for url: String, defaults: UserDefaults = .standard) -> LinkLook {
        let key = LinkIDs.youtube(url) != nil ? "links.youtube" : URL(string: url).flatMap(LinkIDs.xPost) != nil ? "links.x" : "links.other"
        let fallback: LinkLook = key == "links.other" ? .card : .preview
        return defaults.string(forKey: key).flatMap(LinkLook.init(rawValue:)) ?? fallback
    }

    // MARK: Saved moments

    /// `- [7:05](https://youtu.be/ID?t=425) Latency`: a moment saved under a video.
    static func momentLine(id: String, seconds: Int) -> String {
        "- [\(clock(seconds))](https://youtu.be/\(id)?t=\(seconds)) "
    }

    /// `7:05`, `1:02:03`.
    static func clock(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    typealias Moment = (seconds: Int, label: String)

    /// The moments saved in `text`, by video id, in order: their time and
    /// words. A moment is a line of its own, in a list or a quote or plain
    /// (core's MOMENT_LINE on a block's words); a line of code is none.
    static func moments(in text: String) -> [String: [Moment]] {
        guard text.contains("](https://youtu.be/") else { return [:] }
        let ns = text as NSString, all = NSRange(location: 0, length: ns.length)
        let code = text.contains("```") || text.contains("~~~") ? fencedCode.matches(in: text, range: all).map(\.range) : []
        var found: [String: [Moment]] = [:]
        for match in momentLines.matches(in: text, range: all) where !code.contains(where: { NSLocationInRange(match.range.location, $0) }) {
            guard let seconds = Int(ns.substring(with: match.range(at: 2))) else { continue }
            let label = ns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespaces)
            found[ns.substring(with: match.range(at: 1)), default: []].append((seconds, label))
        }
        return found
    }

    static func moments(in text: String, id: String) -> [Moment] { moments(in: text)[id] ?? [] }

    private static let momentLines = try! NSRegularExpression(
        pattern: #"(?m)^[ \t]*(?:> ?)*(?:(?:[-*+]|\d+[.)])[ \t]+)?(?:"# + TaskMarks.box + #"[ \t]+)?\[[\d:]+\]\(https://youtu\.be/([\w-]+)\?t=(\d+)\)[ \t]*(.*)$"#)
    /// A code block, to its closing fence or the end of the text.
    private static let fencedCode = try! NSRegularExpression(pattern: #"(?m)^[ \t]*(```|~~~)[\s\S]*?(?:^[ \t]*\1|\z)"#)

    /// A link whose words are its own address (`[kore.app](https://kore.app)`)
    /// says nothing a pill could add: it reads as a plain link.
    static func namesItself(_ words: String, _ url: String) -> Bool {
        func bare(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespaces).lowercased()
                .replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"/+$"#, with: "", options: .regularExpression)
        }
        return bare(words) == bare(url)
    }

    /// The icon a mention's pill shows: YouTube's own mark for a saved
    /// moment, else the site's icon once its page was read, else the site's
    /// own `/favicon.ico`, as Tauri's mentionFavicon asks (x.com's is the X
    /// logo, never a letter). Both apps' pills read it.
    static func favicon(for url: String) -> String? {
        if moment(url) != nil { return "https://www.youtube.com/favicon.ico" }
        return LinkPreviews.shared.preview(url)?.iconURL ?? URL(string: "/favicon.ico", relativeTo: URL(string: url))?.absoluteString
    }

    /// Where a new moment for video `id` goes, under its preview on `line`:
    /// after the moments already saved, and when the preview sits in a list,
    /// after that whole list (a moment is a list item of its own, so it
    /// would otherwise join it). `prefix` is what the moment line starts with.
    static func momentInsertion(in text: NSString, after line: NSRange, id: String) -> (at: Int, prefix: String) {
        let item = try! NSRegularExpression(pattern: #"^\s*([-*+]|\d+\.) "#)
        func isItem(_ s: String) -> Bool { item.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }
        var end = NSMaxRange(line)
        var prefix = "\n"
        if isItem(text.substring(with: line)) {
            while end < text.length {
                let next = text.lineRange(for: NSRange(location: end, length: 0))
                let lineText = text.substring(with: next)
                guard !lineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      isItem(lineText) || lineText.hasPrefix(" ") || lineText.hasPrefix("\t") else { break }
                end = NSMaxRange(next)
            }
            prefix = "\n\n"
        }
        var cursor = end
        while cursor < text.length {
            let next = text.lineRange(for: NSRange(location: cursor, length: 0))
            let words = text.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines)
            if words.isEmpty { cursor = NSMaxRange(next); continue }
            guard !moments(in: words, id: id).isEmpty else { break }
            end = NSMaxRange(next)
            cursor = end
            prefix = "\n"
        }
        var at = end
        if at > 0, text.character(at: at - 1) == 10 { at -= 1 }
        return (at, prefix)
    }

    /// The video and second a `youtu.be/ID?t=N` (or `watch?v=ID&t=1m30s`)
    /// link names; nil when it names no second.
    static func moment(_ url: String) -> (id: String, seconds: Int)? {
        guard let id = LinkIDs.youtube(url), let parts = URLComponents(string: url),
              let time = parts.queryItems?.first(where: { $0.name == "t" || $0.name == "start" })?.value else { return nil }
        return startSeconds(time).map { (id, $0) }
    }

    /// `90`, `90s`, `1m30s` or `1h2m3s` as whole seconds (core's `startSeconds`).
    private static func startSeconds(_ time: String) -> Int? {
        if let seconds = Int(time) { return seconds >= 0 ? seconds : nil }
        // Six digits a part: a longer one is no time, and would overflow.
        guard !time.isEmpty, let match = time.wholeMatch(of: #/(?:(\d{1,6})h)?(?:(\d{1,6})m)?(?:(\d{1,6})s)?/#) else { return nil }
        let hours = Int(match.1 ?? "0") ?? 0
        let minutes = Int(match.2 ?? "0") ?? 0
        let seconds = Int(match.3 ?? "0") ?? 0
        return hours * 3600 + minutes * 60 + seconds
    }
}
