import Foundation

/// Reads what is behind a shared link: an article's text, a video's
/// transcript, an X post with its photos, as Tauri's link-text.ts,
/// youtube-transcript.ts and post-embed.ts. Only the link goes out.
enum LinkContent {
    /// The longest text a note keeps; a book-length page is cut at a paragraph.
    static let longest = 200_000
    /// The most read of one answer: an hour of captions is about 1 MB, a
    /// page or a photo well under this.
    private static let largest = 8 * 1024 * 1024
    /// Every answer ends within a minute, also one that trickles in.
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        settings.timeoutIntervalForResource = 60
        return URLSession(configuration: settings)
    }()

    /// Nil when there is nothing to keep (no captions, a sign-in wall, a post
    /// that is gone). Throws when the network failed: worth trying again.
    static func read(_ note: SourceNote, keepingImagesIn vault: Vault) async throws -> SourceNote.Content? {
        if let id = LinkIDs.xPost(note.url) { return try await post(id, vault: vault) }
        if let id = LinkIDs.youtube(note.url.absoluteString) { return try await transcript(id) }
        return try await article(note.url)
    }

    // MARK: Network

    /// Nil for a refusal, another kind of file (`type`), or more than
    /// `largest`: a link to a film stops at its headers.
    private static func load(_ request: URLRequest, type: String? = nil) async throws -> (Data, HTTPURLResponse)? {
        var request = request
        // Pages answer a browser; a bare client often gets a wall.
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse else { return nil }
        // The server's own trouble passes; a refusal does not.
        if response.statusCode >= 500 || response.statusCode == 429 { throw URLError(.badServerResponse) }
        guard (200..<300).contains(response.statusCode), response.expectedContentLength <= largest,
              type.map({ response.mimeType?.contains($0) ?? true }) ?? true else { return nil }
        var data = Data()
        var chunk = [UInt8]()
        chunk.reserveCapacity(64 * 1024)
        for try await byte in bytes {
            chunk.append(byte)
            guard chunk.count == 64 * 1024 else { continue }
            data.append(contentsOf: chunk)
            chunk.removeAll(keepingCapacity: true)
            if data.count > largest { return nil }
        }
        data.append(contentsOf: chunk)
        if data.count > largest { return nil }
        return (data, response)
    }

    private static func json(_ request: URLRequest) async throws -> [String: Any]? {
        guard let (data, _) = try await load(request) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    // MARK: Article

    private static func article(_ url: URL) async throws -> SourceNote.Content? {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        // iOS refuses plain http; nearly every page answers over https too.
        var secure = URLComponents(url: url, resolvingAgainstBaseURL: false)
        secure?.scheme = "https"
        guard let (data, response) = try await load(URLRequest(url: secure?.url ?? url), type: "html"),
              let article = ArticleText(html: data, charset: response.textEncodingName, url: response.url ?? url) else { return nil }
        return .init(body: .article(SourceNote.bounded(article.markdown, to: longest)), author: article.author, published: article.published)
    }

    // MARK: Transcript

    /// The Android player's answer names caption tracks that serve without a
    /// browser session; the web player's own need a proof-of-origin token.
    private static func transcript(_ id: String) async throws -> SourceNote.Content? {
        guard let url = URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "context": ["client": ["clientName": "ANDROID", "clientVersion": "20.10.38"]], "videoId": id,
        ])
        guard let player = try await json(request), let track = CaptionTrack.best(in: player),
              let (captions, _) = try await load(URLRequest(url: track.url)) else { return nil }
        let text = Captions.markdown(Captions.lines(captions))
        guard !text.isEmpty else { return nil }
        let author = (player["videoDetails"] as? [String: Any])?["author"] as? String
        return .init(body: .transcript(SourceNote.bounded("*Captions: \(track.name)*\n\n\(text)", to: longest)), author: author.flatMap { $0.isEmpty ? nil : $0 })
    }

    // MARK: Post

    private static func post(_ id: String, vault: Vault) async throws -> SourceNote.Content? {
        guard let answer = try await XPostAnswer.json(id), var post = XPostAnswer(answer) else { return nil }
        // X's endpoint cuts a long post at its first 280 characters; this one
        // answers the whole text.
        if post.isCut, let text = await XPostAnswer.fullText(id) { post.words = text }
        var images: [String] = []
        for (index, image) in post.images.enumerated() {
            images.append(await keep(image, as: "x-\(id)-\(index + 1)", in: vault) ?? image)
        }
        let face = post.avatar?.replacing(/_normal(\.\w+)$/) { "_200x200\($0.output.1)" }
        let avatar = if let face { await keep(face, as: "x-avatar-\(post.handle)", in: vault) } else { nil as String? }
        return .init(body: .post(.init(name: post.name, handle: post.handle, avatar: avatar, posted: post.posted, words: post.words, images: images,
                                       video: post.video, quoted: post.quoted)),
                     author: "@" + post.handle)
    }

    /// A picture kept in the vault's attachment folder, so the card reads
    /// offline and after X drops it. Nil when it cannot be fetched now.
    private static func keep(_ address: String, as name: String, in vault: Vault) async -> String? {
        guard let url = URL(string: address), let (data, _) = try? await load(URLRequest(url: url), type: "image") else { return nil }
        return try? vault.keepAsset(data, named: name + "." + XPostAnswer.imageExtension(url))
    }
}

