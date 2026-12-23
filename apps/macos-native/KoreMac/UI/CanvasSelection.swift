import AppKit
import SwiftUI

/// Where the board sits in its pane: canvas units to pane points and back.
/// The board is drawn at `point * zoom + offset`.
struct CanvasViewport: Equatable {
    var zoom: CGFloat
    var offset: CGSize

    func moved(by delta: CGSize) -> CanvasViewport {
        CanvasViewport(zoom: zoom, offset: CGSize(width: offset.width + delta.width, height: offset.height + delta.height))
    }

    /// Zoomed with the board's point under `at` held still.
    func zoomed(by factor: CGFloat, about at: CGPoint) -> CanvasViewport {
        let next = min(2.5, max(0.1, zoom * factor)), scale = next / zoom
        return CanvasViewport(zoom: next, offset: CGSize(width: at.x - (at.x - offset.width) * scale,
                                                         height: at.y - (at.y - offset.height) * scale))
    }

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
    let pane: CGSize
    /// The resize so far, in pane points; nil when the drag ends.
    let resize: (CGSize?) -> Void
    /// An arrow pulled out of a side, its loose end in pane points.
    let pull: (_ side: CanvasDocument.Side, _ to: CGPoint) -> Void
    /// The arrow let go there.
    let drop: (_ side: CanvasDocument.Side, _ at: CGPoint) -> Void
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
                        .onChanged { pull(side, $0.location) }
                        .onEnded { drop(side, $0.location) })
                    .accessibilityElement()
                    .accessibilityLabel("Connect from the \(side.rawValue)")
                    .accessibilityIdentifier("canvas.connect.\(side.rawValue)")
                    .position(CanvasDocument.anchor(rect, side))
            }
            CanvasSelectionMenu(color: node.color, shape: node.shape, shapes: node.isTextCard, actions: actions)
                .position(CanvasSelectionMenu.above(CGPoint(x: rect.midX, y: rect.minY), in: pane, shapes: node.isTextCard))
        }
    }
}

/// The selected arrow's menu, over the middle of its curve (CanvasEdgeSelection).
struct CanvasEdgeSelection: View {
    let layout: CanvasDocument.EdgeLayout
    let viewport: CanvasViewport
    let pane: CGSize
    let actions: CanvasSelectionActions

    var body: some View {
        CanvasSelectionMenu(color: layout.edge.color, shape: nil, shapes: false, actions: actions)
            .position(CanvasSelectionMenu.above(viewport.screen(layout.middle), in: pane, shapes: false))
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

    /// Centred over `anchor`, a gap above it, and kept inside the pane.
    static func above(_ anchor: CGPoint, in pane: CGSize, shapes: Bool) -> CGPoint {
        let buttons = CanvasColors.presetKeys.count + 2 + (shapes ? CanvasDocument.Shape.allCases.count + 1 : 0)
        let left = CGFloat(buttons) * 28 / 2 + 2 + MacTokens.space2, top = height / 2 + MacTokens.space2
        return CGPoint(x: max(left, min(pane.width - left, anchor.x)), y: max(top, anchor.y - gap - height / 2))
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach([nil] + CanvasColors.presetKeys.map(Optional.some), id: \.self) { preset in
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
        .onPointer { hovering = $0 }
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

/// The board's keys (canvas-board.tsx onKeyDown): Delete removes the
/// selection, Esc lets go, the arrows pan, + and − zoom, 0 fits, Edit > Undo
/// takes the board's last edit back. A click on the board makes this view
/// first responder, so the keys never reach a hidden editor.
struct CanvasKeys: NSViewRepresentable {
    let focus: CanvasKeyFocus
    let remove: () -> Void
    let escape: () -> Void
    let pan: (CGSize) -> Void
    let zoom: (CGFloat) -> Void
    let fit: () -> Void
    let undo: (() -> Void)?

    /// How far an arrow key pans (KEY_PAN_STEP).
    private static let step: CGFloat = 80

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {
        view.keys = self
        focus.view = view
    }

    /// Whether the key was the board's.
    fileprivate func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        switch event.keyCode {
        case 51, 117: remove()
        case 53: escape()
        case 123: pan(CGSize(width: Self.step, height: 0))
        case 124: pan(CGSize(width: -Self.step, height: 0))
        case 125: pan(CGSize(width: 0, height: -Self.step))
        case 126: pan(CGSize(width: 0, height: Self.step))
        default:
            switch event.characters ?? "" {
            case "+", "=": zoom(1.2)
            case "-": zoom(1 / 1.2)
            case "0": fit()
            default: return false
            }
        }
        return true
    }

    final class KeyView: NSView, NSMenuItemValidation {
        var keys: CanvasKeys?

        override var acceptsFirstResponder: Bool { true }

        override func keyDown(with event: NSEvent) {
            if keys?.handle(event) != true { super.keyDown(with: event) }
        }

        @objc func undo(_ sender: Any?) { keys?.undo?() }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            item.action == #selector(undo(_:)) ? keys?.undo != nil : true
        }
    }
}

/// Lets the board hand its keys to `CanvasKeys`.
final class CanvasKeyFocus {
    weak var view: NSView?

    func claim() {
        guard let view, let window = view.window, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
    }
}
