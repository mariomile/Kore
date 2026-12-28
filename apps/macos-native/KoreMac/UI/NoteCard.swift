import SwiftUI

/// A note in the grid, as Tauri's card and the iPhone's: its first picture
/// edge to edge, the title, the start of the note drawn as it reads, then
/// its tags and when it changed. A typed note's card carries its property
/// chips under the title (all-notes-grid.tsx `CardPropertyChips`).
struct NoteCard<Chips: View>: View {
    let note: NoteSummary
    @ViewBuilder var chips: Chips
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let _ = RowProbe.built += 1
        NoteLookReader(note: note) { look in
            Button { session.openPath(note.path) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    if let picture = look?.picture {
                        NotePicture(picture: picture)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: MacTokens.space2) {
                            Text(note.displayTitle)
                                .font(MacTokens.headline)
                                .foregroundStyle(MacTokens.text)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if note.pinned {
                                KoreIcon(name: "Pin", size: 12).foregroundStyle(MacTokens.textMuted).padding(.top, 2)
                            }
                        }
                        chips
                        if let look, !look.preview.blocks.isEmpty {
                            if !RowProbe.off.contains("words") { CardBody(look: look).padding(.top, 10) } else { Color.clear.frame(height: 190) }
                        }
                        HStack(spacing: 6) {
                            TagChips(tags: store.noteTags[note.path] ?? [])
                            Spacer(minLength: 0)
                            Text(RelativeDay.recency(note.modified))
                                .font(MacTokens.meta)
                                .monospacedDigit()
                                .foregroundStyle(MacTokens.textSecondary)
                        }
                        .padding(.top, 14)
                    }
                    .padding(MacTokens.space4)
                }
                .probed("surface") { $0.modifier(GridCardSurface(hovering: $hovering)) }
            }
            .buttonStyle(KorePress(scale: 0.99))
            .probed("pointer") { $0.onPointer { hovering = $0 } }
            .probed("menu") { $0.contextMenu { NoteMenu(note: note) } }
            // Onto a folder card, a folder tile or a sidebar folder: moves it there.
            .probed("drag") { $0.draggable(NoteDrag(path: note.path)) { Text(note.displayTitle).font(MacTokens.row).padding(MacTokens.space2) } }
            .accessibilityIdentifier("note.card")
        }
    }
}

extension NoteCard where Chips == EmptyView {
    init(note: NoteSummary) { self.init(note: note) { EmptyView() } }
}

/// The start of a note on its card: as tall as its words up to a cap, where
/// it fades into the card.
private struct CardBody: View {
    let look: NoteLook

    var body: some View {
        CardPreviewLayout(limit: 180) {
            CardBlocks(look: look)
            LinearGradient(colors: [MacTokens.surface.opacity(0), MacTokens.surface], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        // The card is one button: a link in its words is not another.
        .allowsHitTesting(false)
    }
}

/// Its first view at its own height, never over `limit`; the second covers
/// the last lines, only when some are cut.
struct CardPreviewLayout: Layout {
    let limit: CGFloat
    private static let fade: CGFloat = 36

    /// Share the full text measurement between sizing and placement. A
    /// changed preview gets a new layout cache, and a resize rewraps it.
    struct Cache {
        private var measured: (width: CGFloat?, size: CGSize)?

        mutating func naturalSize(at width: CGFloat?, measure: () -> CGSize) -> CGSize {
            if let measured, measured.width == width { return measured.size }
            let size = measure()
            measured = (width, size)
            return size
        }
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let natural = cache.naturalSize(at: proposal.width) {
            subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        }
        return CGSize(width: proposal.width ?? natural.width, height: min(natural.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let width = ProposedViewSize(width: bounds.width, height: nil)
        let natural = cache.naturalSize(at: bounds.width) { subviews[0].sizeThatFits(width) }
        let cut = natural.height > bounds.height + 0.5
        subviews[0].place(at: bounds.origin, proposal: width)
        let fade = cut ? Self.fade : 0
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.maxY - fade), proposal: ProposedViewSize(width: bounds.width, height: fade))
    }
}

/// The start of a note as it reads, at its own height.
struct CardBlocks: View {
    let look: NoteLook

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(look.preview.blocks.enumerated()), id: \.offset) { _, block in
                CardBlock(block: block, look: look)
            }
        }
    }
}

private struct CardBlock: View {
    let block: CardPreview.Block
    let look: NoteLook

