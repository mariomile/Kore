import SwiftUI

/// A daily note's icon: its day of the month in the outline of Kore's own
/// icons, so a day is told from a meeting at a glance.
struct DayGlyph: View {
    let day: Int
    let size: CGFloat

    /// A point of the icons' 24 grid.
    private var unit: CGFloat { size / 24 }

    var body: some View {
        RoundedRectangle(cornerRadius: 5 * unit, style: .continuous)
            .inset(by: 2.75 * unit)
            .stroke(lineWidth: (size < 20 ? 1.75 : 1.5) * unit)
            .overlay {
                Text(verbatim: "\(day)")
                    .font(.custom("InterVariable-TextSemiBold", fixedSize: 10.5 * unit))
                    .tracking(-0.42 * unit)
                    .fixedSize()
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
