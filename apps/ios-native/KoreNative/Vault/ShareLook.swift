import Foundation

/// How a shared link is written, as Tauri's share sheet offers it
/// (ShareExtension/ShareChoices.swift): the looks each kind of link has, the
/// one a first share starts on, and the last one picked, remembered per kind.
/// The Markdown is the shape Kore's link looks read (UI/LinkLooks.swift).
enum ShareLook: String, Codable {
    /// `[Title](url)`: a pill inside the line.
    case link
    /// The bare URL on its own line: title, site and picture.
    case card
    /// A page's ```` ```embed ```` fence with `layout: large`.
    case large
    /// `![](url)`: the real post, the playable video.
    case embed
    /// The bare URL with the selected text (else the page's description) quoted
    /// under it; for a post in a folder, its Markdown card.
    case text

    enum Kind: String {
        case post, video, page

        static func of(_ url: URL) -> Kind {
            guard let host = url.host?.lowercased() else { return .page }
            func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
            let parts = url.pathComponents
            if on("x.com") || on("twitter.com"), parts.count >= 4, parts[2] == "status", !parts[1].isEmpty { return .post }
            if on("youtube.com") || on("youtu.be") { return .video }
            return .page
        }

        /// The looks offered, in the order the sheet lists them. Text needs
        /// words from the page to quote. A page or a video in a folder always
        /// keeps its whole text there, so Text is not offered; a post there
        /// can be its Markdown card.
        func looks(quoting: Bool, inFolder: Bool) -> [ShareLook] {
            switch self {
            case .post: inFolder ? [.link, .text, .embed] : [.link, .embed]
            case .video: [.link, .embed, .card]
            case .page: [.link, .card, .large] + (quoting && !inFolder ? [.text] : [])
            }
        }

        /// A post in a folder starts as its card: readable in any Markdown
        /// app and by any agent, where the embed is a bare URL outside Kore.
        fileprivate func defaultLook(inFolder: Bool) -> ShareLook {
            switch self {
            case .post: inFolder ? .text : .embed
            case .video: .embed
            case .page: .card
            }
        }

        fileprivate func key(inFolder: Bool) -> String {
            "share.look." + (self == .post && inFolder ? "post-card" : rawValue)
        }
    }

    func label(for kind: Kind) -> String {
        switch self {
        case .link: "Link"
        case .card: "Card"
        case .large: "Large"
        case .embed: kind == .video ? "Video" : "Embed"
        case .text: kind == .post ? "Post" : "Text"
        }
    }

    /// The last look picked for `kind`, else its default: a remembered Text
    /// is the page's card in a folder.
    static func remembered(for kind: Kind, quoting: Bool, inFolder: Bool, defaults: UserDefaults = .standard) -> ShareLook {
        defaults.string(forKey: kind.key(inFolder: inFolder)).flatMap(ShareLook.init)
            .flatMap { kind.looks(quoting: quoting, inFolder: inFolder).contains($0) ? $0 : nil } ?? kind.defaultLook(inFolder: inFolder)
    }

    static func remember(_ look: ShareLook, for kind: Kind, inFolder: Bool) {
        UserDefaults.standard.set(look.rawValue, forKey: kind.key(inFolder: inFolder))
    }

    /// The lines that write `address` this way, a thought after it. A list
    /// item but for the large fence, which never sits after a list marker;
    /// a card or an embed keeps its line to itself, so the thought goes below.
    func markdown(address: String, label: String, thought: String, quote: String? = nil) -> String {
        switch self {
        case .link:
            return "- [\(label)](\(address))" + (thought.isEmpty ? "" : " · " + thought)
        case .card:
            return "- \(address)" + (thought.isEmpty ? "" : "\n  " + thought)
        case .embed:
            return "- ![](\(address))" + (thought.isEmpty ? "" : "\n  " + thought)
        case .text:
            // Each line quoted, under the URL inside the list item.
            let lines = (quote ?? "").components(separatedBy: .newlines).map { $0.isEmpty ? "  >" : "  > " + $0 }
            return "- \(address)" + (quote == nil ? "" : "\n" + lines.joined(separator: "\n")) + (thought.isEmpty ? "" : "\n  " + thought)
        case .large:
            return "```embed\n\(address)\nlayout: large\n```" + (thought.isEmpty ? "" : "\n" + thought)
        }
    }
}
