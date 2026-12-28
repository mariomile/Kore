import SwiftUI

/// Tauri's Canvases page on the iPhone (canvas-index.tsx, #957): every
/// canvas in the vault as a card that draws the board itself, newest
/// first, two to a row. Boards under an `archive` folder wait behind a
/// collapsed Archived pill. Boards are drawn on the Mac: here they are
/// opened, renamed, moved and trashed.
struct CanvasesScreen: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @State private var entries: [CanvasLibrary.Entry]?
    @State private var archiveOpen = false
    @State private var change: FileChange?
    /// Goes up when a file came, went or moved.
    @State private var filesTurn = 0

    private struct Reading: Equatable { let notes: Int, files: Int }

    private let columns = [GridItem(.flexible(), spacing: Tokens.space3), GridItem(.flexible(), spacing: Tokens.space3)]

    var body: some View {
        let current = entries?.filter { !$0.archived } ?? []
        let archived = entries?.filter(\.archived) ?? []
        PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                if entries != nil, !current.isEmpty || !archived.isEmpty {
                    grid(current, muted: false)
                    if !archived.isEmpty { archive(archived) }
                }
            }
            .padding(.top, Tokens.space2)
            .padding(.bottom, Tokens.space6)
        }
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
        .background(Color(token: Tokens.surfaceApp))
        .overlay {
            if entries?.isEmpty == true {
                EmptyState(title: "No canvases yet", icon: "BoardView", message: "Make one on your Mac, or ask an agent to draw one.")
            }
        }
        .koreCollectionTitle("Canvases", count: entries?.filter { !$0.archived }.count, withBack: true)
        .changesFiles($change)
        .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk)) { _ in filesTurn += 1 }
        .task(id: Reading(notes: store.revision, files: filesTurn)) {
            let vault = store.vault
            entries = await Task.detached(priority: .userInitiated) { CanvasLibrary.entries(vault.files()) }.value
        }
    }

    private func grid(_ shown: [CanvasLibrary.Entry], muted: Bool) -> some View {
        LazyVGrid(columns: columns, spacing: Tokens.space3) {
            ForEach(shown) { entry in
                NavigationLink(value: FileRoute.canvas(entry.path)) {
                    CanvasEntryCard(entry: entry, muted: muted)
                }
                .buttonStyle(KorePressStyle(shape: AnyShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))))
                .contextMenu {
                    Section("\(CanvasDocument.displayName(entry.path))\n\(CanvasLibrary.folderName(entry.path))") {
                        Button { openNote.route(.canvas(entry.path)) } label: { MenuLabel("Open", icon: "ArrowRight") }
                        CanvasMenuButtons(path: entry.path) { change = $0 }
                    }
                    TrashMenuButton { change = .trash(entry.path) }
                }
                .accessibilityLabel(CanvasDocument.displayName(entry.path))
                .accessibilityValue(CanvasLibrary.folderName(entry.path))
            }
        }
        .padding(.horizontal, KoreLayout.margin)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(muted ? "Archived" : "Canvases")
    }

    private func archive(_ archived: [CanvasLibrary.Entry]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            KorePill(title: "Archived", icon: archiveOpen ? "ChevronDown" : "ChevronRight", count: archived.count) {
                Haptics.selection()
                withAnimation(.koreSnappy) { archiveOpen.toggle() }
            }
            .padding(.horizontal, KoreLayout.margin)
            .accessibilityIdentifier("canvases-archived")
            .accessibilityValue(archiveOpen ? "Open" : "Closed")
            if archiveOpen { grid(archived, muted: true) }
        }
        .padding(.top, Tokens.space4)
    }
}

/// Another name and another folder, in a board's menu: on its card and on it.
struct CanvasMenuButtons: View {
    let path: String
    let ask: (FileChange) -> Void

    var body: some View {
        Button { ask(.rename(path)) } label: { MenuLabel("Rename…", icon: "Pencil") }
        Button { ask(.move(path)) } label: { MenuLabel("Move to…", icon: "FolderMove") }
    }
}

/// One board, a card in a card: its shapes shrunk in the inner one, then its
/// name, its folder and age.
private struct CanvasEntryCard: View {
    let entry: CanvasLibrary.Entry
    let muted: Bool
    @Environment(VaultStore.self) private var store
    @State private var state: Load = .loading

    enum Load { case loading, failed, ready(CanvasLibrary.Thumbnail?) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            well
                .aspectRatio(1, contentMode: .fit)
                .opacity(muted ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(CanvasDocument.displayName(entry.path))
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: muted ? Tokens.textSecondary : Tokens.text))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(CanvasLibrary.folderName(entry.path)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(DatePrefs.recency(entry.modified)).monospacedDigit().fixedSize()
                }
                .font(.kore(.meta))
                .foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .padding(.horizontal, 6)
            .padding(.top, 10)
        }
        .padding([.horizontal, .top], Tokens.space2)
        .padding(.bottom, Tokens.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
        .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
        .task(id: entry) { await load() }
    }

    private var well: some View {
        // The card's corner less its padding, so the two run side by side.
        let shape = RoundedRectangle(cornerRadius: Tokens.radius2xl - Tokens.space2, style: .continuous)
        return ZStack {
            shape.fill(Color(token: Tokens.surfaceApp))
            switch state {
            case .ready(let thumbnail?):
                CanvasThumbnailView(thumbnail: thumbnail).padding(Tokens.space3)
            case .ready(nil):
                Text("Empty").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
            case .loading, .failed:
                EmptyView()
            }
        }
        .clipShape(shape)
        .decoration(shape.strokeBorder(Color(token: Tokens.rule), lineWidth: 1))
    }

    private func load() async {
        let url = store.vault.url(for: entry.path)
        let parsed: CanvasDocument? = await Task.detached(priority: .utility) {
            guard let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return try? CanvasDocument.parse(source)
        }.value
        state = parsed.map { .ready(CanvasLibrary.thumbnail($0)) } ?? .failed
    }
}

