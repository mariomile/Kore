import SwiftUI

// MARK: Canvases

/// Every board in the vault (canvas/canvas-index.tsx): a card per `.canvas`
/// file, its shapes shrunk in a frame of its own, newest first; boards under
/// an `archive` folder wait in a collapsed Archived section.
struct CanvasesPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var entries: [CanvasLibrary.Entry]?
    @State private var showsArchived = false
    @Environment(\.pageVisibility) private var visibility

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: MacTokens.space4, alignment: .top)]

    var body: some View {
        let current = entries?.filter { !$0.archived } ?? [], archived = entries?.filter(\.archived) ?? []
        VStack(spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                PageTitle("Canvases", count: current.isEmpty ? nil : current.count.formatted())
                Spacer(minLength: 0)
                StripButton(icon: "Plus", help: "New canvas", action: create)
                    .accessibilityIdentifier("canvas.new")
            }
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, visibility.split ? MacTokens.space6 : PaneCorner.room(for: .canvases))
            .frame(height: MacTokens.pageBar)
            PageScroll {
                VStack(alignment: .leading, spacing: MacTokens.space4) {
                    if entries?.isEmpty == true {
                        EmptyState(icon: "Layers", title: "No canvases yet", detail: "A board for notes, text and arrows.", action: ("New canvas", create))
                            .frame(maxWidth: .infinity, minHeight: 360)
                    }
                    grid(current)
                    if !archived.isEmpty {
                        Button { withAnimation(MacTokens.snappy) { showsArchived.toggle() } } label: {
                            HStack(spacing: 6) {
                                KoreIcon(name: showsArchived ? "ChevronDown" : "ChevronRight", size: 14)
                                Text("Archived \(archived.count)").font(MacTokens.row)
                            }
                            .foregroundStyle(MacTokens.textSecondary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.korePlain)
                        .padding(.top, MacTokens.space4)
                        if showsArchived { grid(archived) }
                    }
                }
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .padding(.top, MacTokens.space1)
                .padding(.bottom, MacTokens.space6)
            }
        }
        .task(id: store.revision) {
            let vault = store.vault
            entries = await Task.detached { CanvasLibrary.entries(vault.files()) }.value
        }
    }

    private func grid(_ boards: [CanvasLibrary.Entry]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: MacTokens.space4) {
            ForEach(boards) { CanvasTile(entry: $0) }
        }
    }

    private func create() {
        if let path = Self.create(in: store) { session.go(.canvas(path)) }
    }

    /// A blank board, `Untitled canvas.canvas` (then 2, 3…) at the vault's
    /// root; its path, or nil when the write fails.
    static func create(in store: VaultStore) -> String? {
        let fm = FileManager.default
        var name = "Untitled canvas", n = 1
        while fm.fileExists(atPath: store.vault.url(for: name + ".canvas").path) { n += 1; name = "Untitled canvas \(n)" }
        let path = name + ".canvas"
        guard (try? Data(#"{"nodes":[],"edges":[]}"#.utf8).write(to: store.vault.url(for: path), options: .atomic)) != nil else { return nil }
        Vault.wrote(store.vault.url(for: path))
        return path
    }
}

/// One board, a card in a card: its shapes shrunk in the inner one, then its
/// name, its folder and age.
private struct CanvasTile: View {
    let entry: CanvasLibrary.Entry
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var thumbnail: CanvasLibrary.Thumbnail?
    @State private var loaded = false
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button { session.go(.canvas(entry.path)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                let frame = RoundedRectangle(cornerRadius: max(0, MacTokens.radius2xl - 6), style: .continuous)
                frame
                    .fill(MacTokens.surface)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        if let thumbnail {
                            CanvasThumbnail(thumbnail: thumbnail).padding(MacTokens.space3)
                        } else if loaded {
                            Text("Empty").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                        }
                    }
                    .clipShape(frame)
                    .decoration(frame.strokeBorder(MacTokens.borderStrong, lineWidth: 1))
                VStack(alignment: .leading, spacing: 1) {
                    Text(CanvasDocument.displayName(entry.path))
                        .font(MacTokens.font(MacTokens.textXs, .medium))
                        .foregroundStyle(MacTokens.text)
                    HStack(spacing: 6) {
                        Text(CanvasLibrary.folderName(entry.path))
                        Spacer(minLength: MacTokens.space2)
                        Text(RelativeDay.recency(entry.modified)).monospacedDigit().fixedSize()
                    }
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textSecondary)
                }
                .lineLimit(1)
                .padding(.horizontal, MacTokens.space2)
                .padding(.top, 10)
            }
            .padding([.horizontal, .top], 6)
            .padding(.bottom, 10)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous)
                .fill(hovering ? scheme.sunkenHover : scheme.sunken))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .task(id: entry.modified) {
            let url = store.vault.url(for: entry.path)
            thumbnail = await Task.detached { CanvasLibrary.thumbnail(at: url) }.value
            loaded = true
        }
    }
}

/// A board's shapes fitted into the card: groups as outlines, cards as tinted blocks, edges as lines.
struct CanvasThumbnail: View {
    let thumbnail: CanvasLibrary.Thumbnail

    var body: some View {
        Canvas { context, size in
            let box = thumbnail.viewBox
            let scale = min(size.width / box.width, size.height / box.height)
            let dx = (size.width - box.width * scale) / 2 - box.minX * scale
            let dy = (size.height - box.height * scale) / 2 - box.minY * scale
            func map(_ r: CGRect) -> CGRect { CGRect(x: r.minX * scale + dx, y: r.minY * scale + dy, width: r.width * scale, height: r.height * scale) }
            func map(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + dx, y: p.y * scale + dy) }
            for edge in thumbnail.edges {
                var path = Path()
                path.move(to: map(edge.start))
                path.addCurve(to: map(edge.end), control1: map(edge.c1), control2: map(edge.c2))
                context.stroke(path, with: .color(MacTokens.textMuted.opacity(0.6)), lineWidth: 1)
            }
            for node in thumbnail.nodes {
                let rect = map(node.frame)
                let shape = Path(roundedRect: rect, cornerRadius: max(1.5, 8 * scale))
                let tint = CanvasColors.color(node.color)
                if node.isGroup {
                    context.stroke(shape, with: .color(tint ?? MacTokens.textMuted.opacity(0.5)), lineWidth: 1)
                } else {
                    context.fill(shape, with: .color(tint.map { $0.opacity(0.25) } ?? MacTokens.surface))
                    context.stroke(shape, with: .color(tint ?? MacTokens.border), lineWidth: 1)
                }
            }
        }
    }
}

/// JSON Canvas colours (canvas-colors.ts): presets 1–6, or a hex.
enum CanvasColors {
    static let presets: [String: UInt32] = ["1": 0xEF4444, "2": 0xF97316, "3": 0xEAB308, "4": 0x22C55E, "5": 0x06B6D4, "6": 0xA855F7]
    /// The presets in menu order (CANVAS_COLOR_PRESETS).
    static let presetKeys: [String] = ["1", "2", "3", "4", "5", "6"]

    static func color(_ value: String?) -> Color? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        var hex: UInt32
        if let preset = presets[value] {
            hex = preset
        } else {
            guard value.hasPrefix("#"), let parsed = UInt32(value.dropFirst().prefix(6), radix: 16), value.count >= 7 else { return nil }
            hex = parsed
        }
        return Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
