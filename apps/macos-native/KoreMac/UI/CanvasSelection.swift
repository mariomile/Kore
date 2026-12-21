import AppKit
import SwiftUI

/// Where the board sits in its pane: canvas units to pane points and back.
/// The board is drawn at `point * zoom + offset`.
struct CanvasViewport: Equatable {
    var zoom: CGFloat
    var offset: CGSize

    func screen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * zoom + offset.width, y: point.y * zoom + offset.height)
    }

    func screen(_ rect: CGRect) -> CGRect {
        CGRect(origin: screen(rect.origin), size: CGSize(width: rect.width * zoom, height: rect.height * zoom))
    }

    func canvas(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - offset.width) / zoom, y: (point.y - offset.height) / zoom)
    }
}

/// The pane's coordinate space, where the selection's handles report their drags.
let canvasPaneSpace = "canvas.pane"

/// The selected node's outline, resize handle (bottom right), connector dots
/// (one per side: pull one onto another card to draw an arrow) and menu
/// (canvas-selection.tsx CanvasNodeSelection), drawn at screen size over the board.
struct CanvasNodeSelection: View {
    let node: CanvasDocument.Node
    let viewport: CanvasViewport
    /// The resize so far, in pane points; nil when the drag ends.
    let resize: (CGSize?) -> Void
    /// The arrow's loose end in pane points while it is pulled; `ended` on release.
    let connect: (_ side: CanvasDocument.Side, _ to: CGPoint, _ ended: Bool) -> Void
    let actions: CanvasSelectionActions

    var body: some View {
        let rect = viewport.screen(node.frame)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: (node.isGroup ? MacTokens.radiusXl : MacTokens.radius) * viewport.zoom, style: .continuous)
                .strokeBorder(MacTokens.accent, lineWidth: 2)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)
            CanvasHandle()
                .pointerStyle(.frameResize(position: .bottomTrailing))
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(canvasPaneSpace))
                    .onChanged { resize($0.translation) }
                    .onEnded { _ in resize(nil) })
                .accessibilityElement()
                .accessibilityLabel("Resize")
                .accessibilityIdentifier("canvas.resize")
                .position(x: rect.maxX, y: rect.maxY)
            ForEach(CanvasDocument.Side.allCases, id: \.self) { side in
                CanvasHandle()
                    .pointerStyle(.rectSelection)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(canvasPaneSpace))
                        .onChanged { connect(side, $0.location, false) }
                        .onEnded { connect(side, $0.location, true) })
                    .accessibilityElement()
                    .accessibilityLabel("Connect from the \(side.rawValue)")
                    .accessibilityIdentifier("canvas.connect.\(side.rawValue)")
                    .position(CanvasDocument.anchor(rect, side))
            }
            CanvasSelectionMenu(color: node.color, shape: node.shape, shapes: node.isTextCard, actions: actions)
                .position(CanvasSelectionMenu.above(CGPoint(x: rect.midX, y: rect.minY)))
        }
    }
}

/// The selected arrow's menu, over the middle of its curve (CanvasEdgeSelection).
struct CanvasEdgeSelection: View {
    let layout: CanvasDocument.EdgeLayout
    let viewport: CanvasViewport
    let actions: CanvasSelectionActions

    var body: some View {
        CanvasSelectionMenu(color: layout.edge.color, shape: nil, shapes: false, actions: actions)
            .position(CanvasSelectionMenu.above(viewport.screen(layout.middle)))
    }
}

/// An arrow being pulled out of a node's side, its loose end under the pointer.
struct CanvasPendingEdge: View {
    let from: CGRect
    let side: CanvasDocument.Side
    let to: CGPoint
    let viewport: CanvasViewport

    var body: some View {
        let start = CanvasDocument.anchor(viewport.screen(from), side)
        let normal = CanvasDocument.normal(side)
        let reach = min(max(hypot(to.x - start.x, to.y - start.y) / 2, 40), 200)
        Path { path in
            path.move(to: start)
            path.addQuadCurve(to: to, control: CGPoint(x: start.x + normal.x * reach, y: start.y + normal.y * reach))
        }
        .stroke(MacTokens.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4]))
        .allowsHitTesting(false)
    }
}

