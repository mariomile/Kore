import SwiftUI

/// Kore's motion on the Mac (docs/design.md, Motion): one curve, ease-swift;
/// 100 ms for colour and opacity, 150 ms for presses and lifts, 300 ms only
/// for layout moves. Motion runs beside the change, never in front of it: a
/// page is on screen the moment it is asked for, and the chrome around it
/// catches up within the same 150 ms.
extension MacTokens {
    /// `--duration-slow`: layout moves (a rail folding, a pill gliding far).
    static let slow = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.3)
}

/// A press: the control sinks a little while held and settles back on release.
struct KorePress: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(MacTokens.swift, value: configuration.isPressed)
    }
}

extension View {
    /// A hover or selection tone that fades in 100 ms instead of snapping.
    func toneFade<V: Equatable>(_ value: V) -> some View {
        animation(MacTokens.fast, value: value)
    }
}