/// A video's caption track, from the player's answer.
struct CaptionTrack: Equatable {
    var url: URL
    var name: String

    /// The track closest to what is said: one written by a person in the
    /// spoken language (the auto-generated track's), else the auto-generated
    /// one, else the first written one.
    static func best(in player: [String: Any]) -> CaptionTrack? {
        if let status = (player["playabilityStatus"] as? [String: Any])?["status"] as? String, status != "OK" { return nil }
        let list = (player["captions"] as? [String: Any])?["playerCaptionsTracklistRenderer"] as? [String: Any]
        let tracks = list?["captionTracks"] as? [[String: Any]] ?? []
        let generated = tracks.first { $0["kind"] as? String == "asr" }
        let written = tracks.filter { $0["kind"] as? String != "asr" }
        let spoken = generated.flatMap { asr in written.first { $0["languageCode"] as? String == asr["languageCode"] as? String } }
        return (spoken ?? generated ?? written.first).flatMap(CaptionTrack.init)
    }

    private init?(_ track: [String: Any]) {
        // Followed only to YouTube's own captions, as its plain XML.
        guard var parts = (track["baseUrl"] as? String).flatMap(URLComponents.init(string:)), parts.scheme == "https", parts.host == "www.youtube.com" else { return nil }
        parts.queryItems?.removeAll { $0.name == "fmt" }
        guard let url = parts.url else { return nil }
        self.url = url
        let name = track["name"] as? [String: Any]
        let label = name?["simpleText"] as? String ?? (name?["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        self.name = label.isEmpty ? track["languageCode"] as? String ?? "" : label
    }
}

/// Timed captions into paragraphs, one per minute of speech.
enum Captions {
    struct Line: Equatable {
        var start: Double
        var text: String
    }

    /// `<text start dur>` in seconds, or srv3's `<p t d>` in milliseconds.
    static func lines(_ xml: Data) -> [Line] {
        let reader = Reader()
        let parser = XMLParser(data: xml)
        parser.delegate = reader
        parser.parse()
        return reader.lines
    }

    static func markdown(_ lines: [Line]) -> String {
        var paragraphs: [(start: Double, words: [String])] = []
        for line in lines {
            if let current = paragraphs.last, line.start - current.start < 60 {
                paragraphs[paragraphs.count - 1].words.append(line.text)
            } else {
                paragraphs.append((line.start, [line.text]))
            }
        }
        return paragraphs.map { "[\(stamp($0.start))] \($0.words.joined(separator: " "))" }.joined(separator: "\n\n")
    }

    private static func stamp(_ seconds: Double) -> String {
        let total = Int(seconds)
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) : String(format: "%d:%02d", total / 60, total % 60)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var lines: [Line] = []
        private var start: Double?
        private var words = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            switch name {
            case "text": start = Double(attributes["start"] ?? "0")
            case "p": start = attributes["t"].flatMap(Double.init).map { $0 / 1000 }
            default: return
            }
            words = ""
        }

        func parser(_ parser: XMLParser, foundCharacters text: String) { words += text }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard name == "text" || name == "p", let start, (0..<1_000_000).contains(start) else { return }
            // The words come escaped inside the XML (`&amp;#39;`): the inner layer.
            let text = HTMLNode.unescaped(words).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !text.isEmpty { lines.append(Line(start: start, text: text)) }
            self.start = nil
        }
    }
}

/// An X post as X's syndication endpoint answers it.
struct XPostAnswer {
    var name: String
    var handle: String
    var avatar: String?
    var posted: Date?
    var words: String
    /// Each photo, and a video's poster.
    var images: [String]
    /// A long post, answered with its first 280 characters.
    var isCut: Bool
    /// One of its pictures is a video's poster.
    var video: Bool
    /// The post it quotes.
    var quoted: XPostNote.Quoted?

