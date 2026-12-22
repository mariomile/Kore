import SwiftUI

/// A file in the grid, by what is in it. A picture is the whole card, its
/// name on hover. Everything else is titled like a note, its content under
/// the name: a PDF's first page, a web page, a frame, a board, a table.
struct FileCard: View {
    let file: VaultFile
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false
    /// Bumped when the file's look was read after the card showed.
    @State private var reads = 0
    @FocusState private var focused: Bool

    var body: some View {
        let _ = reads
        let card = CardFile(file, in: store.vault)
        let look = CardLooks.shared.known(card) ?? CardLook(named: card.url)
        Button { session.openPath(file.path) } label: {
            content(card, look).modifier(GridCardSurface(hovering: hovering))
        }
        .buttonStyle(KorePress(scale: 0.99))
        .focused($focused)
        .onHover { hovering = $0 }
        .contextMenu { MenuItems(items: FileMenu.actions(file.path, store: store, session: session)) }
        .accessibilityLabel("\(file.kindName), \(file.title), \(day)")
        .accessibilityIdentifier("file.card")
        .task(id: card) {
            guard CardLooks.shared.known(card) == nil else { return }
            await Task.detached(priority: .userInitiated) { CardLooks.shared.read(card) }.value
            reads += 1
        }
    }

    private var day: String { RelativeDay.recency(file.modified) }

    @ViewBuilder private func content(_ card: CardFile, _ look: CardLook) -> some View {
        switch look {
        case .picture(let ratio):
            CardPicture(file: card)
                // Never taller than 4:5, so one long screenshot leaves room for the rest.
                .aspectRatio(max(ratio, 0.8), contentMode: .fit)
                .overlay(alignment: .bottom) { caption }
        case .icon(let size):
            CardPicture(file: card)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: min(10, size.height / 4), style: .continuous))
                .frame(maxWidth: .infinity)
                .frame(height: 96)
                .overlay(alignment: .bottom) { caption }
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
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: reason == .locked ? "Lock" : file.kind.icon, size: 20)
                        Text(label(reason)).font(MacTokens.meta)
                    }
                    .foregroundStyle(MacTokens.textSecondary)
                }
                .frame(height: 88)
                .padding(.horizontal, Self.inset).padding(.bottom, Self.inset)
            }
        }
    }

    private static let inset: CGFloat = 14

    /// The name and what the file is, over its content.
    private func titled(@ViewBuilder _ preview: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.title)
                    .font(MacTokens.headline)
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(file.kindName) · \(day)")
                    .font(MacTokens.meta)
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, MacTokens.space4)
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
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surfaceHover))
    }

    private func label(_ reason: CardLook.Reason) -> String {
        switch reason {
        case .locked: "Locked"
        case .notDownloaded: "Not downloaded"
        case .unreadable: "No preview"
        case .noPreview: Int64(file.bytes).formatted(.byteCount(style: .file))
        }
    }

    /// A picture's name, on hover or keyboard focus.
    private var caption: some View {
        HStack(spacing: MacTokens.space2) {
            Text(file.title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(day).monospacedDigit().fixedSize()
        }
        .font(MacTokens.font(MacTokens.text2xs, .medium))
        .foregroundStyle(MacTokens.onScrim)
        .padding(.horizontal, MacTokens.space3)
        .padding(.top, MacTokens.space8)
        .padding(.bottom, 10)
        .background(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: MacTokens.scrim.opacity(0.55), location: 0.45), .init(color: MacTokens.scrim.opacity(0.72), location: 1)],
                                   startPoint: .top, endPoint: .bottom))
        .opacity(hovering || focused ? 1 : 0)
        .animation(.easeOut(duration: 0.12), value: hovering || focused)
        .allowsHitTesting(false)
    }
}

/// White paper on a card: a hairline and a soft shadow, a step darker at night.
private struct Paper<Sheet: Shape>: ViewModifier {
    let shape: Sheet
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .overlay(MacTokens.scrim.opacity(scheme == .dark ? 0.12 : 0))
            .clipShape(shape)
            .overlay(shape.stroke(scheme == .dark ? MacTokens.borderStrong : MacTokens.border, lineWidth: 0.5))
            .background(shape.fill(MacTokens.surface).shadow(color: .black.opacity(0.09), radius: 5, y: 2))
    }
}

private struct PlayDisc: View {
    var body: some View {
        KoreIcon(name: "Play", size: 18)
            .foregroundStyle(MacTokens.onScrim)
            .frame(width: 44, height: 44)
            .background(Circle().fill(MacTokens.scrim.opacity(0.6)))
    }
}

private struct CanvasFileThumbnail: View {
    let file: CardFile
    @State private var board: CanvasLibrary.Thumbnail?
    @State private var read = false

    var body: some View {
        ZStack {
            if let board {
                CanvasThumbnail(thumbnail: board).padding(MacTokens.space3)
            } else if read {
                Text("Empty").font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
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
                Text(table == nil ? "No preview" : "Empty").font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // As tall as it can get, read or not: the grid never moves.
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.line * CGFloat(BaseCard.maxRows + 1), alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surfaceHover))
        .task(id: file) {
            table = await BaseCards.shared.card(at: file.url, in: store.vault, notes: store.notes, revision: store.revision)
            read = true
        }
    }

    private func row(_ cells: [String], header: Bool) -> some View {
        HStack(spacing: MacTokens.space2) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                Text(cell)
                    .foregroundStyle(header || index > 0 ? MacTokens.textSecondary : MacTokens.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(header ? MacTokens.font(MacTokens.text2xs, .medium) : MacTokens.meta)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: Self.line)
    }
}
