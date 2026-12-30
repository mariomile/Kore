import SwiftUI
import UIKit

/// A JSON Canvas board (Obsidian's `.canvas`): its cards, groups and arrows
/// on a board you pan and pinch. On the iPhone it is a view, as Tauri's is;
/// a note card opens its note, a link card its page, a canvas card its board.
struct CanvasScreen: View {
    private let opened: String
    /// Where the board is now, once it was renamed or moved while this is open.
    @State private var followed: String?
    /// How many moves the store had made when this opened.
    @State private var since: Int?
    @State private var change: FileChange?
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    init(path: String) { opened = path }

    private var path: String { followed ?? opened }

    var body: some View {
        CanvasContent(path: path)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle(CanvasDocument.displayName(path))
            .navigationBarBackButtonHidden(true)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
                ToolbarItem(placement: .principal) {
                    Text(CanvasDocument.displayName(path))
                        .font(.inter(16, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                }
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
            .changesFiles($change) { dismiss() }
            .onAppear {
                if since == nil { since = store.fileMoves.count }
                // Trashed from another page meanwhile.
                if follow().hasPrefix(".trash/") { dismiss() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk)) { _ in follow() }
    }

    private var menu: some View {
        Menu {
            CanvasMenuButtons(path: path) { change = $0 }
            TrashMenuButton { change = .trash(path) }
        } label: {
            KoreIcon(name: "MoreHorizontal").foregroundStyle(Color(token: Tokens.text))
        }
        .accessibilityLabel("Canvas actions")
    }

    @discardableResult private func follow() -> String {
        let now = store.place(of: opened, since: since ?? store.fileMoves.count)
        if now != path, !now.hasPrefix(".trash/") { followed = now }
        return now
    }
}

/// The board itself, of a canvas of the vault or of one outside it.
struct CanvasContent: View {
    let path: String
    var outside: OutsideFile? = nil
    /// Goes up when the file changed on disk.
    var revision = 0
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @Environment(\.openURL) private var openURL
    @State private var state: Load = .loading
    @State private var sight = CanvasSight()

    private enum Load { case loading, failed, ready(CanvasDocument) }
    private struct Reading: Equatable { let path: String, revision: Int }

    var body: some View {
        board
            .task(id: Reading(path: path, revision: revision)) { await load() }
            .onReceive(NotificationCenter.default.publisher(for: .koreFilesChangedOnDisk)) { _ in sight.turn += 1 }
    }

    @ViewBuilder private var board: some View {
        switch state {
        case .loading:
            Text("Loading canvas…").font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
        case .failed:
            Text("Couldn’t open this canvas.").font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
                .accessibilityIdentifier("canvas-error")
        case .ready(let canvas) where canvas.nodes.isEmpty:
            VStack(spacing: Tokens.space3) {
                KoreIcon(name: "BoardView", size: 28).foregroundStyle(Color(token: Tokens.textMuted))
                Text("This canvas is empty").font(.inter(17, .semibold)).foregroundStyle(Color(token: Tokens.text))
            }
        case .ready(let canvas):
            ZoomBoard(area: board(canvas), sight: sight) {
                CanvasBoardView(canvas: canvas, area: board(canvas), outside: outside, open: open)
                    .environment(store)
                    .environment(sight)
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .accessibilityIdentifier("canvas-board")
        }
    }

    /// The board's drawing area: every node, with room for group labels and arrows.
    private func board(_ canvas: CanvasDocument) -> CGRect {
        (canvas.bounds ?? .zero).insetBy(dx: -48, dy: -64)
    }

    private func load() async {
        let url = outside?.url ?? store.vault.url(for: path)
        let parsed: CanvasDocument? = await Task.detached(priority: .userInitiated) {
            guard let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return try? CanvasDocument.parse(source)
        }.value
        // Half written by the app that saves it: the board shown stays.
        if parsed == nil, case .ready = state { return }
        sight.turn += 1
        state = parsed.map(Load.ready) ?? .failed
    }

    private func open(_ node: CanvasDocument.Node) {
        switch node.kind {
        case .file(let file, let subpath):
            if let outside {
                openNote(link: subpath.map { file + "#" + $0 } ?? file, from: outside, in: store)
            } else if FileRoute.opens(file) {
                openNote.route(FileRoute.of(file))
            } else if file.lowercased().hasSuffix(".md") {
                openNote(link: subpath.map { file + "#" + $0 } ?? file, in: store)
            } else {
                FilePreview.show(store.vault.url(for: file))
            }
        case .link(let url):
            if let url = URL(string: url) { openURL(url) }
        case .text, .group:
            break
        }
    }
}

/// Pinch and pan over a SwiftUI board, opening fitted to the screen.
private struct ZoomBoard<Board: View>: UIViewRepresentable {
    let area: CGRect
    let sight: CanvasSight
    @ViewBuilder let board: () -> Board

    func makeCoordinator() -> Coordinator { Coordinator(host: UIHostingController(rootView: board()), area: area, sight: sight) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = FittingScroll()
        scroll.delegate = context.coordinator
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never
        let host = context.coordinator.host
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        host.view.frame = CGRect(origin: .zero, size: area.size)
        scroll.addSubview(host.view)
        scroll.boardSize = area.size
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.host.rootView = board()
        context.coordinator.area = area
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let host: UIHostingController<Board>
        var area: CGRect
        private let sight: CanvasSight

        init(host: UIHostingController<Board>, area: CGRect, sight: CanvasSight) {
            (self.host, self.area, self.sight) = (host, area, sight)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { host.view }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { (scrollView as? FittingScroll)?.center() }

        /// Redraws the board at the new zoom, so words stay sharp.
        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            let factor = min(scale, 3) * (scrollView.window?.screen.scale ?? 3)
            func apply(_ view: UIView) {
                view.contentScaleFactor = factor
                view.layer.contentsScale = factor
                view.subviews.forEach(apply)
            }
            if let view { apply(view) }
            rest(scrollView)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { rest(scrollView) }
        func scrollViewDidScrollToTop(_ scrollView: UIScrollView) { rest(scrollView) }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
            if !willDecelerate { rest(scrollView) }
        }

        private func rest(_ scroll: UIScrollView) {
            let zoom = scroll.zoomScale, shown = scroll.bounds
            sight.rest(on: CGRect(x: shown.minX / zoom + area.minX, y: shown.minY / zoom + area.minY,
                                  width: shown.width / zoom, height: shown.height / zoom), zoom: zoom)
        }
    }
}

/// Fits the board on first layout, then keeps it centred while smaller than the screen.
private final class FittingScroll: UIScrollView {
    var boardSize: CGSize = .zero
    private var fitted = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !fitted, bounds.width > 0, bounds.height > 0, boardSize.width > 0 else { return }
        fitted = true
        let fit = min(bounds.width / boardSize.width, (bounds.height - adjustedContentInset.top) / boardSize.height)
        minimumZoomScale = min(fit, 1) * 0.5
        maximumZoomScale = max(3, fit)
        // A small board opens at its own size; a big one fits, but never so
        // small its words can't be read: then it opens at its top left.
        zoomScale = min(1, max(fit, 0.35))
        center()
        if zoomScale > fit { contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top) }
    }

    func center() {
        let width = boardSize.width * zoomScale, height = boardSize.height * zoomScale
        let top = safeAreaInsets.top
        contentInset = UIEdgeInsets(top: max(top, (bounds.height - height) / 2), left: max(0, (bounds.width - width) / 2),
                                    bottom: max(0, (bounds.height - height) / 2), right: max(0, (bounds.width - width) / 2))
    }
}

/// The board at 1:1, in canvas coordinates less `origin`.
private struct CanvasBoardView: View {
    let canvas: CanvasDocument
    let area: CGRect
    let outside: OutsideFile?
    let open: (CanvasDocument.Node) -> Void
    private var origin: CGPoint { area.origin }