    /// A post by its id: X's own endpoint, else FxEmbed's public one in the
    /// same words, since X refuses everybody for days at a time. Nil for a
    /// post that is gone; throws when neither could say.
    static func json(_ id: String) async throws -> [String: Any]? {
        if let url = LinkPreviews.postURL(id), let answer = try? await read(url), answer["user"] != nil { return answer }
        guard let tweet = try await fxPost(id) else { return nil }
        guard let answer = asXAnswers(tweet) else { throw URLError(.cannotParseResponse) }
        return answer
    }

    /// A long post's whole text: X's endpoint cuts it at 280 characters, this one doesn't.
    static func fullText(_ id: String) async -> String? {
        guard let text = (try? await fxPost(id))?["text"] as? String, !text.isEmpty else { return nil }
        return text
    }

    private static func fxPost(_ id: String) async throws -> [String: Any]? {
        guard let url = URL(string: "https://api.fxtwitter.com/status/\(id)"), let answer = try await read(url) else { return nil }
        guard let tweet = answer["tweet"] as? [String: Any], tweet["id"] as? String == id else { throw URLError(.cannotParseResponse) }
        return tweet
    }

    private static func read(_ url: URL) async throws -> [String: Any]? {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// FxEmbed's post as X's endpoint words one. Its whole text is there, its
    /// own photos' links are not.
    static func asXAnswers(_ tweet: [String: Any]) -> [String: Any]? {
        guard let author = tweet["author"] as? [String: Any], let raw = tweet["raw_text"] as? [String: Any], var text = raw["text"] as? String else { return nil }
        // A reply's leading mentions stay out, as X's own range has it.
        if let from = (raw["display_text_range"] as? [Int])?.first, from > 0 { text = String(String.UnicodeScalarView(text.unicodeScalars.dropFirst(from))) }
        var links: [[String: Any]] = []
        for facet in raw["facets"] as? [[String: Any]] ?? [] {
            guard let short = facet["original"] as? String else { continue }
            switch facet["type"] as? String {
            case "media": text = text.replacingOccurrences(of: short, with: "")
            case "url": links.append(["url": short, "display_url": facet["display"] ?? short, "expanded_url": facet["replacement"] ?? short])
            default: break
            }
        }
        let media = ((tweet["media"] as? [String: Any])?["all"] as? [[String: Any]] ?? []).compactMap { item -> [String: Any]? in
            // As X's endpoint has it: the address without the asked size.
            (item["thumbnail_url"] as? String ?? item["url"] as? String)?.split(separator: "?").first.map {
                ["media_url_https": String($0), "type": item["type"] as? String == "photo" ? "photo" : "video"]
            }
        }
        var answer: [String: Any] = [
            "text": text, "entities": ["urls": links], "mediaDetails": media,
            "user": ["name": author["name"] ?? "", "screen_name": author["screen_name"] ?? "", "profile_image_url_https": author["avatar_url"] ?? ""],
        ]
        if let seconds = (tweet["created_timestamp"] as? NSNumber)?.doubleValue { answer["created_at"] = Date(timeIntervalSince1970: seconds).formatted(.iso8601) }
        if let quote = tweet["quote"] as? [String: Any], let by = quote["author"] as? [String: Any] {
            answer["quoted_tweet"] = ["text": quote["text"] ?? "", "id_str": quote["id"] ?? "",
                                      "user": ["name": by["name"] ?? "", "screen_name": by["screen_name"] ?? ""]]
        }
        return answer
    }

    init?(_ json: [String: Any]) {
        guard let text = json["text"] as? String, let user = json["user"] as? [String: Any], let handle = user["screen_name"] as? String,
              handle.wholeMatch(of: /[A-Za-z0-9_]{1,15}/) != nil else { return nil }
        self.handle = handle
        name = user["name"] as? String ?? ""
        avatar = user["profile_image_url_https"] as? String
        posted = (json["created_at"] as? String).flatMap { try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: $0.contains("."))) }
        isCut = json["note_tweet"] != nil
        // The range leaves out the link X adds for the post's own photos.
        var words = text
        if let range = json["display_text_range"] as? [Int], range.count == 2 {
            let points = Array(text.unicodeScalars)
            let from = max(0, min(range[0], points.count)), to = max(from, min(range[1], points.count))
            words = String(String.UnicodeScalarView(points[from..<to]))
        }
        words = HTMLNode.unescaped(words)
        for link in ((json["entities"] as? [String: Any])?["urls"] as? [[String: Any]]) ?? [] {
            guard let short = link["url"] as? String, let full = link["expanded_url"] as? String else { continue }
            words = words.replacingOccurrences(of: short, with: SourceNote.link(link["display_url"] as? String ?? full, full))
        }
        self.words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let media = json["mediaDetails"] as? [[String: Any]] ?? []
        images = media.compactMap { $0["media_url_https"] as? String }
        video = media.contains { ($0["type"] as? String).map { $0 != "photo" } ?? false }
        quoted = (json["quoted_tweet"] as? [String: Any]).flatMap(Self.quoted)
    }

    /// The quoted post as the card draws it: who, its link and its words.
    private static func quoted(_ json: [String: Any]) -> XPostNote.Quoted? {
        guard let user = json["user"] as? [String: Any], let handle = user["screen_name"] as? String, !handle.isEmpty,
              let id = json["id_str"] as? String, !id.isEmpty else { return nil }
        let words = HTMLNode.unescaped(json["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(url: XPostNote.statusURL(handle: handle, id: id), name: user["name"] as? String ?? "", handle: handle, words: words)
    }

    /// The type X serves a picture as: the address's own, else its `format`.
    static func imageExtension(_ url: URL) -> String {
        let own = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "webp", "gif"].contains(own) { return own }
        let format = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "format" }?.value
        return format.flatMap { $0.allSatisfy(\.isLetter) ? $0.lowercased() : nil } ?? "jpg"
    }
}