/// What the selection menu does to the selection.
struct CanvasSelectionActions {
    /// A preset `"1"`–`"6"`, or nil for none.
    let color: (String?) -> Void
    let shape: (CanvasDocument.Shape?) -> Void
    let remove: () -> Void
}

/// Colour swatches, a text card's shapes, Delete: one floating pill.
private struct CanvasSelectionMenu: View {
    let color: String?
    let shape: CanvasDocument.Shape?
    let shapes: Bool
    let actions: CanvasSelectionActions

    static let height: CGFloat = 32
    static let gap: CGFloat = 12

    /// Centred over `anchor`, a gap above it, and never above the pane.
    static func above(_ anchor: CGPoint) -> CGPoint {
        CGPoint(x: anchor.x, y: max(height / 2 + MacTokens.space2, anchor.y - gap - height / 2))
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach([nil] + CanvasColors.presetKeys, id: \.self) { preset in
                MenuToggle(label: preset.map { "Color \($0)" } ?? "No color", on: preset == color) { actions.color(preset) } glyph: {
                    Circle()
                        .fill(CanvasColors.color(preset) ?? MacTokens.surface)
                        .overlay(Circle().strokeBorder(preset == nil ? MacTokens.borderStrong : .clear, lineWidth: 1))
                        .frame(width: 14, height: 14)
                }
            }
            if shapes {
                ForEach([nil] + CanvasDocument.Shape.allCases.map(Optional.some), id: \.self) { option in
                    MenuToggle(label: CanvasShapeOutline.name(option), on: option == shape) { actions.shape(option) } glyph: {
                        CanvasShapeOutline(shape: option, corner: 1.5)
                            .stroke(style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                            .frame(width: 13, height: option == .diamond || option == .circle ? 13 : 9)
                    }
                }
            }
            StripButton(icon: "Trash", size: 14, help: "Delete", action: actions.remove)
        }
        .padding(2)
        .frame(height: Self.height)
        .background(Capsule().fill(MacTokens.surface).shadow(color: .black.opacity(0.08), radius: 3, y: 1))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("canvas.selectionMenu")
    }
}

/// A swatch or shape in the menu: surface-active while it is the selection's.
private struct MenuToggle<Glyph: View>: View {
    let label: String
    let on: Bool
    let action: () -> Void
    @ViewBuilder let glyph: () -> Glyph
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            glyph()
                .foregroundStyle(on ? MacTokens.text : MacTokens.textSecondary)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)
                    .fill(on ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .iconHelp(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A round accent handle with a surface ring, 12 on screen at any zoom.
private struct CanvasHandle: View {
    var body: some View {
        Circle()
            .fill(MacTokens.accent)
            .overlay(Circle().strokeBorder(MacTokens.surface, lineWidth: 2).allowsHitTesting(false))
            .frame(width: 12, height: 12)
            .contentShape(Circle().inset(by: -4))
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

/// The board's keys while a card or arrow is selected: Delete removes it,
/// Esc lets go, Edit > Undo takes the board's last edit back. The selection
/// makes this view first responder, so the keys never reach a hidden editor.
struct CanvasKeys: NSViewRepresentable {
    let focus: CanvasKeyFocus
    let remove: () -> Void
    let escape: () -> Void
    let undo: (() -> Void)?

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        focus.view = view
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {
        view.remove = remove
        view.escape = escape
        view.undoEdit = undo
        focus.view = view
    }

    final class KeyView: NSView, NSMenuItemValidation {
        var remove: () -> Void = {}
        var escape: () -> Void = {}
        var undoEdit: (() -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func keyDown(with event: NSEvent) {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            switch event.keyCode {
            case 51 where flags.isEmpty, 117 where flags.isEmpty: remove()
            case 53: escape()
            default: super.keyDown(with: event)
            }
        }

        @objc func undo(_ sender: Any?) { undoEdit?() }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            item.action == #selector(undo(_:)) ? undoEdit != nil : true
        }
    }
}

/// Lets the board hand its keys to `CanvasKeys` when something is selected.
final class CanvasKeyFocus {
    weak var view: NSView?

    func claim() {
        guard let view, let window = view.window, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
    }
}
