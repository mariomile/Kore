import SwiftUI

/// The picture beside a step of the AI: the connector's own logo, else Kore's icon.
struct ToolGlyph: View {
    let icon: String
    let logo: String?
    let size: CGFloat

    var body: some View {
        if let logo {
            // A mark is drawn to its edges, where an icon keeps some air.
            Image(logo).resizable().scaledToFit()
                .frame(width: size * 0.86, height: size * 0.86)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            KoreIcon(name: icon, size: size)
        }
    }
}
