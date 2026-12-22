import SwiftUI

/// A file in the grid, by what is in it. A picture is the whole card, its
/// name in the menu a long press opens. Everything else is titled like a
/// note, its content under the name: a PDF's first page, a web page, a
/// frame, a board, a table.
struct FileCard: View {
    let file: VaultFile
    let open: () -> Void
    @Environment(VaultStore.self) private var store
    /// Bumped when the file's look was read after the card showed.
    @State private var reads = 0

    var body: some View {
        let _ = reads
        let card = CardFile(file, in: store.vault)
        let look = CardLooks.shared.known(card) ?? CardLook(named: card.url)
        Button(action: open) { content(card, look).modifier(CardSurface()) }
            .buttonStyle(RowPressStyle())
            .contextMenu {
                Section("\(file.name)\n\(day)") {
                    Button(action: open) { Label("Open", image: "Eye") }
                    ShareLink(item: card.url) { Label("Share", image: "Share") }
                }
            }
            .accessibilityLabel("\(file.kindName), \(file.title), \(day)")
            .accessibilityIdentifier("file.card")
            .task(id: card) {
                guard CardLooks.shared.known(card) == nil else { return }
                await Task.detached(priority: .userInitiated) { CardLooks.shared.read(card) }.value
                reads += 1
            }
    }

    private var day: String { file.modified.koreShort }

    @ViewBuilder private func content(_ card: CardFile, _ look: CardLook) -> some View {
        switch look {
        case .picture(let ratio):
            CardPicture(file: card)
                // Never taller than 4:5, so one long screenshot leaves room for the rest.
                .aspectRatio(max(ratio, 0.8), contentMode: .fit)
        case .icon(let size):
            CardPicture(file: card)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: min(10, size.height / 4), style: .continuous))
                .frame(maxWidth: .infinity)
                .frame(height: 84)
        case .page(let ratio):
            titled { sheet(card, window: ratio > 1 ? ratio : 1 / 1.02, whole: ratio > 1) }
        case .webPage:
            titled { sheet(card, window: 1.6, whole: false) }
        case .video:
            titled {
                CardPicture(file: card)
                    .aspectRatio(1.6, contentMode: .fit)
                    .overlay { PlayDisc() }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, Self.inset).padding(.bottom, Self.inset)
            }
        case .canvas:
            titled { well { CanvasFileThumbnail(file: card) }.aspectRatio(1.6, contentMode: .fit).padding(.horizontal, Self.inset).padding(.bottom, Self.inset) }
        case .base:
            titled { BaseTable(file: card).padding(.horizontal, Self.inset).padding(.bottom, Self.inset) }
        case .plain(let reason):
            titled {
                well {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: reason == .locked ? "Lock" : file.kind.icon, size: 20)
                        Text(label(reason)).font(.inter(12))
                    }
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                }
                .frame(height: 88)
                .padding(.horizontal, Self.inset).padding(.bottom, Self.inset)
            }
        }
    }

    private static let inset: CGFloat = Tokens.space3

    /// The name and what the file is, over its content.
    private func titled(@ViewBuilder _ preview: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.title)
                    .font(.inter(15, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(file.kindName) · \(day)")
                    .font(.inter(12))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1)
            }
            .padding(.horizontal, Tokens.space3)
            .padding(.top, Self.inset)
            preview()
        }
    }

    /// A page lying on the card. A tall one rises from the card's bottom
    /// edge, a wide one (a slide) shows whole.
    private func sheet(_ card: CardFile, window: CGFloat, whole: Bool) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: whole ? 6 : 0, bottomTrailingRadius: whole ? 6 : 0, topTrailingRadius: 6, style: .continuous)
        return CardPicture(file: card, alignment: .top)
            .aspectRatio(window, contentMode: .fit)
            .modifier(Paper(shape: shape))
            .padding(.horizontal, Self.inset)
            .padding(.bottom, whole ? Self.inset : 0)
    }

    private func well(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
    }

    private func label(_ reason: CardLook.Reason) -> String {
        switch reason {
        case .locked: "Locked"
        case .notDownloaded: "Not downloaded"
        case .unreadable: "No preview"
        case .noPreview: Int64(file.bytes).formatted(.byteCount(style: .file))
        }
    }
}

/// White paper on a card: a hairline and a soft shadow, a step darker at night.
private struct Paper<Sheet: Shape>: ViewModifier {
    let shape: Sheet
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .overlay(Color(token: Tokens.scrim).opacity(scheme == .dark ? 0.12 : 0))
            .clipShape(shape)
            .overlay(shape.stroke(scheme == .dark ? Color(token: Tokens.rule) : Color(token: Tokens.border), lineWidth: 0.5))
            .background(shape.fill(Color(token: Tokens.surface)).shadow(color: .black.opacity(0.09), radius: 5, y: 2))
    }
}

private struct PlayDisc: View {
    var body: some View {
        KoreIcon(name: "Play", size: 18)
            .foregroundStyle(Color(token: Tokens.onScrim))
            .frame(width: 44, height: 44)
            .background(Circle().fill(Color(token: Tokens.scrim).opacity(0.6)))
    }
}

private struct CanvasFileThumbnail: View {
    let file: CardFile
    @State private var board: CanvasLibrary.Thumbnail?
    @State private var read = false

    var body: some View {
        ZStack {
            if let board {
                CanvasThumbnailView(thumbnail: board).padding(Tokens.space3)
            } else if read {
                Text("Empty").font(.inter(12)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
        }
        .task(id: file) {
            board = await Task.detached(priority: .userInitiated) { CanvasLibrary.thumbnail(at: file.url) }.value
            read = true
        }
    }
}

/// The top of a base's first view.
private struct BaseTable: View {
    let file: CardFile
    @Environment(VaultStore.self) private var store
    @State private var table: BaseCard?
    @State private var read = false

    private static let line: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let table, !table.rows.isEmpty {
                row(table.columns, header: true)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { row($1, header: false) }
            } else if read {
                Text(table == nil ? "No preview" : "Empty").font(.inter(12)).foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // As tall as it can get, read or not: the grid never moves.
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.line * CGFloat(BaseCard.maxRows + 1), alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        .task(id: file) {
            table = await BaseCards.shared.card(at: file.url, in: store.vault, notes: store.notes, revision: store.revision)
            read = true
        }
    }

    private func row(_ cells: [String], header: Bool) -> some View {
        HStack(spacing: Tokens.space2) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                Text(cell)
                    .foregroundStyle(header || index > 0 ? Color(token: Tokens.textSecondary) : Color(token: Tokens.text))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(header ? .inter(12, .medium) : .inter(12))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: Self.line)
    }
}