    var body: some View {
        let layouts = canvas.edgeLayouts
        ZStack(alignment: .topLeading) {
            ForEach(canvas.nodes.filter(\.isGroup)) { group in
                GroupFrame(node: group).offset(place(group.frame.origin))
            }
            ForEach(layouts) { layout in
                let color = CanvasPalette.color(layout.edge.color) ?? Color(token: Tokens.textMuted)
                Path { path in
                    path.move(to: local(layout.start))
                    path.addCurve(to: local(layout.end), control1: local(layout.c1), control2: local(layout.c2))
                }
                .stroke(color, lineWidth: 2)
                Path { path in
                    if layout.edge.fromArrow { path.addLines(CanvasDocument.arrow(at: layout.start, layout.fromSide).map(local)); path.closeSubpath() }
                    if layout.edge.toArrow { path.addLines(CanvasDocument.arrow(at: layout.end, layout.toSide).map(local)); path.closeSubpath() }
                }
                .fill(color)
            }
            .frame(width: area.width, height: area.height)
            .allowsHitTesting(false)
            ForEach(layouts.filter { $0.edge.label != nil }) { layout in
                Text(layout.edge.label ?? "")
                    .font(.inter(12))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(token: Tokens.surfaceHover)).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(token: Tokens.surface))))
                    .fixedSize()
                    .position(local(layout.middle))
            }
            ForEach(canvas.nodes.filter { !$0.isGroup }) { node in
                CanvasCard(node: node, outside: outside, open: open).offset(place(node.frame.origin))
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }

    private func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - origin.x, y: point.y - origin.y) }
    private func place(_ point: CGPoint) -> CGSize { CGSize(width: point.x - origin.x, height: point.y - origin.y) }
}