/// A board shrunk to its card (canvas-thumbnail.tsx): groups, arrows, then
/// cards tinted by their colour, titled where a title can be read, bars
/// where it can't.
struct CanvasThumbnailView: View {
    let thumbnail: CanvasLibrary.Thumbnail
    @Environment(\.colorScheme) private var scheme

    /// Label size as a share of the board's width.
    private static let labelShare: CGFloat = 1 / 26
    /// Below this share a title is a speck: bars instead.
    private static let minTitleShare: CGFloat = 1 / 70
    /// Average glyph width as a share of the font size.
    private static let glyphShare: CGFloat = 0.56

    var body: some View {
        Canvas { context, size in
            let box = thumbnail.viewBox
            let scale = min(size.width / box.width, size.height / box.height)
            let offset = CGPoint(x: (size.width - box.width * scale) / 2 - box.minX * scale,
                                 y: (size.height - box.height * scale) / 2 - box.minY * scale)
            func place(_ rect: CGRect) -> CGRect {
                CGRect(x: rect.minX * scale + offset.x, y: rect.minY * scale + offset.y, width: rect.width * scale, height: rect.height * scale)
            }
            func place(_ point: CGPoint) -> CGPoint {
                CGPoint(x: point.x * scale + offset.x, y: point.y * scale + offset.y)
            }
            // Titles scale with the board, never past what its typical card holds.
            let widths = thumbnail.nodes.filter { !$0.isGroup }.map(\.frame.width).sorted()
            let typical = widths.isEmpty ? box.width : widths[widths.count / 2]
            let span = max(box.width, box.height * 1.6)
            let size = min(span * Self.labelShare, typical / 9)
            let titled = size >= span * Self.minTitleShare
            let font = size * scale

            let surface = Color(token: Tokens.surface)
            let border = Color(token: Tokens.rule)
            let ink = Color(token: Tokens.text)
            let muted = Color(token: Tokens.textMuted)

            func fitted(_ label: String?, _ room: CGFloat) -> String? {
                guard let label, titled else { return nil }
                let chars = Int(room / (size * Self.glyphShare))
                guard chars >= 3 else { return nil }
                return label.count <= chars ? label : String(label.prefix(chars - 1)) + "…"
            }

            for node in thumbnail.nodes where node.isGroup {
                let rect = place(node.frame)
                let radius = min(size * 0.7, node.frame.width / 6, node.frame.height / 6) * scale
                let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
                let tint = CanvasPalette.color(node.color)
                context.fill(shape, with: .color(tint.map { $0.opacity(0.10) } ?? Color(token: Tokens.surfaceHover)))
                context.stroke(shape, with: .color(tint.map { $0.opacity(0.6) } ?? border), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                if let label = fitted(node.label, node.frame.width - size) {
                    context.draw(Text(label).font(.inter(font)).foregroundStyle(muted),
                                 at: CGPoint(x: rect.minX + size * 0.5 * scale, y: rect.minY - size * 0.4 * scale), anchor: .bottomLeading)
                }
            }
            for edge in thumbnail.edges {
                var path = Path()
                path.move(to: place(edge.start))
                path.addCurve(to: place(edge.end), control1: place(edge.c1), control2: place(edge.c2))
                context.stroke(path, with: .color(border), lineWidth: 1.5)
            }
            for node in thumbnail.nodes where !node.isGroup {
                let rect = place(node.frame)
                let radius = min(size * 0.7, node.frame.width / 6, node.frame.height / 6) * scale
                let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
                let tint = CanvasPalette.color(node.color)
                context.fill(shape, with: .color(surface))
                if let tint { context.fill(shape, with: .color(tint.opacity(scheme == .dark ? 0.18 : 0.14))) }
                context.stroke(shape, with: .color(tint.map { $0.opacity(0.6) } ?? border), lineWidth: 1)
                let pad = size * 0.7
                let label = fitted(node.label, node.frame.width - pad * 2)
                let fits = label != nil && node.frame.height > size * 2
                if let label, fits {
                    context.draw(Text(label).font(.inter(font, .semibold)).foregroundStyle(ink),
                                 at: CGPoint(x: rect.minX + pad * scale, y: rect.minY + pad * scale), anchor: .topLeading)
                    let bars = min(3, Int((node.frame.height - size * 2.6) / (size * 0.9)))
                    for index in 0..<max(0, bars) {
                        let bar = CGRect(x: node.frame.minX + pad, y: node.frame.minY + pad + size * 1.7 + CGFloat(index) * size * 0.9,
                                         width: max(0, (node.frame.width - pad * 2) * (index % 2 == 0 ? 0.85 : 0.6)), height: size * 0.32)
                        context.fill(Path(roundedRect: place(bar), cornerRadius: size * 0.16 * scale), with: .color(muted.opacity(0.35)))
                    }
                } else {
                    let bar = CGRect(x: node.frame.minX + pad, y: node.frame.midY - size * 0.2,
                                     width: max(0, (node.frame.width - pad * 2) * 0.6), height: size * 0.4)
                    context.fill(Path(roundedRect: place(bar), cornerRadius: size * 0.2 * scale), with: .color(muted.opacity(0.35)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
