import Foundation

// What enrichment reads from outside the vault: the page, its picture and
// the provider's answer (`describe-page.ts`, `meta-scrape.ts`).

// MARK: - The AI call

extension CaptureEnrichment {
    static let system = "You enrich web page captures for bookmark notes. Reply with only a JSON object of the form {\"title\": string or null, \"description\": string}, with no other text."

    /// `describePrompt` from describe-page.ts, word for word.
    static func prompt(url: String, title: String, meta: PageMeta?, pageText: String?) -> String {
        var lines = ["Enrich this web page capture for a bookmark note:", "URL: \(url)"]
        let captured = title.trimmingCharacters(in: .whitespaces)
        if !captured.isEmpty { lines.append("Captured title: \(captured)") }
        if let value = meta?.title { lines.append("Meta title: \(value)") }
        if let value = meta?.siteName { lines.append("Site name: \(value)") }
        if let value = meta?.description { lines.append("Meta description: \(value)") }
        if let pageText { lines.append("Extracted page text: \(pageText.prefix(6000))") }
        lines += [
            "Ground both fields in the extracted page text when present, and the screenshot when one is attached. State only what those inputs show: recognizing the site, a show, or a person in the screenshot is not knowing which page this is.",
            "title: the page's own title cleaned up for display — drop the site name, separators, and SEO clutter; keep the page's language and its plain wording. The captured title may not describe the page at all: share sheets often supply boilerplate (\"See this Instagram post by @user\"), a bare domain, or message text — in that case rebuild the title only from text you can actually quote: the meta title, the page text, or words readable in the screenshot. When none of those contain the page's title, return null for the title; a specific-sounding guess is worse than none. Never invent an editorial retitle; when the captured title already describes the page cleanly, return it unchanged.",
            "description: one or two plain sentences describing the page — no preamble, no markdown.",
        ]
        return lines.joined(separator: "\n")
    }

    /// The model's `{title, description}`, the title made displayable; nil
    /// when the answer holds no such object.
    static func parse(_ reply: String) -> (title: String?, description: String)? {
        guard let open = reply.firstIndex(of: "{"), let close = reply.lastIndex(of: "}"), open < close,
              let object = try? JSONSerialization.jsonObject(with: Data(reply[open...close].utf8)) as? [String: Any],
              let description = object["description"] as? String else { return nil }
        return ((object["title"] as? String).flatMap(CaptureNote.pageTitle), description.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

// MARK: - The app's sources

extension CaptureEnrichment {
    /// The network and the default AI provider.
    static func live() -> Sources {
        Sources(
            scrape: scrapePage,
            image: download,
            provider: AIStore.shared.defaultProvider,
            hasCredential: { (try? await LLM.credential(for: $0)) != nil },
            complete: { provider, system, prompt in
                // A pass holds the inbox: a provider that hangs lets it go.
                try await AudioMemos.withTimeout(60) { try await LLM.complete(provider, system: system, prompt: prompt) }
            }
        )
    }

    /// A page's meta tags. X posts, YouTube and LinkedIn (what Tauri asks
    /// through oEmbed) go through the link cards' own readers first; one that
    /// reads nothing is asked as any page, which tells offline from empty.
    static func scrapePage(_ url: URL) async -> Scrape {
        if LinkIDs.xPost(url) != nil || LinkIDs.youtube(url.absoluteString) != nil || LinkIDs.isLinkedIn(url) || url.host?.lowercased() == "lnkd.in",
           let preview = try? await LinkPreviews.fetch(url) {
            return .page(PageMeta(preview))
        }
        switch await get(url, type: "html", limit: 2 * 1024 * 1024) {
        case .unreachable: return .unreachable
        case .refused: return .page(nil)
        case let .body(data, final, _):
            return .page(LinkPreviews.parsePage(String(decoding: data, as: UTF8.self), url: final).map(PageMeta.init))
        }
    }

    static func download(_ url: URL) async -> Data? {
        guard case let .body(data, _, cut) = await get(url, type: "image/", limit: 20 * 1024 * 1024), !cut else { return nil }
        return data
    }

    private enum Answer {
        /// The body up to the limit (`cut` when there was more) and where it came from.
        case body(Data, URL, cut: Bool)
        /// This address will not give it: a 404, another kind of file.
        case refused
        /// Offline, rate limited or down: worth asking again later.
        case unreachable
    }

    /// Reads at most `limit` bytes, and none of a file of another kind: a
    /// captured link can point at a film (`fetch_bounded` in Tauri).
    private static func get(_ url: URL, type: String, limit: Int) async -> Answer {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { return .refused }
            if http.statusCode == 429 || http.statusCode >= 500 { return .unreachable }
            guard (200..<300).contains(http.statusCode), http.mimeType?.lowercased().contains(type) == true else { return .refused }
            var data = Data()
            for try await byte in bytes {
                if data.count == limit { return .body(data, http.url ?? url, cut: true) }
                data.append(byte)
            }
            return .body(data, http.url ?? url, cut: false)
        } catch let error as URLError where [.appTransportSecurityRequiresSecureConnection, .unsupportedURL, .badURL].contains(error.code) {
            return .refused
        } catch {
            return .unreachable
        }
    }
}

extension CaptureEnrichment.PageMeta {
    init(_ preview: LinkPreview) {
        self.init(title: CaptureNote.metaValue(preview.title), description: CaptureNote.metaValue(preview.description),
                  siteName: CaptureNote.metaValue(preview.site), imageURL: preview.imageURL)
    }
}
