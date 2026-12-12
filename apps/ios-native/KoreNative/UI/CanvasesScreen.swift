import SwiftUI

/// Tauri's Canvases page on the iPhone (canvas-index.tsx, #957): every
/// canvas in the vault as a card that draws the board itself, newest
/// first, two to a row. Boards under an `archive` folder wait behind a
/// collapsed Archived pill. Canvases are views here, so it makes none.
struct CanvasesScreen: View {
    @Environment(VaultStore.self) private var store
    @State private var entries: [CanvasLibrary.Entry]?
    @State private var archiveOpen = false

    private let columns = [GridItem(.flexible(), spacing: Tokens.space3), GridItem(.flexible(), spacing: Tokens.space3)]

    var body: some View {
        let current = entries?.filter { !$0.archived } ?? []
        let archived = entries?.filter(\.archived) ?? []
        ScrollView {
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
        .navigationTitle("Canvases")
        .navigationBarBackButtonHidden(true)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
            ToolbarItem(placement: .principal) {
                Text("Canvases")
                    .font(.inter(16, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
            }
        }
        .task(id: store.revision) {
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
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(CanvasDocument.displayName(entry.path))
                .accessibilityValue(CanvasLibrary.folderName(entry.path))
            }
        }
        .padding(.horizontal, Tokens.space4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(muted ? "Archived" : "Canvases")
    }

    private func archive(_ archived: [CanvasLibrary.Entry]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            Button {
                Haptics.selection()
                withAnimation(.snappy) { archiveOpen.toggle() }
            } label: {
                HStack(spacing: 6) {
                    KoreIcon(name: archiveOpen ? "ChevronDown" : "ChevronRight", size: 16)
                    Text("Archived")
                    Text("\(archived.count)").monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                }
                .font(.inter(15))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .padding(.horizontal, Tokens.space4)
                .frame(height: 44)
                .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .padding(.horizontal, Tokens.space4)
            .accessibilityIdentifier("canvases-archived")
            .accessibilityValue(archiveOpen ? "Open" : "Closed")
            if archiveOpen { grid(archived, muted: true) }
        }
        .padding(.top, Tokens.space4)
    }
}

/// One board: its preview in a dotted well, then its name and folder.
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
                .padding(6)
            VStack(alignment: .leading, spacing: 2) {
                Text(CanvasDocument.displayName(entry.path))
                    .font(.inter(14, .semibold))
                    .foregroundStyle(Color(token: muted ? Tokens.textSecondary : Tokens.text))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    KoreIcon(name: "Folder", size: 12)
                    Text(CanvasLibrary.folderName(entry.path)).lineLimit(1)
                }
                .font(.inter(12))
                .foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .padding(.horizontal, Tokens.space3)
            .padding(.top, Tokens.space1)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
        .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
        .task(id: entry) { await load() }
    }

    private var well: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
        return ZStack {
            shape.fill(Color(token: Tokens.surfaceApp))
            DotGround().clipShape(shape)
            switch state {
            case .ready(let thumbnail?):
                CanvasThumbnailView(thumbnail: thumbnail).padding(Tokens.space2)
            case .ready(nil):
                Text("Empty").font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted))
            case .loading, .failed:
                EmptyView()
            }
        }
        .clipShape(shape)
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

/// The canvas ground: dots every 14pt, as Tauri's well.
private struct DotGround: View {
    var body: some View {
        Canvas { context, size in
            let dot = Color(token: Tokens.rule)
            var y: CGFloat = 7
            while y < size.height {
                var x: CGFloat = 7
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x - 0.5, y: y - 0.5, width: 1, height: 1)), with: .color(dot))
                    x += 14
                }
                y += 14
            }
        }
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
