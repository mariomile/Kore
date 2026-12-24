import SwiftUI

/// Kore's switch: the system's, on the accent's fill. A grey accent fills it
/// with near white in the dark, where the system's white knob would be lost:
/// there Kore draws the same switch with a dark knob. Each app gives its own
/// colours and size (`.kore`).
struct KoreSwitchStyle: ToggleStyle {
    let fill: Color
    /// The knob on a fill too pale for a white one; nil when it never is.
    let darkKnob: Color?
    /// The system switch's size, which the drawn one takes.
    let size: @MainActor (ControlSize) -> CGSize
    /// The switch alone, when its row already shows the words.
    var isBare = false
    var flipped: @MainActor () -> Void = {}

    func makeBody(configuration: Configuration) -> some View {
        KoreSwitch(configuration: configuration, style: self)
    }
}

private struct KoreSwitch: View {
    let configuration: ToggleStyleConfiguration
    let style: KoreSwitchStyle
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .dark, let knob = style.darkKnob {
            DrawnSwitch(configuration: configuration, style: style, knob: knob)
        } else if style.isBare {
            system.labelsHidden()
        } else {
            system
        }
    }

    private var system: some View {
        Toggle(configuration).toggleStyle(.switch).tint(style.fill)
    }
}

private struct DrawnSwitch: View {
    let configuration: ToggleStyleConfiguration
    let style: KoreSwitchStyle
    let knob: Color
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The system's off track on a dark page.
    private static let offTrack = Color.white.opacity(0.16)

    var body: some View {
        Button {
            configuration.isOn.toggle()
            style.flipped()
        } label: {
            HStack(spacing: 8) {
                if !style.isBare {
                    configuration.label
                    #if !os(macOS)
                    // On the iPhone the switch stands at the row's end, on the Mac by its words.
                    Spacer(minLength: 0)
                    #endif
                }
                track
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(configuration).toggleStyle(.switch) }
    }

    private var track: some View {
        let inset: CGFloat = 2
        let size = style.size(controlSize)
        let height = size.height - inset * 2
        // The system's knob is a pill on its wide switch, a disc on the narrow one.
        let width = size.width > size.height * 1.9 ? height * 1.55 : height
        return Capsule()
            .fill(configuration.isOn ? style.fill : Self.offTrack)
            .frame(width: size.width, height: size.height)
            .decoration(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? knob : .white)
                    .frame(width: width, height: height)
                    .padding(inset)
            }
            .opacity(isEnabled ? 1 : 0.5)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: configuration.isOn)
    }
}
