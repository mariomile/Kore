import Foundation

extension Appearance {
    /// The chat composer's light, in the accent the app wears. Here rather than
    /// in Appearance.swift, which the widgets and the share sheet compile too.
    static var glow: GlowTones {
        .of(KoreTokensGen.Accent(rawValue: accent.rawValue) ?? .indigo, on: KoreTokensGen.Theme(rawValue: theme.rawValue))
    }
}
