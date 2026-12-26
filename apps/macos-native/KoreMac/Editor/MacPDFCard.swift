import SwiftUI

/// A line that is one PDF (Tauri's pdf-card-dom.ts): its first page as a
/// sheet peeking out of the card, its name under it, and the whole card opens
/// the file. A PDF that can't be drawn (locked, damaged, still in iCloud)
/// folds to its name row. Its look and its picture are the ones All notes'
/// cards read, off the main thread, once for each version of the file.
struct MacPDFCard: View {
    /// nil once the file is gone.
    let file: CardFile?
    let title: String
    let actions: EmbedActions
    /// The room the card takes, once its file was read.
    let onHeight: (CGFloat) -> Void
    let open: () -> Void
    @State private var read: CardLook?
    @State private var hovering = false

    private static let stage: CGFloat = 200
    private static let footer: CGFloat = 56
    static let height = stage + footer
    private static let maxWidth: CGFloat = 544
    private static let maxSheet: CGFloat = 272

    /// The first page's width over its height; nil when it can't be drawn.
    private func ratio(_ look: CardLook) -> CGFloat? {
        if case .page(let ratio) = look { ratio } else { nil }
    }

    private var shownRatio: CGFloat? {
        file.flatMap { ratio(read ?? CardLooks.shared.known($0) ?? CardLook(named: $0.url)) }
    }

    var body: some View {
        Button(action: open) {
            VStack(spacing: 0) {
                if let file, let ratio = shownRatio { sheet(file, ratio: ratio) }
                name
            }
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .toneFade(hovering)
        .contextMenu {
            Button("Open \(title)", action: open)
            Button("Edit as typed", action: actions.edit)
            Divider()
            Button("Remove from note", role: .destructive, action: actions.remove)
        }
        .accessibilityLabel("Open \(title)")
        .accessibilityIdentifier("embed.pdf")
        .frame(maxWidth: Self.maxWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            guard let file else { return onHeight(Self.footer) }
            let look = await Task.detached(priority: .userInitiated) { CardLooks.shared.read(file) }.value
            guard !Task.isCancelled else { return }
            read = look
            onHeight(ratio(look) == nil ? Self.footer : Self.height)
        }
    }

    private func sheet(_ file: CardFile, ratio: CGFloat) -> some View {
        GeometryReader { area in
            let width = min(area.size.width * 0.62, Self.maxSheet)
            CardPicture(file: file, alignment: .top)
                .frame(width: width, height: min(width / ratio, Self.stage))
                .modifier(Paper(shape: RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)))
                .offset(y: hovering && !MacTokens.reduceMotion ? -3 : 0)
                .frame(maxWidth: .infinity)
                .padding(.top, MacTokens.space5)
        }
        .frame(height: Self.stage)
        .clipped()
    }

    private var name: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: "Note", size: 18).foregroundStyle(MacTokens.textSecondary)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surface))
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                Text("PDF").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: 0)
            KoreIcon(name: "ExternalLink", size: 16).foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: Self.footer)
    }
}
