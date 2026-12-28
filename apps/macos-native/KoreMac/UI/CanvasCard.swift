import SwiftUI

/// One node (canvas-card.tsx): a group's outline and name, a text card's
/// Markdown in its shape, a note's title and first lines, a link's host.
struct CanvasCardView: View, Equatable {
    let node: CanvasDocument.Node
    let editing: Bool
    /// The board's file outside the vault: its cards name the files beside it.
    let outside: OutsideFile?
    /// Ends editing: the new text, or nil when it is unchanged.
    let commit: (String?) -> Void
    /// Hands the keys back to the board, once Esc or Return ended it.
    let resume: () -> Void
    @Environment(VaultStore.self) private var store
    @State private var noteText: String?

    nonisolated static func == (a: Self, b: Self) -> Bool { a.node == b.node && a.editing == b.editing }

    var body: some View {
        shaped
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("canvas.node.\(node.id)")
    }

    @ViewBuilder private var shaped: some View {
        let tint = CanvasColors.color(node.color)
        // A hairline: the colour is in the card's wash, its edge only says where it ends.
        let line = tint?.opacity(0.55) ?? MacTokens.borderStrong
        switch node.kind {
        case .group(let label):
            RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous)
                .fill((tint ?? MacTokens.surface).opacity(tint == nil ? 0.4 : 0.06))
                .overlay(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous).strokeBorder(line, lineWidth: 1).allowsHitTesting(false))
                .overlay(alignment: .topLeading) { groupName(label).offset(y: -30) }
        case .text where node.shape != nil:
            // A flowchart shape: its outline drawn and tinted, the text centred inside it.
            let outline = CanvasShapeOutline(shape: node.shape)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(outline.fill(MacTokens.surface).decoration(outline.fill((tint ?? .clear).opacity(0.08))))
                .overlay(outline.stroke(line, style: StrokeStyle(lineWidth: 1, lineJoin: .round)).allowsHitTesting(false))
                .contentShape(outline)
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        default:
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                    .fill(MacTokens.surface)
                    .decoration(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill((tint ?? .clear).opacity(0.08))))
                .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(line, lineWidth: 1).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        }
    }

    @ViewBuilder private var content: some View {
        switch node.kind {
        case .text(let text):
            if editing {
                CanvasTextEntry(text: text, commit: commit, resume: resume) { draft, end, leave in
                    CardTextArea(text: draft, end: end, leave: leave)
                        .overlay(alignment: .topLeading) {
                            if draft.wrappedValue.isEmpty {
                                Text("Write in Markdown").font(MacTokens.row).foregroundStyle(MacTokens.textMuted).allowsHitTesting(false)
                            }
                        }
                }
                .padding(.horizontal, MacTokens.space4)
                .padding(.vertical, MacTokens.space3)
            } else {
                GeometryReader { geo in
                    // Not selectable: a press on the words selects or drags the card.
                    MacMarkdownText(markdown: text, size: MacTokens.textSm, selectable: false)
                        .multilineTextAlignment(node.shape == nil ? .leading : .center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: node.shape == nil ? .topLeading : .center)
                        .clipped()
                        .padding(CanvasShapeOutline.inset(node.shape, geo.size))
                }
            }
        case .file(let file, _):
            if file.lowercased().hasSuffix(".md") {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    HStack(spacing: 6) {
                        KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textSecondary)
                        Text(NoteNaming.stem(file))
                            .font(MacTokens.font(MacTokens.textXs, .semibold))
                            .foregroundStyle(MacTokens.text)
                            .lineLimit(1)
                    }
                    if let noteText {
                        // The note as it reads, dates and links included; a press on it is the card's.
                        MacMarkdownText(markdown: noteText, size: MacTokens.text2xs, ink: MacTokens.textSecondary, selectable: false)
                            .fixedSize(horizontal: false, vertical: true)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, MacTokens.space4)
                .padding(.vertical, MacTokens.space3)
                .task(id: file) {
                    let vault = store.vault
                    noteText = await Task.detached { [outside] in
                        let text = if let outside { try? outside.linked(file)?.text() } else { try? vault.read(file) }
                        return text.map { Self.preview($0, of: file) }
                    }.value
                }
            } else {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "Paperclip", size: 16).foregroundStyle(MacTokens.textMuted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CanvasDocument.isCanvas(file) ? CanvasDocument.displayName(file) : (file as NSString).lastPathComponent)
                            .font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                        Text(CanvasDocument.isCanvas(file) ? "Canvas" : file).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                    }
                }
                .padding(.horizontal, MacTokens.space4)
                .frame(maxHeight: .infinity)
            }
        case .link(let url):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    KoreIcon(name: "Globe", size: 14).foregroundStyle(MacTokens.textSecondary)
                    Text(URL(string: url)?.host() ?? url).font(MacTokens.font(MacTokens.textXs, .semibold)).foregroundStyle(MacTokens.text).lineLimit(1)
                }
                Text(url).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            .padding(.horizontal, MacTokens.space4)
            .frame(maxHeight: .infinity)
        case .group:
            EmptyView()
        }
    }

    /// A note's first lines, without its title. Its headings read as bold
    /// lines: a card is too small for a heading's size.
    nonisolated static func preview(_ text: String, of path: String) -> String {
        var inCode = false
        return NotePreview.previewBody(text, title: NoteNaming.stem(path))
            .split(separator: "\n", omittingEmptySubsequences: false).prefix(20)
            .map { line in
                if line.hasPrefix("```") { inCode.toggle() }
                guard !inCode, let heading = line.firstMatch(of: /^(\s*(?:(?:[-*+]|\d+\.) (?:\[.\] )?)?)#{1,6}\s+(.+)$/) else { return String(line) }
                return "\(heading.1)**\(heading.2.replacing("**", with: ""))**"
            }
            .joined(separator: "\n")
    }

    /// A group's name over its top-left corner; a text field while it is edited.
    @ViewBuilder private func groupName(_ label: String?) -> some View {
        if editing {
            CanvasTextEntry(text: label ?? "", commit: commit, resume: resume) { draft, end, leave in
                KeyField(text: draft, placeholder: "Group", size: MacTokens.textLg, accessibilityLabel: "Group name",
                         submit: end, cancel: end, leave: leave)
            }
            .frame(width: 240, height: 24)
            .padding(.horizontal, MacTokens.space2)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surface))
        } else if let label {
            Text(label)
                .font(MacTokens.font(MacTokens.textLg, .medium))
                .foregroundStyle(MacTokens.textSecondary)
                .fixedSize()
        }
    }
}

