import SwiftUI

/// A round button that gives a little under the finger.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.koreSnappy, value: configuration.isPressed)
    }
}