extension HTMLNode {
    /// `&amp;`, `&#39;` and the like as their characters.
    static func unescaped(_ text: String) -> String {
        guard text.contains("&") else { return text }
        // Only the entities are markup here; a "<" in the words stays a word.
        return parse(Data("<pre>\(text.replacingOccurrences(of: "<", with: "&lt;"))</pre>".utf8), charset: "utf-8")?.rawText ?? text
    }
}

extension PendingSourceNotes {
    /// Reads the content of the notes waiting in `vault` and writes it into
    /// them, merged with what was edited since. A note in another vault
    /// waits, as does one the network failed, one made private and one its
    /// open page is reading; one moved or deleted meanwhile is left as it is.
    /// Several are read at once, so a page slow to answer holds nobody back
    /// (a share's wake gives the reading a few seconds); one at a time is
    /// written. `wrote` hears each path, on the caller's task.
    func fill(in vault: Vault, read: @escaping @Sendable (SourceNote, Vault) async throws -> SourceNote.Content? = LinkContent.read, wrote: (String) async -> Void) async {
        var waiting = items().filter { holds($0, in: vault) }[...]
        await withTaskGroup(of: (Item, SourceNote.Content?)?.self) { group in
            func readNext() {
                guard !Task.isCancelled, let item = waiting.popFirst() else { return }
                group.addTask {
                    // Read by its open page, now or since this round began.
                    guard await !Self.held.contains(item.note.id), waits(item) else { return nil }
                    // One the network failed waits for the next round.
                    do { return (item, try await read(item.note, vault)) } catch { return nil }
                }
            }
            for _ in 0..<Self.atOnce { readNext() }
            while let answer = await group.next() {
                if let (item, content) = answer { await write(content, for: item, in: vault, wrote: wrote) }
                readNext()
            }
        }
    }

    private static let atOnce = 4

    private func write(_ content: SourceNote.Content?, for item: Item, in vault: Vault, wrote: (String) async -> Void) async {
        do {
            // The note may be gone by the time the page has answered.
            if let content, holds(item, in: vault) {
                if let card = item.card {
                    let base = try vault.read(item.path)
                    // Its own line only: the same post shared twice is two lines.
                    if let at = Self.line(card, in: base) {
                        _ = try vault.save(base.replacingCharacters(in: at, with: XPostCard.indented(item.note.block(with: content), by: XPostCard.indent(of: card))), to: item.path, base: base)
                    }
                } else {
                    _ = try vault.save(item.note.markdown(with: content), to: item.path, base: item.note.markdown())
                }
                await wrote(item.path)
            }
            remove(item)
        } catch {}
    }

    private func holds(_ item: Item, in vault: Vault) -> Bool {
        guard let text = try? vault.read(item.path), !NoteText.isPrivate(text) else { return false }
        if let card = item.card { return Self.line(card, in: text) != nil }
        return text.contains("\nid: \(item.note.id)\n")
    }

    /// The first place `card` stands as whole lines: never the head of a
    /// longer card of the same post.
    private static func line(_ card: String, in text: String) -> Range<String.Index>? {
        var from = text.startIndex
        while let at = text.range(of: card, range: from..<text.endIndex) {
            let starts = at.lowerBound == text.startIndex || text[text.index(before: at.lowerBound)] == "\n"
            let rest = text[at.upperBound...]
            // A card with a thought goes on with a blank line and an indented one.
            if starts, rest.isEmpty || rest.hasPrefix("\n"), !rest.hasPrefix("\n\n  ") { return at }
            from = at.upperBound
        }
        return nil
    }
}

