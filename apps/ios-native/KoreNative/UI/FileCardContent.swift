import SwiftUI

/// What is in a file, by its look. A picture is the whole card. Everything
/// else is titled like a note, its content under the name: a PDF's first
/// page, a web page, a frame, a board, a table.
struct FileCardContent: View {
    let file: VaultFile
    let card: CardFile
    let look: CardLook
    /// When the file changed, as this app's cards say it.
    let day: String

    var body: some View {
        switch look {
        case .picture(let ratio):
            CardPicture(file: card)
                // Never taller than 4:5, so one long screenshot leaves room for the rest.
                .aspectRatio(max(ratio, 0.8), contentMode: .fit)
        case .icon(let size):
            CardPicture(file: card)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: min(CardStyle.radius, size.height / 4), style: .continuous))
                .frame(maxWidth: .infinity)
                .frame(height: CardStyle.iconRow)
        case .page(let ratio):
            titled { sheet(card, window: ratio > 1 ? ratio : 1 / 1.02, whole: ratio > 1) }
        case .webPage:
            titled { sheet(card, window: 1.6, whole: false) }
        case .video:
            titled {
                CardPicture(file: card)
                    .aspectRatio(1.6, contentMode: .fit)
                    .overlay { PlayDisc() }
                    .clipShape(RoundedRectangle(cornerRadius: CardStyle.radius, style: .continuous))
                    .padding(.horizontal, CardStyle.inset).padding(.bottom, CardStyle.inset)
            }
        case .canvas:
            titled { well { CanvasFileThumbnail(file: card) }.aspectRatio(1.6, contentMode: .fit).padding(.horizontal, CardStyle.inset).padding(.bottom, CardStyle.inset) }
        case .base, .table:
            titled { TableThumbnail(file: card).padding(.horizontal, CardStyle.inset).padding(.bottom, CardStyle.inset) }
        case .plain(let reason):
            titled {
                well {
                    HStack(spacing: CardStyle.gap) {
                        KoreIcon(name: reason == .locked ? "Lock" : file.kind.icon, size: 20)
                        Text(label(reason)).font(CardStyle.meta)
                    }
                    .foregroundStyle(CardStyle.textSecondary)
                }
                .frame(height: 88)
                .padding(.horizontal, CardStyle.inset).padding(.bottom, CardStyle.inset)
            }
        }
    }

    /// The name and what the file is, over its content.
    private func titled(@ViewBuilder _ preview: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.title)
                    .font(CardStyle.title)
                    .foregroundStyle(CardStyle.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(file.kindName) · \(day)")
                    .font(CardStyle.meta)
                    .monospacedDigit()
                    .foregroundStyle(CardStyle.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, CardStyle.titleInset)
            .padding(.top, CardStyle.inset)
            preview()
        }
    }

    /// A page lying on the card. A tall one rises from the card's bottom
    /// edge, a wide one (a slide) shows whole.
    private func sheet(_ card: CardFile, window: CGFloat, whole: Bool) -> some View {
        let radius = CardStyle.sheetRadius
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: whole ? radius : 0, bottomTrailingRadius: whole ? radius : 0, topTrailingRadius: radius, style: .continuous)
        return CardPicture(file: card, alignment: .top)
            .aspectRatio(window, contentMode: .fit)
            .modifier(Paper(shape: shape))
            .padding(.horizontal, CardStyle.inset)
            .padding(.bottom, whole ? CardStyle.inset : 0)
    }

    private func well(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: CardStyle.radius, style: .continuous).fill(CardStyle.surfaceHover))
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

    /// `--shadow-sm`, which only the theme changes.
    private var shade: (near: Double, far: Double) { scheme == .dark ? (0.3, 0.22) : (0.04, 0.04) }

    func body(content: Content) -> some View {
        content
            .overlay(CardStyle.scrim.opacity(scheme == .dark ? 0.12 : 0))
            .clipShape(shape)
            .decoration(shape.stroke(scheme == .dark ? CardStyle.edge : CardStyle.hairline, lineWidth: 0.5))
            .background {
                shape.fill(CardStyle.surface)
                    .shadow(color: CardStyle.scrim.opacity(shade.near), radius: 0.5, y: 1)
                    .shadow(color: CardStyle.scrim.opacity(shade.far), radius: 3, y: 2)
            }
    }
}

private struct PlayDisc: View {
    var body: some View {
        KoreIcon(name: "Play", size: 18)
            .foregroundStyle(CardStyle.onScrim)
            .frame(width: 44, height: 44)
            .background(Circle().fill(CardStyle.scrim.opacity(0.6)))
    }
}

private struct CanvasFileThumbnail: View {
    let file: CardFile
    @State private var board: CanvasLibrary.Thumbnail?
    @State private var read = false

    var body: some View {
        ZStack {
            if let board {
                CardStyle.board(board).padding(12)
            } else if read {
                Text("Empty").font(CardStyle.meta).foregroundStyle(CardStyle.textSecondary)
            }
        }
        .task(id: file) {
            board = await Task.detached(priority: .userInitiated) { CanvasLibrary.thumbnail(at: file.url) }.value
            read = true
        }
    }
}

/// The top of a base's first view or of a CSV file.
private struct TableThumbnail: View {
    let file: CardFile
    @Environment(VaultStore.self) private var store
    @State private var table: CardTable?
    @State private var read = false

    private static let line: CGFloat = 28
    private struct Reading: Equatable { let file: CardFile, revision: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let table, !table.rows.isEmpty {
                row(table.columns, header: true)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { row($1, header: false) }
            } else if read {
                Text(table == nil ? "No preview" : "Empty").font(CardStyle.meta).foregroundStyle(CardStyle.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // As tall as it can get, read or not: the grid never moves.
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.line * CGFloat(CardTable.maxRows + 1), alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: CardStyle.radius, style: .continuous).fill(CardStyle.surfaceHover))
        .task(id: Reading(file: file, revision: store.revision)) {
            let fresh = file.kind == .base
                ? await BaseCards.shared.table(at: file.url, in: store.vault, notes: store.notes, revision: store.revision)
                : await Task.detached(priority: .userInitiated) { CardTable.delimited(at: file.url) }.value
            guard !Task.isCancelled else { return }
            table = fresh
            read = true
        }
    }

    private func row(_ cells: [String], header: Bool) -> some View {
        HStack(spacing: CardStyle.gap) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                Text(cell)
                    .foregroundStyle(header || index > 0 ? CardStyle.textSecondary : CardStyle.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(header ? CardStyle.metaStrong : CardStyle.meta)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: Self.line)
    }
}