    var body: some View {
        switch block {
        case let .heading(text):
            line(text, weight: .semibold, ink: MacTokens.text)
        case let .paragraph(text):
            line(text)
        case let .quote(text):
            // Set in, as in the note.
            line(text)
                .padding(.leading, MacTokens.space3)
        case let .bullet(text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                line(text)
            }
        case let .task(text, done):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                KoreIcon(name: done ? "CheckCircle" : "Circle", size: 13)
                    .foregroundStyle(done ? MacTokens.accent : MacTokens.textMuted)
                    .onFirstTextLine(MacTokens.textXs)
                line(text).strikethrough(done)
            }
        case let .table(rows):
            table(rows)
        case let .post(name, handle, date, avatar, words):
            post(name: name, handle: handle, date: date, avatar: avatar.flatMap { look.avatars[$0] }, words: words)
        case let .link(url):
            CardLink(url: url, isPrivate: look.preview.isPrivate)
        }
    }

    private var tile: some View { RoundedRectangle(cornerRadius: CardStyle.radius, style: .continuous).fill(MacTokens.surfaceHover) }

    private func line(_ text: String, weight: MacTokens.Weight = .regular, ink: Color = MacTokens.textSecondary) -> some View {
        Text(CardWords.shared.styled(text))
            .font(MacTokens.font(MacTokens.textXs, weight))
            .foregroundStyle(ink)
            .tint(MacTokens.accent)
            .lineSpacing(2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A table sized to its words: at most three columns and four rows.
    private func table(_ rows: [[String]]) -> some View {
        let shown = rows.prefix(4).map { Array($0.prefix(3)) }
        let columns = shown.map(\.count).max() ?? 0
        return Grid(alignment: .leading, horizontalSpacing: MacTokens.space2, verticalSpacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        Text(CardWords.shared.styled(column < row.count ? row[column] : ""))
                            .font(MacTokens.font(MacTokens.text2xs, index == 0 ? .medium : .regular))
                            .foregroundStyle(index == 0 ? MacTokens.textSecondary : MacTokens.text)
                            .tint(MacTokens.accent)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(10)
        .background(tile)
    }

    /// A saved X post: its author, then its words.
    private func post(name: String, handle: String, date: String, avatar: CardFile?, words: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: MacTokens.space2) {
                Group {
                    if let avatar {
                        CardPicture(file: avatar)
                    } else {
                        Text((name.isEmpty ? handle : name).prefix(1).uppercased())
                            .font(MacTokens.font(MacTokens.text2xs, .semibold))
                            .foregroundStyle(MacTokens.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(MacTokens.surfaceActive)
                    }
                }
                .frame(width: 24, height: 24)
                .clipShape(Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(MacTokens.font(MacTokens.text2xs, .semibold)).foregroundStyle(MacTokens.text)
                    Text([handle.isEmpty ? "" : "@" + handle, date].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                }
                .lineLimit(1)
            }
            ForEach(Array(words.prefix(4).enumerated()), id: \.offset) { _, words in line(words, ink: MacTokens.text) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tile)
    }
}

/// A bare link: its page's title and site once fetched, else its address
/// (always, in a private note).
private struct CardLink: View {
    let url: String
    let isPrivate: Bool
    @State private var arrived = 0

    var body: some View {
        let _ = arrived
        let preview = isPrivate ? nil : LinkPreviews.shared.preview(url)
        let address = url.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression)
        VStack(alignment: .leading, spacing: 2) {
            Text(preview?.title ?? address)
                .font(MacTokens.font(MacTokens.text2xs, .semibold))
                .foregroundStyle(MacTokens.text)
                // One line, so a title that arrives never moves the grid.
                .lineLimit(1)
            HStack(spacing: 4) {
                KoreIcon(name: "Link", size: 12)
                Text(preview.flatMap { $0.site.isEmpty ? nil : $0.site } ?? String(address.prefix { $0 != "/" })).lineLimit(1)
            }
            .font(MacTokens.meta)
            .foregroundStyle(MacTokens.textSecondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: CardStyle.radius, style: .continuous).fill(MacTokens.surfaceHover))
        .onReceive(NotificationCenter.default.publisher(for: LinkPreviews.changed)) { note in
            if note.object as? String == url { arrived += 1 }
        }
    }
}

/// Inline Markdown as a card shows it, styled once per line of text: bold,
/// code and links read, `[[Note|label]]` by its label.
final class CardWords {
    static let shared = CardWords()
    private let cache = NSCache<NSString, Box>()
    private final class Box { let words: AttributedString; init(_ words: AttributedString) { self.words = words } }

    private static let code = try! NSRegularExpression(pattern: #"`[^`]+`"#)
    private static let wiki = try! NSRegularExpression(pattern: #"!?\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#)
    /// `==marks==` and a trailing `^anchor`: marks a card has no use for.
    private static let hidden = try! NSRegularExpression(pattern: #"==|(?<!\S)\^[A-Za-z0-9-]+\s*$"#)

    func styled(_ text: String) -> AttributedString {
        // Links carry the accent's line: a new accent styles them again.
        let key = "\(MacInks.shared.version) \(text)" as NSString
        if let hit = cache.object(forKey: key) { return hit.words }
        let words = Self.style(text)
        cache.setObject(Box(words), forKey: key)
        return words
    }

    private static func style(_ text: String) -> AttributedString {
        // Most lines are plain words.
        guard text.contains(where: { "*_`[~=^%<\\".contains($0) }) else { return AttributedString(text) }
        var markdown = NoteMarks.reading(text)
        markdown = hidden.stringByReplacingMatches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown), withTemplate: "")
        // Swift Markdown treats a destination with spaces as plain text.
        // Cards open the whole note, as for wiki links below.
        if markdown.contains("]("), markdown.lowercased().contains(".pdf") {
            let code = Self.code.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown))
            for match in InlineLinks.rule.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).reversed() {
                guard match.range(at: 1).length == 0, match.range(at: 2).length > 0,
                      let destination = Range(match.range(at: 3), in: markdown),
                      !code.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }),
                      InlineLinks.pdf(String(markdown[destination])) != nil else { continue }
                markdown.replaceSubrange(destination, with: "kore-note://card")
            }
        }
        for match in wiki.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).reversed() {
            guard let whole = Range(match.range, in: markdown), let target = Range(match.range(at: 1), in: markdown) else { continue }
            let name = String(markdown[target])
            let label = Range(match.range(at: 2), in: markdown).map { String(markdown[$0]) }
                ?? MacMarkdownStyler.isoDay(name).map(MacMarkdownStyler.chipLabel) ?? (name as NSString).lastPathComponent
            markdown.replaceSubrange(whole, with: "[\(label)](\(ReplyLinks.address("card")))")
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var out = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(text)
        for run in out.runs where run.link != nil {
            out[run.range].underlineStyle = MacTokens.linkLine
        }
        return out
    }
}
