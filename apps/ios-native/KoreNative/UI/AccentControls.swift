import SwiftUI

// What the app's own controls take from the accent. Apart from `Theme.swift`
// and `Appearance.swift`, which the widgets compile without any control.

extension Appearance {
    /// The chat composer's light.
    static var glow: GlowTones {
        .of(KoreTokensGen.Accent(rawValue: accent.rawValue) ?? .gray, on: KoreTokensGen.Theme(rawValue: theme.rawValue))
    }
}

extension ToggleStyle where Self == KoreSwitchStyle {
    /// Every switch in the app wears it, inside a menu apart (a tick there).
    static var kore: KoreSwitchStyle {
        KoreSwitchStyle(fill: Color(token: Tokens.accentFill), darkKnob: Appearance.isNeutral ? Color(token: Tokens.surface) : nil,
                        size: { _ in KoreSwitchStyle.systemSize }, flipped: { Haptics.selection() })
    }
    /// The switch alone, for a row that shows the words itself.
    static var koreBare: KoreSwitchStyle {
        var style = KoreSwitchStyle.kore
        style.isBare = true
        return style
    }
}

private extension KoreSwitchStyle {
    @MainActor static let systemSize = UISwitch().intrinsicContentSize
}
