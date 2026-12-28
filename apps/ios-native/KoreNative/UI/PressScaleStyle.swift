import SwiftUI

/// A round button that gives a little under the finger.
struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.92

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.koreSnappy, value: configuration.isPressed)
    }
}