/// JSON Canvas colours: presets `"1"`–`"6"` (Tauri's canvas-colors.ts hues,
/// fixed mid-range so they read on both themes) or a hex colour.
enum CanvasPalette {
    static func color(_ value: String?) -> Color? {
        guard let value = value?.trimmingCharacters(in: .whitespaces) else { return nil }
        let presets: [String: UInt32] = ["1": 0xEF4444, "2": 0xF97316, "3": 0xEAB308, "4": 0x22C55E, "5": 0x06B6D4, "6": 0xA855F7]
        if let preset = presets[value] { return rgb(preset) }
        guard value.range(of: #"^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$"#, options: .regularExpression) != nil else { return nil }
        var hex = String(value.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        return UInt32(hex, radix: 16).map(rgb)
    }

    /// A card's or group's edge, a hairline: the colour is in its wash, the
    /// edge only says where it ends.
    static func edge(_ tint: Color?) -> Color { tint?.opacity(0.55) ?? Color(token: Tokens.rule) }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

private struct GroupFrame: View {
    let node: CanvasDocument.Node

    var body: some View {
        let tint = CanvasPalette.color(node.color)
        RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous)
            .fill(tint.map { $0.opacity(0.06) } ?? Color(token: Tokens.surface).opacity(0.4))
            .decoration(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).strokeBorder(CanvasPalette.edge(tint), lineWidth: 1))
            .frame(width: node.frame.width, height: node.frame.height)
            .overlay(alignment: .topLeading) {
                if case .group(let label?) = node.kind {
                    Text(label).font(.inter(18, .medium)).foregroundStyle(Color(token: Tokens.textSecondary))
                        .fixedSize().offset(y: -30)
                }
            }
    }
}

private struct CanvasCard: View {
    let node: CanvasDocument.Node
    /// The canvas, when it is outside the vault: its cards show the files
    /// beside it, never the vault's.
    let outside: OutsideFile?
    let open: (CanvasDocument.Node) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        let tint = CanvasPalette.color(node.color)
        let shape = RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
        Group {
            switch node.kind {
            case .text(let text): textCard(text)
            case .file(let file, let subpath): fileCard(file, subpath: subpath)
            case .link(let url): linkCard(url)
            case .group: EmptyView()
            }
        }
        .frame(width: node.frame.width, height: node.frame.height, alignment: .topLeading)
        .background(shape.fill(Color(token: Tokens.surface)).decoration(shape.fill(tint?.opacity(0.08) ?? .clear)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(CanvasPalette.edge(tint), lineWidth: 1).allowsHitTesting(false))
        .contentShape(shape)
    }

