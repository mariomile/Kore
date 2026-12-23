import SwiftUI

/// How the rows of a section come and go when the section stands in one
/// SwiftUI view with what is under it (a page's footer): they are uncovered
/// from the top down to an edge that travels on the same spring as whatever
/// sits below, so nothing is ever drawn over it, and they never move
/// themselves. `FoldMotion` does the same over a page's own text.
struct FoldReveal: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(FoldEdge(isShown: phase.isIdentity))
    }
}

extension Transition where Self == FoldReveal {
    static var foldReveal: FoldReveal { FoldReveal() }
}

private struct FoldEdge: ViewModifier {
    let isShown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .clipShape(TopPart(part: isShown || reduceMotion ? 1 : 0))
    }
}

/// The top `part` of a view, and at its sides and foot the room a pressed
/// tone takes past it.
private struct TopPart: Shape {
    var part: CGFloat
    var animatableData: CGFloat {
        get { part }
        set { part = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let side = CGFloat(KoreTokensGen.Space.s8), foot = CGFloat(KoreTokensGen.Space.s2)
        return Path(CGRect(x: rect.minX - side, y: rect.minY - foot, width: rect.width + 2 * side, height: foot + (rect.height + foot) * part))
    }
}