/// An X post pasted into a note, or turned into a Preview, written as the
/// share sheet writes it (`SourceNote.block` with the Text look): a Markdown
/// list item that says who wrote it and when, links [[X posts]] and quotes
/// the words and the photos, kept in the vault. Never `![](url)` with the
/// post hidden in a snapshot comment: Mario 2026-12-14, one format for every
/// X post, readable in Obsidian and by agents.
enum XPostCard {
    /// What goes in at once: the post's link under its handle and [[X posts]].
    /// `read` brings the whole card that takes its place. Nil for any link
    /// that is not a post.
    static func head(_ url: String) -> String? {
        note(url)?.block()
    }

    /// The whole card, its pictures kept in `vault`; nil while the post
    /// cannot be read (offline, a post that is gone): the head stays.
    static func read(_ url: String, keepingImagesIn vault: Vault) async -> String? {
        guard let note = note(url), let content = try? await LinkContent.read(note, keepingImagesIn: vault),
              case .post = content.body else { return nil }
        return note.block(with: content)
    }

    /// `read` for a page that stays open: a try the network failed is made
    /// again when it may answer (`NetworkReturn`), as long as `wanted` says
    /// the head still stands where it may be read.
    static func reading(_ note: SourceNote, keepingImagesIn vault: Vault,
                        read: (SourceNote, Vault) async throws -> SourceNote.Content? = LinkContent.read,
                        wait: (Int) async -> Bool = { await NetworkReturn.wait(after: $0) },
                        wanted: @MainActor () -> Bool) async -> Reading {
        var tries = 0
        while !Task.isCancelled {
            guard await wanted() else { return .settled }
            do {
                guard let content = try await read(note, vault), case .post = content.body else { return .settled }
                return .card(note.block(with: content))
            } catch {
                guard NetworkReturn.isNetwork(error) else { return .refused }
                tries = await wait(tries) ? 0 : tries + 1
            }
        }
        return .refused
    }

    enum Reading: Equatable {
        case card(String)
        /// Nothing left to read: the post is gone, or its head is.
        case settled
        /// Not now: X refused, or the page closed first.
        case refused
    }

    private static let emptyBullet = try! NSRegularExpression(pattern: #"^([ \t]*)[-*+] ?$"#)

    /// The indent of `line` when it is an empty bullet: a post pasted there
    /// takes the bullet's place, its card being a list item itself.
    static func indent(ofEmptyBullet line: String) -> String? {
        let ns = line as NSString
        return emptyBullet.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    /// How deep a head already written stands.
    static func indent(of head: String) -> String { String(head.prefix { $0 == " " || $0 == "\t" }) }

    /// `card` as an item `indent` in, under a parent item.
    static func indented(_ card: String, by indent: String) -> String {
        guard !indent.isEmpty else { return card }
        return card.components(separatedBy: "\n").map { $0.isEmpty ? $0 : indent + $0 }.joined(separator: "\n")
    }

    /// Where `head` stands as a whole line of `text`, the last one before
    /// `near` first (the one just pasted), so the read card goes there.
    static func place(of head: String, in text: NSString, near: Int) -> NSRange? {
        var found: NSRange?
        var from = 0
        while from < text.length {
            let at = text.range(of: head, range: NSRange(location: from, length: text.length - from))
            guard at.location != NSNotFound else { break }
            let starts = at.location == 0 || text.character(at: at.location - 1) == 10
            let ends = NSMaxRange(at) == text.length || text.character(at: NSMaxRange(at)) == 10
            if starts, ends, found == nil || at.location <= near { found = at }
            from = NSMaxRange(at)
        }
        return found
    }

    /// What to write over the head at `at`, and where the caret goes. Still on
    /// the head's line, it goes to a line of its own under the card: at the
    /// card's end, the next words typed would join the post's quote.
    static func landing(_ card: String, over at: NSRange, caret: NSRange) -> (text: String, caret: NSRange) {
        if caret.location > at.location, caret.location <= NSMaxRange(at) {
            let text = card + "\n\n"
            return (text, NSRange(location: at.location + (text as NSString).length, length: 0))
        }
        let grown = caret.location > at.location ? (card as NSString).length - at.length : 0
        return (card, NSRange(location: caret.location + grown, length: caret.length))
    }

    static func note(_ url: String) -> SourceNote? {
        guard let link = URL(string: url), LinkIDs.xPost(link) != nil else { return nil }
        return SourceNote(url: link, title: "", look: .text)
    }
}
