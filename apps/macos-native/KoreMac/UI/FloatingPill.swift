import SwiftUI

extension View {
    /// Controls that float over a page that pans (the Graph, a canvas): one
    /// raised pill, `inset` around its buttons.
    func floatingPill(_ inset: CGFloat = MacTokens.space1) -> some View {
        padding(inset)
            .background(Capsule().fill(MacTokens.surface).shadow(color: .black.opacity(0.08), radius: 3, y: 1))
    }

    /// Words over a page that pans (a board's name, the Graph's colours): a
    /// touch of the page's own tone behind them, so what passes under never
    /// crosses a letter.
    func floatingWords(on tone: Color) -> some View {
        padding(.horizontal, MacTokens.space2)
            .padding(.vertical, MacTokens.space1)
            .background(Capsule().fill(tone.opacity(0.9)))
            .padding(.horizontal, -MacTokens.space2)
            .allowsHitTesting(false)
    }
}
