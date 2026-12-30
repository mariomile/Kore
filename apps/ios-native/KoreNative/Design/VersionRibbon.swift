import SwiftUI

/// The ribbon a note's versions stand on, at the foot of its page: a bar for
/// each, those of one sitting together under who wrote them. A press picks
/// one, and a drag goes through the words that changed on the way.
struct VersionRibbon<Signer: View>: View {
    struct Inks {
        let bar: Color
        /// The sitting the hand is in.
        let sitting: Color
        let hand: Color
    }

    let scrub: VersionScrub
    let inks: Inks
    /// The version under the hand, for VoiceOver.
    let words: String
    /// How the hand settles on a version.
    let settle: Animation
    /// Who wrote a version, `signerSize` wide.
    @ViewBuilder let signer: (Int) -> Signer
    @State private var width = 0.0

    static var signerSize: Double { 16 }
    static var height: Double { 44 }
    private static var line: Double { 34 }

    var body: some View {
        let shape = RibbonShape(sittings: scrub.sittings, width: width)
        ZStack(alignment: .topLeading) {
            ForEach(shape.signed(scrub.sittings, width: Self.signerSize), id: \.lowerBound) { sitting in
                signer(sitting.lowerBound)
                    .frame(width: Self.signerSize, height: Self.signerSize)
                    .offset(x: shape.bars[sitting.lowerBound].x, y: 4)
            }
            Canvas { context, _ in
                let near = scrub.sittings.first { $0.contains(scrub.nearest) }
                for (index, bar) in shape.bars.enumerated() {
                    let box = CGRect(x: bar.x, y: Self.line - 3, width: max(1, bar.width), height: 6)
                    context.fill(Path(roundedRect: box, cornerRadius: min(3, bar.width / 2)), with: .color(near?.contains(index) == true ? inks.sitting : inks.bar))
                }
            }
            Capsule()
                .fill(inks.hand)
                .frame(width: 4, height: 18)
                .offset(x: shape.x(at: scrub.hand ?? Double(scrub.picked)) - 2, y: Self.line - 9)
                .animation(scrub.hand == nil ? settle : nil, value: scrub.hand == nil ? scrub.picked : -1)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            // Still a press: the version under it is picked as it ends.
            guard scrub.hand != nil || abs(drag.translation.width) > 3 else { return }
            scrub.drag(to: shape.position(at: drag.location.x))
        }.onEnded { drag in
            scrub.drag(to: shape.position(at: drag.location.x))
            scrub.letGo()
        })
        .accessibilityElement()
        .accessibilityLabel("Versions")
        .accessibilityValue(words)
        .accessibilityHint("Swipe up or down to go through them")
        .accessibilityAdjustableAction { scrub.move(by: $0 == .increment ? 1 : -1) }
        .accessibilityIdentifier("versions.ribbon")
    }
}