/// A card's text or a group's name, open for typing. Esc, Return, leaving
/// the field and closing it all keep what was typed, as Tauri's do; only the
/// first of them counts.
private struct CanvasTextEntry<Field: View>: View {
    let text: String
    let commit: (String?) -> Void
    let resume: () -> Void
    @ViewBuilder let field: (_ draft: Binding<String>, _ end: @escaping () -> Void, _ leave: @escaping () -> Void) -> Field
    @State private var draft: String
    @State private var done = false

    init(text: String, commit: @escaping (String?) -> Void, resume: @escaping () -> Void,
         @ViewBuilder field: @escaping (Binding<String>, @escaping () -> Void, @escaping () -> Void) -> Field) {
        self.text = text
        self.commit = commit
        self.resume = resume
        self.field = field
        _draft = State(initialValue: text)
    }

    var body: some View {
        field($draft, { finish(); resume() }, finish)
            .onDisappear(perform: finish)
    }

    private func finish() {
        guard !done else { return }
        done = true
        commit(draft == text ? nil : draft)
    }
}

/// A text card's Markdown, typed in place. AppKit's own text view, because a
/// SwiftUI focus set on appear is dropped inside kept pages (see `KeyField`):
/// without the keys here, Delete would go to the board and remove the card.
private struct CardTextArea: NSViewRepresentable {
    @Binding var text: String
    /// Esc or ⌘↩.
    let end: () -> Void
    let leave: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = Area(frame: .zero)
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.font = MacTokens.inter((MacTokens.textXs * MacAppearance.uiScale).rounded(.toNearestOrAwayFromZero))
        view.textColor = MacTokens.ns(.text)
        view.insertionPointColor = MacTokens.ns(.accent)
        view.string = text
        view.delegate = context.coordinator
        view.setAccessibilityLabel("Card text")
        view.setAccessibilityIdentifier("canvas.textEditor")
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.parent = self }

    final class Area: NSTextView {
        private var asked = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !asked, let window else { return }
            asked = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                window.makeFirstResponder(self)
            }
        }

        override func keyDown(with event: NSEvent) {
            if event.modifierFlags.contains(.command), event.specialKey == .carriageReturn || event.specialKey == .enter {
                (delegate as? Coordinator)?.parent.end()
            } else {
                super.keyDown(with: event)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CardTextArea
        private let typing = UndoManager()

        init(_ parent: CardTextArea) { self.parent = parent }

        /// The card's typing is undone here, not in the window with the notes' (`EditorHistory`).
        func undoManager(for view: NSTextView) -> UndoManager? { typing }

        func textDidChange(_ note: Notification) {
            if let view = note.object as? NSTextView { parent.text = view.string }
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            parent.end()
            return true
        }

        func textDidEndEditing(_ note: Notification) { parent.leave() }
    }
}

/// A text card's outline (canvas-card.tsx ShapeOutline): the rounded
/// rectangle, pill and circle as round boxes, diamond and parallelogram as polygons.
struct CanvasShapeOutline: Shape {
    let shape: CanvasDocument.Shape?
    var corner: CGFloat = MacTokens.radiusXl

    static func name(_ shape: CanvasDocument.Shape?) -> String {
        shape.map { $0.rawValue.prefix(1).uppercased() + $0.rawValue.dropFirst() } ?? "Rectangle"
    }

    func path(in rect: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x / 100, y: rect.minY + rect.height * y / 100) }
        switch shape {
        case nil: return Path(roundedRect: rect, cornerRadius: corner, style: .continuous)
        case .pill, .circle: return Capsule(style: .continuous).path(in: rect)
        case .diamond: return Path { $0.addLines([at(50, 1), at(99, 50), at(50, 99), at(1, 50)]); $0.closeSubpath() }
        case .parallelogram: return Path { $0.addLines([at(16, 1), at(99, 1), at(84, 99), at(1, 99)]); $0.closeSubpath() }
        }
    }

    /// The inset that keeps a shaped card's text inside its outline (SHAPE_CONTENT_CLASS).
    static func inset(_ shape: CanvasDocument.Shape?, _ size: CGSize) -> EdgeInsets {
        switch shape {
        case nil: EdgeInsets(top: MacTokens.space3, leading: MacTokens.space4, bottom: MacTokens.space3, trailing: MacTokens.space4)
        case .pill: EdgeInsets(top: MacTokens.space3, leading: MacTokens.space8, bottom: MacTokens.space3, trailing: MacTokens.space8)
        case .circle: EdgeInsets(top: size.height * 0.16, leading: size.width * 0.16, bottom: size.height * 0.16, trailing: size.width * 0.16)
        case .diamond: EdgeInsets(top: size.height * 0.22, leading: size.width * 0.24, bottom: size.height * 0.22, trailing: size.width * 0.24)
        case .parallelogram: EdgeInsets(top: MacTokens.space3, leading: size.width * 0.18, bottom: MacTokens.space3, trailing: size.width * 0.18)
        }
    }
}
