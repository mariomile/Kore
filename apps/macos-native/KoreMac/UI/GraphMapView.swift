import AppKit
import SwiftUI

/// The vault's map with the pointer and the keys: drag or two fingers pan,
/// pinch or ⌘-scroll zooms, arrows go from group to group or from note to
/// note, Return goes in, Escape goes back out, Delete to the page before.
struct GraphMapView: View {
    let board: GraphBoard
    /// What the panel beside the map covers of it.
    let covered: EdgeInsets
    let enter: (MapSpot, _ keyed: Bool) -> Void
    let leave: () -> Bool
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @State private var dragged = CGSize.zero
    @State private var pinched: CGFloat = 1
    @FocusState private var hasKeys: Bool

    var body: some View {
        ZStack {
            GraphCanvas(board: board)
            pointer.padding(covered)
        }
        .clipped()
        .onChange(of: visibility.front, initial: true) { _, isFront in
            if isFront, session.graphWalk.takeKeys() { hasKeys = true }
        }
    }

    /// Over the part of the map the panel leaves free, so the panel's own
    /// scrolling and rows are never the map's.
    private var pointer: some View {
        Color.clear
            .contentShape(Rectangle())
            .onPointerMove { at in
                guard dragged == .zero, !board.isFlying else { return }
                board.light(at.flatMap { board.spot(at: $0, anyNote: Self.isCommanded) })
            }
            .onTapGesture { at in
                hasKeys = true
                guard !board.isFlying else { return }
                if let spot = board.spot(at: at, anyNote: Self.isCommanded) {
                    enter(spot, false)
                } else if NSApp.currentEvent?.clickCount == 2 {
                    _ = board.refit()
                } else {
                    board.clearLens()
                }
            }
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { drag in
                    board.light(nil)
                    board.pan(by: CGSize(width: drag.translation.width - dragged.width, height: drag.translation.height - dragged.height))
                    dragged = drag.translation
                }
                .onEnded { _ in dragged = .zero })
            .gesture(MagnifyGesture()
                .onChanged { pinch in
                    board.zoom(by: pinch.magnification / pinched, about: pinch.startLocation)
                    pinched = pinch.magnification
                }
                .onEnded { _ in pinched = 1 })
            .background(ScrollWheel { delta, at, zooms in
                if zooms { board.zoom(by: exp(delta.height * 0.004), about: at) } else { board.pan(by: delta) }
            })
            .pointerStyle(dragged != .zero ? .grabActive : board.spot == nil ? .default : .link)
            .focusable()
            .focused($hasKeys)
            .graphKeysRing(hasKeys, isOnSpot: board.spot != nil)
            .onKeyPress(keys: [.upArrow, .leftArrow, .downArrow, .rightArrow, .return, .escape, .delete, "+", "=", "-"], action: press)
            .accessibilityElement()
            // macOS drops the value of an element with no role of its own.
            .accessibilityLabel(board.spoken.isEmpty ? "Map of the vault" : "Map of the vault, \(board.spoken)")
            .accessibilityIdentifier("graph.map")
    }

    private static var isCommanded: Bool { NSEvent.modifierFlags.contains(.command) }

    private func press(_ key: KeyPress) -> KeyPress.Result {
        switch key.key {
        case .upArrow: step(0, -1)
        case .downArrow: step(0, 1)
        case .leftArrow: step(-1, 0)
        case .rightArrow: step(1, 0)
        case .return:
            guard let spot = board.spot else { return .ignored }
            enter(spot, true)
        case .escape:
            if board.spot != nil { board.light(nil) } else { return leave() ? .handled : .ignored }
        case .delete:
            guard session.tabs.canGoBack else { return .ignored }
            session.tabs.goBack()
        case "-": board.zoom(by: 1 / 1.3)
        default: board.zoom(by: 1.3)
        }
        return .handled
    }

    private func step(_ across: Double, _ down: Double) {
        board.step(toward: CGSize(width: across, height: down))
        AccessibilityNotification.Announcement(board.spoken).post()
    }
}

/// The drawing on its own: only it is made again as the camera moves.
private struct GraphCanvas: View {
    let board: GraphBoard
    @State private var painter = MapPainter()

    var body: some View {
        // A new accent or scheme draws again with its own inks.
        let _ = MacInks.shared.version
        TimelineView(.animation(paused: !board.isFlying)) { time in
            if let scene = board.scene(from: board.camera(at: time.date)), let palette = board.palette {
                Canvas { context, _ in painter.draw(scene, palette: palette, in: context) }
            }
        }
        .accessibilityHidden(true)
    }
}
