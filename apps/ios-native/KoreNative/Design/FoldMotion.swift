import QuartzCore
import SwiftUI

#if canImport(AppKit)
typealias FoldView = NSView
#else
typealias FoldView = UIView
#endif

extension FoldPlace {
    /// The header's rows keep the pace of the text under them (`FoldMotion`);
    /// a list at the foot is quicker, and still under Reduce Motion.
    func animation(reduceMotion: Bool) -> Animation? {
        guard self != .header else { return .koreSmooth.reduced(reduceMotion) }
        return reduceMotion ? nil : .koreGlide
    }
}

/// How a section of a page opens and closes: the properties under the title.
///
/// The page is laid out for the section's new height at once, in the frame of
/// the tap. What moves afterwards is Core Animation alone, on layers: what
/// sits below the section starts where it was and settles on one spring, and
/// the section shows only down to where that text is, so its rows are never
/// drawn over the words. The springs add up: a second tap mid-flight turns
/// them around from where they are.
@MainActor final class FoldMotion {
    /// The last fold set moving takes the section's mask off.
    private var turn = 0

    /// - Parameters:
    ///   - moved: how far down the page the text below the section went.
    ///   - page: the text view, and in it the section's new `edge`.
    ///   - fixed: the pieces of the page that stay where they are.
    ///   - leaving: a picture of lines on their way out, taken as they stood:
    ///     it has this fold's movement alone.
    ///   - still: Reduce Motion. The text is in its place at once, and the
    ///     rows that go fade behind the mask.
    ///   - done: once everything is at rest.
    func run(_ moved: CGFloat, on page: FoldView, below edge: CGFloat, section: FoldView, fixed: [FoldView?],
             leaving: FoldView? = nil, still: Bool, done: @escaping @MainActor () -> Void = {}) {
        guard let root = page.drawn, let shown = section.drawn else { return }
        let mask = shown.mask ?? CALayer()
        // Tall enough to cover the section's top wherever the edge is, wide
        // enough for the pressed tones at its sides.
        let side = CGFloat(KoreTokensGen.Space.s8), foot = CGFloat(KoreTokensGen.Space.s2)
        let reach = section.bounds.height + 4 * abs(moved) + side
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.backgroundColor = CGColor(gray: 0, alpha: 1)
        mask.frame = section.toLayer(CGRect(x: -side, y: section.bounds.height + foot - reach, width: section.bounds.width + 2 * side, height: reach))
        shown.mask = mask
        CATransaction.commit()
        var settled = KoreTokensGen.Motion.fade
        if !still {
            let spring = KoreTokensGen.Motion.smooth
            // Layers may count upwards on the Mac: down the page is theirs to say.
            let back = page.toLayer(CGRect(x: 0, y: -moved, width: 0, height: 0)).minY - page.toLayer(.zero).minY
            settled = mask.settle("position.y", from: back, spring)
            leaving?.drawn?.settle("position.y", from: back, spring)
            let staying = (fixed + [leaving]).compactMap { $0?.drawn }
            for piece in Self.pieces(of: root, below: edge, on: page, staying: staying) {
                // On its way already, it turns around from where it is. Made
                // since the last fold, it joins the others where they are.
                if piece.isSettling { piece.settle("position.y", from: back, spring) } else { piece.settle(with: mask) }
            }
        }
        turn += 1
        rest(turn, page, shown, after: settled, done)
    }

