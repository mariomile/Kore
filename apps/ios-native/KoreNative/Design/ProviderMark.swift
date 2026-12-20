import SwiftUI

/// A provider's own mark, tinted by the foreground style; Kore's plug for a
/// custom endpoint. Shared: the Mac's chat draws the same marks.
struct ProviderMark: View {
    let logo: String?
    var size: CGFloat = 22
    /// Draw the mark in its brand's own colours (Claude's clay, Gemini's
    /// sweep) instead of the surrounding ink: the chat's model menu.
    var brand = false

    var body: some View {
        if let logo {
            let image = Image(logo)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
            if brand, let inks = ModelSections.brandInks(logo) {
                image.foregroundStyle(LinearGradient(colors: inks.map { Color($0) }, startPoint: .topLeading, endPoint: .bottomTrailing))
            } else {
                image
            }
        } else {
            KoreIcon(name: "Plug", size: size)
        }
    }
}
