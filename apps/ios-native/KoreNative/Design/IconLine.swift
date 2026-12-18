import SwiftUI

extension View {
    /// Centres an icon (or a dot) on the first line of the text beside it, in
    /// an `HStack(alignment: .firstTextBaseline)`: its middle sits half a cap
    /// height above that line's baseline, so it stays with the first line
    /// however many lines the text wraps to. `capHeight` is the font's the
    /// text is set in. Shared by Mac and iPhone: SwiftUI only.
    func onFirstTextLine(capHeight: CGFloat) -> some View {
        alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHeight / 2 }
    }
}
