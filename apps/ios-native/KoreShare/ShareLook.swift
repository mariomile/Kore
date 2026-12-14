import SwiftUI

/// How a shared link is written, as Tauri's share sheet offers it
/// (ShareExtension/ShareChoices.swift): the looks each kind of link has, the
/// one a first share starts on, and the last one picked, remembered per kind.
/// The Markdown is the shape Kore's link looks read (UI/LinkLooks.swift).
enum ShareLook: String, CaseIterable {
    /// `[Title](url)`: a pill inside the line.
    case link
    /// The bare URL on its own line: title, site and picture.
    case card
    /// A page's ```` ```embed ```` fence with `layout: large`.
    case large
    /// `![](url)`: the real post, the playable video.
    case embed
    /// The bare URL with the selected text (else the page's description) quoted under it.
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
        /// words from the page to quote.
        func looks(quoting: Bool) -> [ShareLook] {
            switch self {
            case .post: [.link, .embed]
            case .video: [.link, .embed, .card]
            case .page: [.link, .card, .large] + (quoting ? [.text] : [])
            }
        }

        var defaultLook: ShareLook {
            switch self {
            case .post, .video: .embed
            case .page: .card
            }
        }
    }

    func label(for kind: Kind) -> String {
        switch self {
        case .link: "Link"
        case .card: "Card"
        case .large: "Large"
        case .embed: kind == .video ? "Video" : "Embed"
        case .text: "Text"
        }
    }

    /// The last look picked for `kind`, else its default.
    static func remembered(for kind: Kind, quoting: Bool) -> ShareLook {
        UserDefaults.standard.string(forKey: "share.look." + kind.rawValue).flatMap(ShareLook.init)
            .flatMap { kind.looks(quoting: quoting).contains($0) ? $0 : nil } ?? kind.defaultLook
    }

    static func remember(_ look: ShareLook, for kind: Kind) {
        UserDefaults.standard.set(look.rawValue, forKey: "share.look." + kind.rawValue)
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

/// The "How" chips under a shared link.
struct ShareHow: View {
    let model: ShareModel
    let url: URL

    var body: some View {
        let kind = ShareLook.Kind.of(url)
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text("How")
                .font(.inter(13, .medium))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.horizontal, Tokens.space2)
            HStack(spacing: Tokens.space2) {
                ForEach(kind.looks(quoting: model.page?.quotable != nil), id: \.self) { look in
                    let active = model.look == look
                    Button {
                        model.look = look
                        ShareLook.remember(look, for: kind)
                    } label: {
                        Text(look.label(for: kind))
                            .font(.inter(14, .medium))
                            .foregroundStyle(Color(token: active ? Tokens.accent : Tokens.text))
                            .padding(.horizontal, Tokens.space4)
                            .frame(height: 36)
                            .background(Capsule().fill(active ? Color(token: Tokens.accent).opacity(0.15) : Color(token: Tokens.surface)))
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("share-how-\(look.rawValue)")
                }
            }
        }
    }
}
