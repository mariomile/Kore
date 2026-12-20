import SwiftUI

extension Color {
    /// An sRGB colour from `0xRRGGBB`: for colours that are not Kore's own
    /// tokens, such as a provider logo's brand ink.
    init(rgb hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
