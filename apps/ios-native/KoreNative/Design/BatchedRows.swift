import Combine
import SwiftUI

#if canImport(AppKit)
import AppKit
#endif

/// The rows of a list that can be long, at the foot of a page: a window of
/// them at once, and the rest a few lines a frame, only as the page is
/// scrolled near them. All of them cost the main thread in the lines there
/// are, not in the lines in sight: 60 sources with 8 lines each held it for
/// 0.8 s to open and 0.5 s to close.
struct BatchedRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    /// The lines a row now shows under its title.
    var lines: (Item) -> Int = { _ in 0 }
    /// A row the page is about to scroll to: it is drawn at once, with those before it.
    var upTo: Item.ID?
    @ViewBuilder let row: (Item) -> Row
    /// How many rows are drawn, once the first window of them is.
    @State private var drawn = 0
    @State private var end = RowsEnd()

    var body: some View {
        let weights = items.map { RowBatch.weight(lines: lines($0)) }
        let shown = RowBatch.shown(of: weights, drawn: drawn, upTo: upTo.flatMap { id in items.firstIndex { $0.id == id } })
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items.prefix(shown), content: row)
            if shown < items.count { RowsEndMark(end: end).frame(height: 0) }
        }
        // A source folded over the end can bring it into sight unscrolled.
        .task(id: Reach(shown: shown, weight: weights.prefix(shown).reduce(0, +), count: items.count)) {
            // The rows drawn to reach one stay when it is no longer asked for.
            if upTo != nil { drawn = shown }
            guard shown < items.count else { return }
            // The first ones wait for the section to land.
            try? await Task.sleep(for: drawn == 0 ? RowBatch.landing : RowBatch.frame)
            await end.comesNear()
            if !Task.isCancelled { drawn = RowBatch.rows(of: weights, from: shown, filling: RowBatch.slice) }
        }
    }

    private struct Reach: Equatable { let shown, weight, count: Int }
}

/// How many rows come at a time, in lines of text: a title takes the room of two.
enum RowBatch {
    /// More than the tallest window shows.
    static let window = 44
    /// What a frame has time to build.
    static let slice = 10
    static let frame = Duration.milliseconds(16)
    static let landing = Duration.milliseconds(400)

    static func weight(lines: Int) -> Int { 2 + lines }

    /// The rows on the page: a window of them, those that came since, and
    /// all of them down to the one at `index`.
    static func shown(of weights: [Int], drawn: Int, upTo index: Int?) -> Int {
        max(drawn, rows(of: weights, from: 0, filling: window), index.map { $0 + 1 } ?? 0)
    }

    /// The rows drawn once those after the first `from` fill `room` lines
    /// more: one more at least, while there is one.
    static func rows(of weights: [Int], from: Int, filling room: Int) -> Int {
        var end = min(from, weights.count), filled = 0
        while end < weights.count, filled < room {
            filled += weights[end]
            end += 1
        }
        return end
    }
}

/// Where the drawn rows end, on the page they are scrolled with.
@MainActor private final class RowsEnd {
    weak var mark: RowsEndView?

    /// Returns once the end is less than a window away from what is in sight,
    /// or at once on a page that does not scroll.
    func comesNear() async {
        guard let mark, let scroll = mark.page, !mark.isNear(scroll) else { return }
        for await _ in RowsEndView.moves(of: scroll).values where Task.isCancelled || mark.isNear(scroll) { return }
    }
}

#if canImport(AppKit)
private struct RowsEndMark: NSViewRepresentable {
    let end: RowsEnd
    func makeNSView(context: Context) -> RowsEndView { RowsEndView() }
    func updateNSView(_ view: RowsEndView, context: Context) { end.mark = view }
}

private final class RowsEndView: NSView {
    var page: NSScrollView? { enclosingScrollView }

    func isNear(_ scroll: NSScrollView) -> Bool {
        let seen = scroll.contentView.bounds
        return convert(NSPoint.zero, to: scroll.contentView).y < seen.maxY + seen.height
    }

    static func moves(of scroll: NSScrollView) -> AnyPublisher<Void, Never> {
        let clip = scroll.contentView, center = NotificationCenter.default
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        return center.publisher(for: NSView.boundsDidChangeNotification, object: clip)
            .merge(with: center.publisher(for: NSView.frameDidChangeNotification, object: clip))
            .map { _ in }.eraseToAnyPublisher()
    }
}
#else
private struct RowsEndMark: UIViewRepresentable {
    let end: RowsEnd
    func makeUIView(context: Context) -> RowsEndView { RowsEndView() }
    func updateUIView(_ view: RowsEndView, context: Context) { end.mark = view }
}

private final class RowsEndView: UIView {
    var page: UIScrollView? { sequence(first: self as UIView, next: \.superview).lazy.compactMap { $0 as? UIScrollView }.first }

    func isNear(_ scroll: UIScrollView) -> Bool {
        convert(CGPoint.zero, to: scroll).y < scroll.bounds.maxY + scroll.bounds.height
    }

    static func moves(of scroll: UIScrollView) -> AnyPublisher<Void, Never> {
        scroll.publisher(for: \.contentOffset).map { _ in }.eraseToAnyPublisher()
    }
}
#endif
