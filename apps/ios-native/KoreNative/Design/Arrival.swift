import SwiftUI

extension View {
    /// A piece of an answer that has just come whole: it fades and rises into
    /// place, `order` pieces after the first. `live` is false for one that was
    /// there all along.
    func arrives(_ live: Bool, order: Int = 0) -> some View { modifier(Arrival(live: live, order: order)) }
}

private struct Arrival: ViewModifier {
    let live: Bool
    let order: Int
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = here || !live || reduceMotion
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .onAppear { withAnimation(.koreSmooth.delay(Double(min(order, 4)) * 0.045)) { here = true } }
    }
}
