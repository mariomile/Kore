import SwiftUI

/// One node (canvas-card.tsx): a group's outline and name, a text card's
/// Markdown in its shape, a note's title and first lines, a link's host.
struct CanvasCardView: View {
    let node: CanvasDocument.Node
    let editing: Bool
    let commit: (String?) -> Void
    @Environment(VaultStore.self) private var store
    @State private var draft = ""
    @State private var noteText: String?

    var body: some View {
        shaped
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("canvas.node.\(node.id)")
    }

    @ViewBuilder private var shaped: some View {
        let tint = CanvasColors.color(node.color)
        switch node.kind {
        case .group(let label):
            RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill((tint ?? MacTokens.surface).opacity(tint == nil ? 0.4 : 0.06))
                .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(tint ?? MacTokens.border, lineWidth: 2).allowsHitTesting(false))
                .overlay(alignment: .topLeading) { groupName(label).offset(y: -30) }
        case .text where node.shape != nil:
            // A flowchart shape: its outline drawn and tinted, the text centred inside it.
            let outline = CanvasShapeOutline(shape: node.shape)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(outline.fill(MacTokens.surface).overlay(outline.fill((tint ?? .clear).opacity(0.08))))
                .overlay(outline.stroke(tint ?? MacTokens.border, style: StrokeStyle(lineWidth: 2, lineJoin: .round)).allowsHitTesting(false))
                .contentShape(outline)
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        default:
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(MacTokens.surface)
                    .overlay(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill((tint ?? .clear).opacity(0.08))))
                .clipShape(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).strokeBorder(tint ?? MacTokens.border, lineWidth: 2).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        }
    }

    @ViewBuilder private var content: some View {
        switch node.kind {
        case .text(let text):
            if editing {
                TextEditor(text: $draft)
                    .accessibilityIdentifier("canvas.textEditor")
                    .accessibilityLabel("Card text")
                    .font(MacTokens.row)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .overlay(alignment: .topLeading) {
                        if draft.isEmpty {
                            Text("Write in Markdown").font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                                .padding(.horizontal, MacTokens.space4).padding(.vertical, 10).allowsHitTesting(false)
                        }
                    }
                    .onAppear { draft = text }
                    .onSubmit { commit(draft == text ? nil : draft) }
                    .onKeyPress(.escape) { commit(draft == text ? nil : draft); return .handled }
                    .onDisappear { if draft != text { commit(draft) } }
            } else {
                GeometryReader { geo in
                    MacMarkdownText(markdown: text)
                        .multilineTextAlignment(node.shape == nil ? .leading : .center)
                        .padding(CanvasShapeOutline.inset(node.shape, geo.size))
                        .frame(width: geo.size.width, height: geo.size.height, alignment: node.shape == nil ? .topLeading : .center)
                }
            }
        case .file(let file, _):
            if file.lowercased().hasSuffix(".md") {
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    HStack(spacing: 6) {
                        KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textMuted)
                        Text(((file as NSString).lastPathComponent as NSString).deletingPathExtension)
                            .font(MacTokens.row)
                            .foregroundStyle(MacTokens.text)
                            .lineLimit(1)
                    }
                    if let noteText {
                        Text(noteText)
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textSecondary)
                            .lineSpacing(3)
                    }
                }
                .padding(.horizontal, MacTokens.space4)
                .padding(.vertical, MacTokens.space3)
                .task(id: file) {
                    let lines = (try? store.vault.read(file)).map { NotePreview.readable($0, title: (((file as NSString).lastPathComponent) as NSString).deletingPathExtension) } ?? []
                    noteText = lines.prefix(8).joined(separator: "\n")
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
                    KoreIcon(name: "Link", size: 14).foregroundStyle(MacTokens.textMuted)
                    Text(URL(string: url)?.host() ?? url).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                }
                Text(url).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            .padding(.horizontal, MacTokens.space4)
            .frame(maxHeight: .infinity)
        case .group:
            EmptyView()
        }
    }

    /// A group's name over its top-left corner; a text field while it is edited.
    @ViewBuilder private func groupName(_ label: String?) -> some View {
        if editing {
            GroupNameField(name: label ?? "", commit: commit)
        } else if let label {
            Text(label)
                .font(MacTokens.font(MacTokens.textLg, .medium))
                .foregroundStyle(MacTokens.textSecondary)
                .fixedSize()
        }
    }
}

/// The group's name, open for typing (an AppKit field: a SwiftUI focus set on
/// appear is dropped inside kept pages). Return or leaving keeps it, Esc puts it back.
private struct GroupNameField: View {
    let name: String
    let commit: (String?) -> Void
    @State private var draft: String
    /// Return, Esc and leaving the field each end it; only the first counts.
    @State private var done = false

    init(name: String, commit: @escaping (String?) -> Void) {
        self.name = name
        self.commit = commit
        _draft = State(initialValue: name)
    }

    var body: some View {
        KeyField(text: $draft, placeholder: "Group", size: MacTokens.textLg, accessibilityLabel: "Group name",
                 submit: { finish(keep: true) }, cancel: { finish(keep: false) }, leave: { finish(keep: true) })
            .frame(width: 280, height: 24)
            .padding(.horizontal, MacTokens.space2)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surface))
    }

    private func finish(keep: Bool) {
        guard !done else { return }
        done = true
        commit(keep && draft != name ? draft : nil)
    }
}

/// A text card's outline (canvas-card.tsx ShapeOutline): the rounded
/// rectangle, pill and circle as round boxes, diamond and parallelogram as polygons.
struct CanvasShapeOutline: Shape {
    let shape: CanvasDocument.Shape?
    var corner: CGFloat = MacTokens.radius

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