    private func textCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                Self.line(line)
            }
        }
        .textRenderer(ChipRenderer())
        .padding(.horizontal, Tokens.space4).padding(.vertical, Tokens.space3)
    }

    /// One line of a text card: headings, bullets and inline Markdown.
    @ViewBuilder private static func line(_ raw: String) -> some View {
        // A quote or a callout reads as its words, not as its marks.
        let trimmed = raw.replacingOccurrences(of: #"^\s*(?:>\s?)+(?:\[![\w-]+\][+-]?\s*)?"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            Color.clear.frame(height: 6)
        } else if let level = trimmed.firstIndex(where: { $0 != "#" }).map({ trimmed.distance(from: trimmed.startIndex, to: $0) }),
                  (1...6).contains(level), trimmed.dropFirst(level).first == " " {
            inline(String(trimmed.dropFirst(level + 1))).font(.inter(level == 1 ? 20 : level == 2 ? 17 : 15, .semibold))
                .foregroundStyle(Color(token: Tokens.text))
        } else if let (done, rest) = task(trimmed) {
            // A task as Tauri's canvas card draws it: a box, not `[ ]`.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                KoreIcon(name: done ? "CheckCircle" : "Circle", size: 14)
                    .foregroundStyle(Color(token: done ? Tokens.accent : Tokens.textMuted))
                    .onFirstTextLine(capHeight: Tokens.inter(14).capHeight)
                inline(rest).strikethrough(done)
                    .foregroundStyle(Color(token: done ? Tokens.textMuted : Tokens.text))
            }
            .font(.inter(14))
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(Color(token: Tokens.textMuted))
                inline(String(trimmed.dropFirst(2)))
            }
            .font(.inter(14)).foregroundStyle(Color(token: Tokens.text))
        } else {
            inline(trimmed).font(.inter(14)).foregroundStyle(Color(token: Tokens.text))
        }
    }

    /// `- [ ] x`, `* [x] x` or a bare `[ ] x`: whether it is done, and its words.
    private static func task(_ line: String) -> (Bool, String)? {
        var rest = Substring(line)
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") { rest = rest.dropFirst(2) }
        guard let box = rest.range(of: #"^\#(TaskMarks.box) "#, options: .regularExpression) else { return nil }
        return (TaskMarks.closed(in: rest[box]), String(rest[box.upperBound...]))
    }

    /// Inline Markdown; a line with a `#tag` draws its tags as pills, as
    /// the note cards do.
    private static func inline(_ raw: String) -> Text {
        // A link reads as its alias, or its note's name.
        let text = raw.replacingOccurrences(of: #"\[\[(?:[^\]|]*\|)?([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
        if let tag = try? NSRegularExpression(pattern: #"(?<![\w#/])#[\p{L}\p{N}_/-]+"#),
           case let ns = text as NSString, case let matches = tag.matches(in: text, range: NSRange(location: 0, length: ns.length)), !matches.isEmpty {
            var result = Text(verbatim: "")
            var at = 0
            for match in matches {
                result = Text("\(result)\(Text(verbatim: ns.substring(with: NSRange(location: at, length: match.range.location - at))))\(MetaText.chip(icon: nil, label: ns.substring(with: match.range), tone: .accent, size: 14))")
                at = NSMaxRange(match.range)
            }
            return Text("\(result)\(Text(verbatim: ns.substring(from: at)))")
        }
        var parsed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        for run in parsed.runs where run.link != nil { parsed[run.range].underlineStyle = Text.LineStyle.koreLink }
        return Text(parsed)
    }

    @ViewBuilder private func fileCard(_ file: String, subpath: String?) -> some View {
        if file.lowercased().hasSuffix(".md") {
            noteCard(file, subpath: subpath)
        } else if VaultFile.Kind(extension: (file as NSString).pathExtension) == .image {
            CanvasPhoto(url: url(of: file), frame: node.frame, open: { open(node) }) { fileRow(file) }
                .id(file)
        } else {
            fileRow(file)
        }
    }

    private func fileRow(_ file: String) -> some View {
        Button { open(node) } label: {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: CanvasDocument.isCanvas(file) ? "BoardView" : FileRoute.isBase(file) ? "TableView" : "Paperclip", size: 16)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                VStack(alignment: .leading, spacing: 2) {
                    Text(FileRoute.opens(file) ? CanvasDocument.displayName(file) : (file as NSString).lastPathComponent)
                        .font(.inter(14, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Text(CanvasDocument.isCanvas(file) ? "Canvas" : FileRoute.isBase(file) ? "Base" : file).font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                }
            }
            .padding(.horizontal, Tokens.space4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(RowPressStyle())
    }

    private func noteCard(_ file: String, subpath: String?) -> some View {
        let note = outside == nil ? store.resolve(file) : nil
        let text = excerpt(file)
        let title = note?.displayTitle ?? ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        return Button { open(node) } label: {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(spacing: 6) {
                    KoreIcon(name: "Note", size: 14).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(subpath.map { "\(title) › \($0)" } ?? title)
                        .font(.inter(14, .semibold)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                }
                if outside == nil ? note == nil : text == nil {
                    Text(outside == nil ? "This note isn’t in the vault." : "Kore can’t read this note from here.").font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                } else {
                    NoteLines(markdown: text ?? "", title: note?.title ?? title, size: 13, bullets: true, limit: 40)
                }
            }
            .padding(.horizontal, Tokens.space4).padding(.vertical, Tokens.space3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel("Open \(title)")
    }

    /// The start of the note's body, without its frontmatter.
    private func excerpt(_ file: String) -> String? {
        guard let text = try? (outside == nil ? store.vault.read(file) : outside?.linked(file)?.text()) else { return nil }
        return String(NoteText.splitFrontmatter(text).1.prefix(1500))
    }

    private func url(of file: String) -> URL {
        outside.map { $0.folder.appendingPathComponent(file) } ?? store.vault.url(for: file)
    }

    private func linkCard(_ url: String) -> some View {
        Button { open(node) } label: {
            VStack(alignment: .leading, spacing: Tokens.space1) {
                HStack(spacing: 6) {
                    KoreIcon(name: "Globe", size: 14).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(URL(string: url)?.host() ?? url).font(.inter(14, .semibold)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                }
                Text(url).font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
            }
            .padding(.horizontal, Tokens.space4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(RowPressStyle())
    }
}