    /// Takes the section's mask off once its springs are over, unless another
    /// fold came after `last`. They start as they go on screen: with the app
    /// busy that can be long after the click, and a line made by the next fold
    /// takes its way from the mask.
    private func rest(_ last: Int, _ page: FoldView, _ shown: CALayer, after wait: TimeInterval, _ done: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self, weak page, weak shown] in
            MainActor.assumeIsolated {
                guard let self, last == self.turn else { return }
                if let page, let shown, page.window != nil, let left = shown.mask?.settlingTime, left > 0 {
                    return self.rest(last, page, shown, after: left, done)
                }
                shown?.mask = nil
                done()
            }
        }
    }

    /// The layers below `edge`: the lines, the cards, the footer. One that
    /// holds both sides of the edge gives its own pieces; a line whose ink
    /// starts a little above it still counts as below.
    private static func pieces(of parent: CALayer, below edge: CGFloat, on page: FoldView, staying: [CALayer]) -> [CALayer] {
        guard let root = page.drawn else { return [] }
        let inside = (parent.sublayers ?? []).flatMap { piece -> [CALayer] in
            guard !staying.contains(where: { $0 === piece }) else { return [] }
            let frame = page.fromLayer(piece.convert(piece.bounds, to: root))
            if frame.minY >= edge - 0.5 { return [piece] }
            guard frame.maxY > edge else { return [] }
            if (piece.sublayers ?? []).isEmpty, freshViews(in: piece).isEmpty { return frame.midY > edge ? [piece] : [] }
            return pieces(of: piece, below: edge, on: page, staying: staying)
        }
        return inside + freshViews(in: parent).filter { page.convert($0.bounds, from: $0).midY > edge }.compactMap { $0.drawn }
    }

    /// The views in `layer` made in this turn, as the Mac's text does with the
    /// line under the title at every fold: AppKit puts their layers on the
    /// page only with the next frame.
    private static func freshViews(in layer: CALayer) -> [FoldView] {
        guard let view = layer.delegate as? FoldView, view.drawn === layer else { return [] }
        return view.subviews.filter { $0.drawn != nil && $0.drawn?.superlayer == nil }
    }
}

private extension FoldView {
    var drawn: CALayer? { layer }
    #if canImport(AppKit)
    func toLayer(_ rect: CGRect) -> CGRect { convertToLayer(rect) }
    func fromLayer(_ rect: CGRect) -> CGRect { convertFromLayer(rect) }
    #else
    func toLayer(_ rect: CGRect) -> CGRect { rect }
    func fromLayer(_ rect: CGRect) -> CGRect { rect }
    #endif
}

extension CALayer {
    /// Adds a spring that starts `from` away from the layer's own value and
    /// settles on it. Springs add up: a second one mid-flight turns the layer
    /// around from where it is. Returns how long it takes.
    @discardableResult func settle(_ key: String, from: CGFloat, _ spring: KoreTokensGen.Motion.Spring) -> TimeInterval {
        guard from != 0 else { return 0 }
        let move = CASpringAnimation(perceptualDuration: spring.duration, bounce: 1 - spring.damping)
        move.keyPath = key
        move.isAdditive = true
        move.fromValue = from
        move.toValue = 0
        move.duration = move.settlingDuration
        add(move, forKey: Self.settleKey + UUID().uuidString)
        return move.duration
    }

    /// Moves as `lead` does, with a copy of each of its springs. None gets a
    /// start time of its own: Core Animation starts them all at one commit.
    func settle(with lead: CALayer) {
        for key in lead.settleKeys {
            if let move = lead.animation(forKey: key) { add(move, forKey: key) }
        }
    }

    private static let settleKey = "kore.settle."
    private var settleKeys: [String] { animationKeys()?.filter { $0.hasPrefix(Self.settleKey) } ?? [] }
    /// A spring of `settle` still moves this layer.
    var isSettling: Bool { !settleKeys.isEmpty }

    /// How far down from its place the springs show the layer now.
    var settlingOffset: CGFloat { isSettling ? (presentation()?.position.y ?? position.y) - position.y : 0 }

    /// How long until the last spring is over. One that isn't on screen yet
    /// has all its time before it.
    var settlingTime: TimeInterval {
        let now = CACurrentMediaTime()
        return settleKeys.compactMap { animation(forKey: $0) }.map { $0.duration + ($0.beginTime == 0 ? 0 : $0.beginTime - now) }.max() ?? 0
    }

    /// Drops the springs: the layer is in its place.
    func stopSettling() { settleKeys.forEach(removeAnimation) }
}
