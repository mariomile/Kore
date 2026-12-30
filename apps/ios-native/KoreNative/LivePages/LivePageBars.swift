import SwiftUI

/// What a live page's row had over time, as small bars, and the silence they
/// end with as a line: on its card in the chat and in the list of live pages.
struct LivePageBars: View {
    let bars: [Double]
    let ink: Color
    let quiet: Color

    var body: some View {
        let tallest = CGFloat(bars.max() ?? 0), still = bars.reversed().prefix(while: { $0 == 0 }).count
        return Canvas { space, size in
            let gap: CGFloat = 1.5, line: CGFloat = 2.5, step = (size.width + gap) / CGFloat(bars.count)
            func fill(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat, _ ink: Color) {
                let box = CGRect(x: x, y: size.height - height, width: width, height: height)
                space.fill(Path(roundedRect: box, cornerRadius: min(gap, height / 2)), with: .color(ink))
            }
            for (index, bar) in bars.dropLast(still).enumerated() {
                fill(CGFloat(index) * step, max(1, step - gap), tallest > 0 ? max(1, CGFloat(bar) / tallest * size.height) : 1, ink.opacity(0.6))
            }
            let start = CGFloat(bars.count - still) * step
            if still > 0 { fill(start, size.width - start, line, quiet) }
        }
        .frame(height: 16)
        .padding(.bottom, 3)
    }
}
