import AppKit
import SwiftUI

/// A drag that reorders a row or a column in place (Tauri's dnd-kit lists):
/// the dragged item follows the pointer, the ones it passes step aside, and
/// the drop puts it there. A long list scrolls when the pointer nears its
/// edge, and Esc puts the item back. The geometry is `ReorderTrack`'s. The list owns
/// one, marks its stack as `coordinateSpace(.named(space))`, and gives each
/// item a `reorderSlot` and, on the part that drags, a `reorderHandle`.
@MainActor @Observable
final class Reorder<ID: Hashable> {
    let axis: Axis
    let space: String
    private(set) var dragged: ID?
    private var travel: CGFloat = 0
    @ObservationIgnored private var track = ReorderTrack<ID>()
    @ObservationIgnored private var over: ID?
    /// How far the pointer went; `travel` adds what the list scrolled under it.
    @ObservationIgnored private var pointer: CGFloat = 0
    @ObservationIgnored private var scroll: DragScroll?
    @ObservationIgnored private var escape: Any?
    /// Esc ended this drag: the button is still down, and moves nothing.
    @ObservationIgnored private var cancelled = false

    init(_ axis: Axis, space: String) {
        self.axis = axis
        self.space = space
    }

    func measured(_ id: ID, _ span: ClosedRange<CGFloat>) { track.spans[id] = span }

    func offset(of id: ID) -> CGFloat {
        guard let dragged else { return 0 }
        return track.offset(of: id, dragging: dragged, travel: travel)
    }

    func drag(_ id: ID, among order: [ID], by translation: CGSize) {
        guard !cancelled else { return }
        if dragged != id { start(id, among: order) }
        pointer = axis == .horizontal ? translation.width : translation.height
        follow()
    }

    /// Ends the drag: `move` puts the item in the place it was dropped on,
    /// in the same animation that brings it to rest.
    func drop(_ move: (ID) -> Void) {
        withAnimation(MacTokens.snappy) {
            if let dragged, let over, over != dragged {
                move(over)
                MacAppearance.knock(.alignment)
            }
            rest()
        }
    }

    /// The gesture is over, dropped or not: whatever is still lifted goes back.
    func ended() {
        cancelled = false
        if dragged != nil { withAnimation(MacTokens.snappy) { rest() } }
    }

    private func start(_ id: ID, among order: [ID]) {
        track.order = order
        over = id
        dragged = id
        if axis == .vertical { scroll = DragScroll { [weak self] in self?.follow() } }
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, let self else { return event }
            cancelled = true
            withAnimation(MacTokens.snappy) { self.rest() }
            return nil
        }
    }

    private func follow() {
        guard let dragged else { return }
        travel = pointer + (scroll?.travelled ?? 0)
        let target = track.target(of: dragged, travel: travel)
        if target != over {
            over = target
            MacAppearance.knock(.alignment)
        }
    }

    private func rest() {
        dragged = nil
        over = nil
        travel = 0
        scroll?.stop()
        scroll = nil
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
    }
}

/// Scrolls the list under the pointer while a drag holds near its top or
/// bottom edge, as dnd-kit's auto-scroll.
@MainActor
private final class DragScroll {
    private static let edge: CGFloat = 40
    private static let step: CGFloat = 8
    private let clip: NSClipView
    private let start: CGFloat
    private var timer: Timer?
    private var last: CGFloat?

    /// Nil outside a scroll view. `moved` runs after every scroll.
    init?(moved: @escaping @MainActor () -> Void) {
        guard let window = NSApp.keyWindow, let content = window.contentView,
              let clip = content.hitTest(content.superview?.convert(window.mouseLocationOutsideOfEventStream, from: nil) ?? .zero)?
                .enclosingScrollView?.contentView else { return nil }
        self.clip = clip
        start = clip.bounds.minY
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.tick() == true { moved() } }
        }
        // `.common`: a held button keeps the run loop out of its default mode.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    var travelled: CGFloat { clip.bounds.minY - start }

    func stop() { timer?.invalidate() }

    /// Whether the list moved since the last tick, by the edge or the wheel.
    private func tick() -> Bool {
        if let window = clip.window {
            let at = clip.convert(window.mouseLocationOutsideOfEventStream, from: nil).y
            var bounds = clip.bounds
            if at < bounds.minY + Self.edge { bounds.origin.y -= Self.step }
            else if at > bounds.maxY - Self.edge { bounds.origin.y += Self.step }
            let origin = clip.constrainBoundsRect(bounds).origin
            if origin != clip.bounds.origin {
                clip.scroll(to: origin)
                clip.enclosingScrollView?.reflectScrolledClipView(clip)
            }
        }
        defer { last = clip.bounds.minY }
        return (last ?? start) != clip.bounds.minY
    }
}

extension View {
    /// The item's place in the list: what moves while a drag is on.
    func reorderSlot<ID: Hashable>(_ id: ID, in reorder: Reorder<ID>) -> some View {
        modifier(ReorderSlot(id: id, reorder: reorder))
    }

    /// The part that drags the item. A drag starts after 4 pt, as Tauri's,
    /// so a click still does what it did.
    func reorderHandle<ID: Hashable>(_ id: ID, in reorder: Reorder<ID>, among order: [ID], move: @escaping (ID) -> Void) -> some View {
        modifier(ReorderHandle(id: id, reorder: reorder, order: order, move: move))
    }
}

private struct ReorderHandle<ID: Hashable>: ViewModifier {
    let id: ID
    let reorder: Reorder<ID>
    let order: [ID]
    let move: (ID) -> Void
    /// Falls back to false when the gesture ends, a cancelled one included.
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        content
            .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .updating($dragging) { _, dragging, _ in dragging = true }
                .onChanged { reorder.drag(id, among: order, by: $0.translation) }
                .onEnded { _ in reorder.drop(move) })
            .onChange(of: dragging) { if !dragging { reorder.ended() } }
    }
}

private struct ReorderSlot<ID: Hashable>: ViewModifier {
    let id: ID
    let reorder: Reorder<ID>

    func body(content: Content) -> some View {
        let offset = reorder.offset(of: id)
        let lifted = reorder.dragged == id
        let (horizontal, space) = (reorder.axis == .horizontal, reorder.space)
        content
            .opacity(lifted ? 0.7 : 1)
            .offset(x: horizontal ? offset : 0, y: horizontal ? 0 : offset)
            .animation(lifted ? nil : MacTokens.snappy, value: offset)
            // Measured outside the offset: the slot, not where the drag has it.
            .onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
                let frame = proxy.frame(in: .named(space))
                return horizontal ? frame.minX...frame.maxX : frame.minY...frame.maxY
            } action: { reorder.measured(id, $0) }
            .zIndex(lifted ? 1 : 0)
    }
}
