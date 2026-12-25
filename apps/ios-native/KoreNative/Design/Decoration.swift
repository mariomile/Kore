import SwiftUI

extension View {
    /// Something only drawn over the view: a hairline, a ring, a tint. No tap,
    /// click or drag stops at it; in a plain `.overlay` the drawing takes them
    /// from the controls under it.
    func decoration(alignment: Alignment = .center, @ViewBuilder _ drawing: () -> some View) -> some View {
        overlay(alignment: alignment) { drawing().allowsHitTesting(false) }
    }

    func decoration(_ drawing: some View) -> some View { decoration { drawing } }
}
