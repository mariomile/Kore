import SwiftUI

/// A Tasks row dragged to the right to give the task another day: the days
/// show behind it as it slides past them, and let go on one it flies to where
/// that day is listed. What that writes is the screen's (`TasksScreen.postpone`).
@MainActor @Observable
final class PostponeDrag {
    /// A row on its way to its new place, drawn over the page.
    struct Flight: Equatable {
        let task: TaskItem
        let from: CGRect
        let to: CGPoint
    }

    /// The task in the hand, or springing back from it.
    private(set) var task: TaskItem?
    private(set) var offset: CGFloat = 0
    /// Counts the drags, so a spring back that ends after the next drag began
    /// does not let go of it.
    private var drags = 0
    private(set) var stops: [TaskPostpone] = []
    private(set) var current: Int?
    private(set) var flight: Flight?
    /// How far along its way the flying row is, from 0 to 1.
    private(set) var progress: CGFloat = 0
    /// Counts what landed on a group or a view, which answers with a pop.
    private(set) var landed: [TaskPostpone.Home: Int] = [:]

    /// Where the groups' headers and the views' chips are, and the row in the
    /// hand. Read when a row is let go, so a scroll redraws nothing.
    @ObservationIgnored var places: [TaskPostpone.Home: CGRect] = [:]
    @ObservationIgnored var row = CGRect.zero

    func begin(_ task: TaskItem) {
        guard flight == nil else { return }
        stops = TaskPostpone.stops(due: task.due, time: task.dueTime)
        current = nil
        offset = 0
        drags += 1
        self.task = task
    }

    /// `room`: how far the finger could go from where it started.
    func move(_ travel: CGFloat, room: CGFloat) {
        guard task != nil else { return }
        offset = TaskPostpone.slide(travel, room: room, stops: stops.count)
        let next = TaskPostpone.index(at: offset, of: stops.count)
        guard next != current else { return }
        current = next
        Haptics.selection()
    }

    /// The day the row was let go on, if any.
    var stop: TaskPostpone? { current.map { stops[$0] } }

    /// The row goes back where it was.
    func settle() {
        current = nil
        let drag = drags
        withAnimation(.koreSnappy, completionCriteria: .logicallyComplete) { offset = 0 } completion: {
            if self.drags == drag, self.offset == 0, self.flight == nil { self.task = nil }
        }
    }

    /// The row leaves `view` for `home`; returns once it is there.
    func fly(to home: TaskPostpone.Home, from view: TaskView, still: Bool) async {
        guard let task else { return }
        if !still, let end = landing(home, in: view) {
            flight = Flight(task: task, from: row, to: end)
            progress = 0
        }
        self.task = nil
        offset = 0
        current = nil
        guard flight != nil else { return }
        await withCheckedContinuation { done in
            withAnimation(.koreSmooth, completionCriteria: .logicallyComplete) { progress = 1 } completion: { done.resume() }
        }
        flight = nil
        landed[home, default: 0] += 1
        Haptics.impact(.soft)
    }

    /// The middle of the header or the chip that shows `home`. A header under
    /// the chips, or not there yet, leaves it to the chip of the open view.
    private func landing(_ home: TaskPostpone.Home, in view: TaskView) -> CGPoint? {
        let open = places[.view(view)]
        var place = places[home]
        if case .group = home, let header = place, let open, header.midY < open.maxY { place = nil }
        return (place ?? open).map { CGPoint(x: $0.midX, y: $0.midY) }
    }
}

extension View {
    /// A Tasks row that can be dragged to another day.
    func postpones(_ task: TaskItem, with drag: PostponeDrag, isEnabled: Bool, drop: @escaping (TaskPostpone) -> Void) -> some View {
        modifier(PostponeRow(task: task, drag: drag, isEnabled: isEnabled, drop: drop))
    }

    /// Where the tasks of a group or a view are, for a row that flies there.
    func receivesTasks(_ home: TaskPostpone.Home, in drag: PostponeDrag) -> some View {
        modifier(PostponePlace(home: home, drag: drag))
    }

    /// The flying row, over the page.
    func showsPostponed(_ drag: PostponeDrag) -> some View {
        overlay { PostponeFlight(drag: drag) }
    }
}

private struct PostponeRow: ViewModifier {
    let task: TaskItem
    let drag: PostponeDrag
    let isEnabled: Bool
    let drop: (TaskPostpone) -> Void

