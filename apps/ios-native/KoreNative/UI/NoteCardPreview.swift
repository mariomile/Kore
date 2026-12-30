import SwiftUI

/// A note in the grid, as Kore's card: its first picture edge to edge, the
/// title, the start of the note drawn as it reads (lists, tasks, tables, X
/// posts, tags), then when it changed. As tall as what it shows, up to a cap;
/// a note with nothing past its title is just the title and the date.
struct NoteCard: View {
    let note: NoteSummary
    var type: NoteType? = nil

    static let bodyCap: CGFloat = 180

    var body: some View { NoteLookReader(note: note) { card($0) } }

    private func card(_ look: NoteLook?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let picture = look?.picture {
                NotePicture(picture: picture)
            }
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.space1) {
                    Text(note.displayTitle)
                        .font(.inter(15, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if note.pinned {
                        Spacer(minLength: 0)
                        KoreIcon(name: "Pin", size: 14)
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .onFirstTextLine(capHeight: Tokens.inter(15, .semibold).capHeight)
                    }
                }
                if let look, !look.preview.blocks.isEmpty {
                    CardBody(look: look)
                }
                if let type {
                    TypePill(type: type, compact: true)
                } else {
                    Text(note.modified.koreShort)
                        .font(.inter(12))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            .padding(Tokens.cardPadding)
        }
        .modifier(CardSurface())
    }
}

/// The card's body: as tall as the blocks, up to the cap, fading out when cut.
private struct CardBody: View {
    let look: NoteLook
    @State private var natural: CGFloat = 0

    var body: some View {
        let cut = natural > NoteCard.bodyCap
        CardBlocks(look: look)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { natural = $0 }
            // Its own height, never more; cut at the cap.
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: cut ? NoteCard.bodyCap : nil, alignment: .top)
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: cut ? 0.82 : 1), .init(color: cut ? .clear : .black, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

/// The start of a note as it reads, at its own height.
struct CardBlocks: View {
    let look: NoteLook
    /// The paragraphs' colour; headings keep the text's.
    var ink = Tokens.text

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(look.preview.blocks.enumerated()), id: \.offset) { _, block in
                CardBlock(block: block, look: look, ink: ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct CardBlock: View {
    let block: CardPreview.Block
    let look: NoteLook
    let ink: UIColor
    @State private var arrived = 0

    private static let size: CGFloat = 13

    var body: some View {
        switch block {
        case let .heading(text):
            MetaText.text(text, size: Self.size, color: Color(token: Tokens.text))
                .font(.inter(Self.size, .semibold))
                .textRenderer(ChipRenderer())
        case let .paragraph(text):
            line(text, color: Color(token: ink))
        case let .quote(text):
            // Set in and quieter, as in the note.
            line(text, color: Color(token: Tokens.textSecondary))
                .padding(.leading, Tokens.space3)
        case let .bullet(text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").font(.inter(Self.size)).foregroundStyle(Color(token: Tokens.textMuted))
                line(text, color: Color(token: ink))
            }
        case let .task(text, done):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                KoreIcon(name: done ? "CheckCircle" : "Circle", size: 13)
                    .foregroundStyle(Color(token: done ? Tokens.accent : Tokens.textMuted))
                    .onFirstTextLine(capHeight: Tokens.inter(Self.size).capHeight)
                line(text, color: Color(token: done ? Tokens.textMuted : ink))
                    .strikethrough(done)
            }
        case let .table(rows):
            table(rows)
        case let .post(name, handle, date, avatar, words):
            post(name: name, handle: handle, date: date, avatar: avatar, words: words)
        case let .link(url):
            link(url)
        }
    }

    private func line(_ text: String, color: Color = Color(token: Tokens.text)) -> some View {
        MetaText.text(text, size: Self.size, color: color)
            .font(.inter(Self.size))
            .lineSpacing(2)
            .textRenderer(ChipRenderer())
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A table sized to its words: at most three columns and four rows.
    private func table(_ rows: [[String]]) -> some View {
        let shown = rows.prefix(4).map { Array($0.prefix(3)) }
        let columns = shown.map(\.count).max() ?? 0
        return Grid(alignment: .leading, horizontalSpacing: Tokens.space2, verticalSpacing: 4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        MetaText.text(column < row.count ? row[column] : "", size: 12, color: Color(token: index == 0 ? Tokens.textSecondary : Tokens.text))
                            .font(.inter(12, index == 0 ? .semibold : .regular))
                            .textRenderer(ChipRenderer())
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(Tokens.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
    }

    /// A captured X post: avatar (or initials), name, handle and date, then its words.
    private func post(name: String, handle: String, date: String, avatar: String?, words: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Tokens.space2) {
                Group {
                    if let face = avatar.flatMap({ look.avatars[$0] }) {
                        CardPicture(file: face)
                    } else {
                        Text(Initials.of(name.isEmpty ? handle : name))
                            .font(.inter(10, .semibold))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(token: Tokens.surfaceActive))
                    }
                }
                .frame(width: 24, height: 24)
                .clipShape(Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.inter(12, .semibold)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Text([handle.isEmpty ? "" : "@" + handle, date].filter { !$0.isEmpty }.joined(separator: " · ")).font(.inter(11)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                }
            }
            ForEach(Array(words.prefix(4).enumerated()), id: \.offset) { _, text in line(text) }
        }
        .padding(Tokens.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
    }

    /// A bare link: its page's title and site once fetched, else its address
    /// (always, in a private note).
    private func link(_ url: String) -> some View {
        let preview = look.preview.isPrivate ? nil : LinkPreviews.shared.preview(url)
        let host = URL(string: url)?.host()?.replacingOccurrences(of: "www.", with: "") ?? url
        let address = url.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression)
        return VStack(alignment: .leading, spacing: 2) {
            Text(preview?.title ?? address)
                .font(.inter(12, .semibold))
                .foregroundStyle(Color(token: Tokens.text))
                // One line, so a title that arrives never moves the grid.
                .lineLimit(1)
            HStack(spacing: 4) {
                KoreIcon(name: "Link", size: 11)
                Text(preview?.site.isEmpty == false ? preview!.site : host).lineLimit(1)
            }
            .font(.inter(11))
            .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .padding(Tokens.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        .id(arrived)
        .onReceive(NotificationCenter.default.publisher(for: LinkPreviews.changed)) { _ in arrived += 1 }
    }
}