    func body(content: Content) -> some View {
        let isHeld = drag.task?.id == task.id
        content
            .background {
                if isHeld {
                    RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
                        .fill(Color(token: Tokens.surface))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drag.row = $0 }
                }
            }
            .offset(x: isHeld ? drag.offset : 0)
            .background { if isHeld { PostponeTrack(stops: drag.stops, current: drag.current, shown: drag.offset) } }
            .gesture(PostponePan(isEnabled: isEnabled) { touch in
                switch touch {
                case .began: drag.begin(task)
                case .moved(let travel, let room): if drag.task?.id == task.id { drag.move(travel, room: room) }
                case .ended:
                    guard drag.task?.id == task.id else { return }
                    if let stop = drag.stop { drop(stop) } else { drag.settle() }
                case .cancelled: if drag.task?.id == task.id { drag.settle() }
                }
            })
    }
}

/// The days behind the row, each uncovered as the row slides past it; the
/// one it would land on comes forward.
private struct PostponeTrack: View {
    let stops: [TaskPostpone]
    let current: Int?
    let shown: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
            .fill(Color(token: Tokens.surfaceHover))
            .overlay(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                        let isCurrent = index == current
                        VStack(spacing: 0) {
                            Text(stop.title).font(.kore(.control, .medium))
                            Text(stop.detail).font(.kore(.meta))
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, Tokens.space1)
                        .foregroundStyle(Color(token: isCurrent ? Tokens.accent : Tokens.textMuted))
                        .scaleEffect(isCurrent ? 1 : 0.92)
                        .frame(width: TaskPostpone.step)
                    }
                }
                .padding(.leading, TaskPostpone.first - TaskPostpone.step + Tokens.space1)
                .animation(.koreSnappy, value: current)
            }
            .opacity(min(1, shown / 24))
            .accessibilityHidden(true)
    }
}

private struct PostponePlace: ViewModifier {
    let home: TaskPostpone.Home
    let drag: PostponeDrag

    func body(content: Content) -> some View {
        content
            .pop(on: drag.landed[home] ?? 0)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drag.places[home] = $0 }
            .onDisappear { drag.places[home] = nil }
    }
}

/// The row on its way: along an arc, shrinking, gone as it lands.
private struct PostponeFlight: View {
    let drag: PostponeDrag

    var body: some View {
        GeometryReader { page in
            if let flight = drag.flight {
                let origin = page.frame(in: .global).origin
                HStack(spacing: Tokens.iconGap) {
                    TaskMark(state: .todo).frame(width: Tokens.iconColumn)
                    Text(flight.task.words.isEmpty ? "Untitled task" : flight.task.words)
                        .font(.kore(.row))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Tokens.rowPadding)
                .frame(width: flight.from.width, height: flight.from.height)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
                .modifier(ArcFlight(progress: drag.progress, from: CGPoint(x: flight.from.midX - origin.x, y: flight.from.midY - origin.y),
                                    to: CGPoint(x: flight.to.x - origin.x, y: flight.to.y - origin.y)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ArcFlight: ViewModifier, Animatable {
    var progress: CGFloat
    let from: CGPoint
    let to: CGPoint

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - 0.65 * progress)
            .opacity(min(1, (1 - progress) / 0.25))
            .position(place)
    }

    /// On a curve that bends to the left of the way: the row starts on the right.
    private var place: CGPoint {
        let bend = CGPoint(x: (from.x + to.x) / 2 - abs(to.y - from.y) * 0.28, y: (from.y + to.y) / 2)
        let left = 1 - progress
        func along(_ start: CGFloat, _ middle: CGFloat, _ end: CGFloat) -> CGFloat {
            left * left * start + 2 * left * progress * middle + progress * progress * end
        }
        return CGPoint(x: along(from.x, bend.x, to.x), y: along(from.y, bend.y, to.y))
    }
}

private enum PostponeTouch {
    case began
    case moved(CGFloat, room: CGFloat)
    case ended
    case cancelled
}

/// A pan that starts only on a move clearly to the right, and then keeps the
/// list from scrolling.
private struct PostponePan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let touch: (PostponeTouch) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return velocity.x > 0 && velocity.x > abs(velocity.y) * 1.8
        }

        /// The row's own press and the list's pan start on every drag: they
        /// run beside it until it begins, which ends the press as a scroll does.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let travel = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began:
            letGoOfList(from: recognizer.view)
            touch(.began)
        case .changed:
            let start = recognizer.location(in: nil).x - travel
            // The finger stops short of the glass's edge.
            touch(.moved(travel, room: (recognizer.view?.window?.bounds.width ?? 0) - Tokens.space6 - start))
        case .ended: touch(.ended)
        case .cancelled, .failed: touch(.cancelled)
        default: break
        }
    }

    /// The list, under the same finger, scrolls no further.
    private func letGoOfList(from view: UIView?) {
        var above = view
        while let here = above, !(here is UIScrollView) { above = here.superview }
        guard let list = above as? UIScrollView else { return }
        list.panGestureRecognizer.isEnabled = false
        list.panGestureRecognizer.isEnabled = true
    }
}
