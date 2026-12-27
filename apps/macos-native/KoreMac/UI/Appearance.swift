import AppKit
import SwiftUI

/// Settings > Appearance (Tauri's appearance-section.tsx): the theme, the
/// accent, Kore's grey or one of sixteen hues (design-system/tokens/colors.css, the
/// `data-accent` blocks, light and dark), and the note text size
/// (`editorTextSize`: small 16, medium 18, large 20, a step above the Tauri app).
enum KoreTheme: String, CaseIterable, Identifiable {
    // Ordered as Tauri lists them: the OS default, then light to dark.
    case system, light, ash, paper, dark, graphite, ink, space, midnight, codex
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    /// The glyph on its card (appearance-section.tsx THEME_OPTIONS).
    var icon: String {
        switch self {
        case .system: "Monitor"
        case .light: "Sun"
        case .ash: "SunDim"
        case .paper: "Notebook"
        case .dark: "Sym-moon"
        case .graphite, .codex: "Circle"
        case .ink: "Book"
        case .space: "Sparkles"
        case .midnight: "Sym-moon-stars"
        }
    }

    /// What "Toggle theme" goes to: any dark scheme to Light, any light one
    /// to Dark; System by what macOS shows now (Tauri's toggleTheme).
    func toggled(systemDark: Bool) -> KoreTheme { isDark ?? systemDark ? .light : .dark }

    /// Light family or dark family; nil follows macOS.
    var isDark: Bool? {
        switch self {
        case .system: nil
        case .light, .ash, .paper: false
        default: true
        }
    }

    private static func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// What the variant changes on its family (colors.css `:root[data-theme]`).
    var inks: [MacTokens.Ink: NSColor]? {
        switch self {
        case .system, .light, .dark: nil
        case .ash: [.surface: Self.c(0xFFFFFF), .surfaceApp: Self.c(0xF6F6F7), .surfaceHover: Self.c(0x17171A, 0.05), .surfaceActive: Self.c(0x17171A, 0.08),
                    .text: Self.c(0x17171A), .textSecondary: Self.c(0x5C5C63), .textMuted: Self.c(0x8C8C94)]
        case .paper: [.surface: Self.c(0xFDFBF6), .surfaceApp: Self.c(0xFAF6ED), .surfaceHover: Self.c(0xD6C8AF, 0.28), .surfaceActive: Self.c(0xD6C8AF, 0.28),
                      .text: Self.c(0x3C3527), .textSecondary: Self.c(0x7A6E5A), .textMuted: Self.c(0x978A73)]
        case .graphite: [.surface: Self.c(0x1F1F1F), .surfaceApp: Self.c(0x171717), .surfaceHover: Self.c(0xFFFFFF, 0.055), .surfaceActive: Self.c(0xFFFFFF, 0.085),
                         .text: Self.c(0xE8E8E8), .textSecondary: Self.c(0xA1A1A1), .textMuted: Self.c(0x6E6E6E)]
        case .ink: [.surface: Self.c(0x201D19), .surfaceApp: Self.c(0x16130F), .surfaceHover: Self.c(0xF0E2C8, 0.06), .surfaceActive: Self.c(0xF0E2C8, 0.1),
                    .text: Self.c(0xF0E6D4), .textSecondary: Self.c(0xB3A690), .textMuted: Self.c(0x7D7263)]
        case .space: [.surface: Self.c(0x0B0A1F), .surfaceApp: Self.c(0x030014), .surfaceHover: Self.c(0x9465FF, 0.09), .surfaceActive: Self.c(0x9465FF, 0.14),
                      .text: Self.c(0xF4F0FF), .textSecondary: Self.c(0xF4F0FF, 0.6), .textMuted: Self.c(0xF4F0FF, 0.38),
                      // Space keeps its own purple unless another accent is chosen.
                      .accent: Self.c(0x9465FF), .accentFill: Self.c(0x712FFF), .accentSoft: Self.c(0x712FFF, 0.28), .accentSoftText: Self.c(0xCFB8FF),
                      .textOnAccent: Self.c(0xFFFFFF)]
        case .midnight: [.surface: Self.c(0x0A0A0A), .surfaceApp: Self.c(0x000000), .surfaceHover: Self.c(0xFFFFFF, 0.06), .surfaceActive: Self.c(0xFFFFFF, 0.09),
                         .text: Self.c(0xECECEC), .textSecondary: Self.c(0x9C9C9C), .textMuted: Self.c(0x6E6E6E)]
        case .codex: [.surface: Self.c(0x060606), .surfaceApp: Self.c(0x060606), .surfaceHover: Self.c(0x1B1B1B), .surfaceActive: Self.c(0x1B1B1B),
                      .text: Self.c(0xEDEDED), .textSecondary: Self.c(0x9E9E9E), .textMuted: Self.c(0x686868)]
        }
    }
}

enum KoreAccent: String, CaseIterable, Identifiable {
    /// Kore's own: black, white and what is in between.
    case gray
    case indigo, violet, purple, pink, rose, red, orange, amber, lime, green, emerald, teal, cyan, sky, blue, slate
    /// A colour picked by hand (Tauri's Custom): its inks are derived from it.
    case custom
    var id: String { rawValue }
    /// Kore's grey and the sixteen hand-tuned hues.
    static var presets: [KoreAccent] { allCases.filter { $0 != .custom } }
    var label: String { rawValue.capitalized }

    private static func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// The accent inks this accent replaces; nil for indigo, which keeps
    /// each theme's own stock accent, and for grey, which is each theme's
    /// own text (MacTokens derives it).
    func inks(dark: Bool) -> [MacTokens.Ink: NSColor]? {
        switch (self, dark) {
        case (.gray, _), (.indigo, _): nil
        case (.custom, _): MacAppearance.customInks(dark: dark)
        case (.violet, false): [.accent: Self.c(0x7C3AED), .accentFill: Self.c(0x7C3AED), .accentSoft: Self.c(0xEDE9FE), .accentSoftText: Self.c(0x6D28D9), .textOnAccent: Self.c(0xFFFFFF)]
        case (.violet, true): [.accent: Self.c(0x8B5CF6), .accentFill: Self.c(0x8B5CF6), .accentSoft: Self.c(0x4C1D95, 0.55), .accentSoftText: Self.c(0xDDD6FE), .textOnAccent: Self.c(0x0B0B0E)]
        case (.purple, false): [.accent: Self.c(0x9333EA), .accentFill: Self.c(0x9333EA), .accentSoft: Self.c(0xF3E8FF), .accentSoftText: Self.c(0x7E22CE), .textOnAccent: Self.c(0xFFFFFF)]
        case (.purple, true): [.accent: Self.c(0xA855F7), .accentFill: Self.c(0xA855F7), .accentSoft: Self.c(0x581C87, 0.55), .accentSoftText: Self.c(0xE9D5FF), .textOnAccent: Self.c(0x0B0B0E)]
        case (.pink, false): [.accent: Self.c(0xDB2777), .accentFill: Self.c(0xDB2777), .accentSoft: Self.c(0xFCE7F3), .accentSoftText: Self.c(0xBE185D), .textOnAccent: Self.c(0xFFFFFF)]
        case (.pink, true): [.accent: Self.c(0xEC4899), .accentFill: Self.c(0xEC4899), .accentSoft: Self.c(0x831843, 0.55), .accentSoftText: Self.c(0xFBCFE8), .textOnAccent: Self.c(0x0B0B0E)]
        case (.rose, false): [.accent: Self.c(0xE11D48), .accentFill: Self.c(0xE11D48), .accentSoft: Self.c(0xFFE4E6), .accentSoftText: Self.c(0xBE123C), .textOnAccent: Self.c(0xFFFFFF)]
        case (.rose, true): [.accent: Self.c(0xF43F5E), .accentFill: Self.c(0xF43F5E), .accentSoft: Self.c(0x881337, 0.55), .accentSoftText: Self.c(0xFECDD3), .textOnAccent: Self.c(0x0B0B0E)]
        case (.red, false): [.accent: Self.c(0xDC2626), .accentFill: Self.c(0xDC2626), .accentSoft: Self.c(0xFEE2E2), .accentSoftText: Self.c(0xB91C1C), .textOnAccent: Self.c(0xFFFFFF)]
        case (.red, true): [.accent: Self.c(0xEF4444), .accentFill: Self.c(0xEF4444), .accentSoft: Self.c(0x7F1D1D, 0.55), .accentSoftText: Self.c(0xFECACA), .textOnAccent: Self.c(0x0B0B0E)]
        case (.orange, false): [.accent: Self.c(0xEA580C), .accentFill: Self.c(0xEA580C), .accentSoft: Self.c(0xFFEDD5), .accentSoftText: Self.c(0xC2410C), .textOnAccent: Self.c(0x0B0B0E)]
        case (.orange, true): [.accent: Self.c(0xF97316), .accentFill: Self.c(0xF97316), .accentSoft: Self.c(0x7C2D12, 0.6), .accentSoftText: Self.c(0xFED7AA), .textOnAccent: Self.c(0x0B0B0E)]
        case (.amber, false): [.accent: Self.c(0xD97706), .accentFill: Self.c(0xD97706), .accentSoft: Self.c(0xFEF3C7), .accentSoftText: Self.c(0xB45309), .textOnAccent: Self.c(0x0B0B0E)]
        case (.amber, true): [.accent: Self.c(0xF59E0B), .accentFill: Self.c(0xF59E0B), .accentSoft: Self.c(0x78350F, 0.55), .accentSoftText: Self.c(0xFDE68A), .textOnAccent: Self.c(0x0B0B0E)]
        case (.lime, false): [.accent: Self.c(0x65A30D), .accentFill: Self.c(0x65A30D), .accentSoft: Self.c(0xECFCCB), .accentSoftText: Self.c(0x4D7C0F), .textOnAccent: Self.c(0x0B0B0E)]
        case (.lime, true): [.accent: Self.c(0x84CC16), .accentFill: Self.c(0x84CC16), .accentSoft: Self.c(0x365314, 0.6), .accentSoftText: Self.c(0xD9F99D), .textOnAccent: Self.c(0x0B0B0E)]
        case (.green, false): [.accent: Self.c(0x059669), .accentFill: Self.c(0x059669), .accentSoft: Self.c(0xD1FAE5), .accentSoftText: Self.c(0x047857), .textOnAccent: Self.c(0x0B0B0E)]
        case (.green, true): [.accent: Self.c(0x10B981), .accentFill: Self.c(0x10B981), .accentSoft: Self.c(0x064E3B, 0.6), .accentSoftText: Self.c(0xA7F3D0), .textOnAccent: Self.c(0x0B0B0E)]
        case (.emerald, false): [.accent: Self.c(0x10B981), .accentFill: Self.c(0x10B981), .accentSoft: Self.c(0xD1FAE5), .accentSoftText: Self.c(0x047857), .textOnAccent: Self.c(0x0B0B0E)]
        case (.emerald, true): [.accent: Self.c(0x34D399), .accentFill: Self.c(0x34D399), .accentSoft: Self.c(0x064E3B, 0.6), .accentSoftText: Self.c(0xA7F3D0), .textOnAccent: Self.c(0x0B0B0E)]
        case (.teal, false): [.accent: Self.c(0x0D9488), .accentFill: Self.c(0x0D9488), .accentSoft: Self.c(0xCCFBF1), .accentSoftText: Self.c(0x0F766E), .textOnAccent: Self.c(0x0B0B0E)]
        case (.teal, true): [.accent: Self.c(0x14B8A6), .accentFill: Self.c(0x14B8A6), .accentSoft: Self.c(0x134E4A, 0.6), .accentSoftText: Self.c(0x99F6E4), .textOnAccent: Self.c(0x0B0B0E)]
        case (.cyan, false): [.accent: Self.c(0x0891B2), .accentFill: Self.c(0x0891B2), .accentSoft: Self.c(0xCFFAFE), .accentSoftText: Self.c(0x0E7490), .textOnAccent: Self.c(0x0B0B0E)]
        case (.cyan, true): [.accent: Self.c(0x22D3EE), .accentFill: Self.c(0x22D3EE), .accentSoft: Self.c(0x164E63, 0.6), .accentSoftText: Self.c(0xA5F3FC), .textOnAccent: Self.c(0x0B0B0E)]
        case (.sky, false): [.accent: Self.c(0x0284C7), .accentFill: Self.c(0x0284C7), .accentSoft: Self.c(0xE0F2FE), .accentSoftText: Self.c(0x0369A1), .textOnAccent: Self.c(0x0B0B0E)]
        case (.sky, true): [.accent: Self.c(0x38BDF8), .accentFill: Self.c(0x38BDF8), .accentSoft: Self.c(0x0C4A6E, 0.6), .accentSoftText: Self.c(0xBAE6FD), .textOnAccent: Self.c(0x0B0B0E)]
        case (.blue, false): [.accent: Self.c(0x2563EB), .accentFill: Self.c(0x2563EB), .accentSoft: Self.c(0xDBEAFE), .accentSoftText: Self.c(0x1D4ED8), .textOnAccent: Self.c(0xFFFFFF)]
        case (.blue, true): [.accent: Self.c(0x3B82F6), .accentFill: Self.c(0x3B82F6), .accentSoft: Self.c(0x1E3A8A, 0.55), .accentSoftText: Self.c(0xBFDBFE), .textOnAccent: Self.c(0x0B0B0E)]
        case (.slate, false): [.accent: Self.c(0x475569), .accentFill: Self.c(0x475569), .accentSoft: Self.c(0xE2E8F0), .accentSoftText: Self.c(0x334155), .textOnAccent: Self.c(0xFFFFFF)]
        case (.slate, true): [.accent: Self.c(0x94A3B8), .accentFill: Self.c(0x94A3B8), .accentSoft: Self.c(0x334155, 0.6), .accentSoftText: Self.c(0xE2E8F0), .textOnAccent: Self.c(0x0B0B0E)]
        }
    }

    private static let table: [String: [MacTokens.Ink: NSColor]] = {
        var all: [String: [MacTokens.Ink: NSColor]] = [:]
        for accent in presets {
            for dark in [false, true] { if let inks = accent.inks(dark: dark) { all["\(accent.rawValue)\(dark)"] = inks } }
        }
        return all
    }()

    /// The override for `ink`, built once (colours resolve on every draw).
    static func ink(_ ink: MacTokens.Ink, accent: KoreAccent, dark: Bool) -> NSColor? {
        switch accent {
        case .gray, .indigo: nil
        case .custom: MacAppearance.customInks(dark: dark)[ink]
        default: table["\(accent.rawValue)\(dark)"]?[ink]
        }
    }

    /// The chat composer's light; a colour picked by hand has no brighter
    /// tone of its own, so one is mixed.
    var glow: GlowTones {
        if let accent = KoreTokensGen.Accent(rawValue: rawValue) { return .of(accent, on: KoreTokensGen.Theme(rawValue: UserDefaults.standard.string(forKey: MacAppearance.themeKey) ?? "")) }
        let base = MacAppearance.customInks(dark: true)[.accent] ?? Self.c(0x4F46E5)
        return GlowTones(accent: Color(nsColor: base), bright: Color(nsColor: AccentMix.mix(base, toward: .white, 0.25)))
    }

    /// The swatch: the light accent (grey draws its own, `GraySwatch`).
    var swatch: Color { Color(nsColor: inks(dark: false)?[.accent] ?? Self.c(0x4F46E5)) }
}

enum NoteTextSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// Prose size; headings keep their steps above it.
    var scale: CGFloat {
        switch self {
        case .small: 1
        case .medium: MacTokens.textLg / MacTokens.textBase
        case .large: MacTokens.textXl / MacTokens.textBase
        }
    }
}

/// The stored choices, read by the tokens and the editor, and their effect.
@MainActor
enum MacAppearance {
    static let themeKey = "kore.mac.theme"
    nonisolated static let accentKey = "kore.mac.accent"
    static let textSizeKey = "kore.mac.noteTextSize"
    static let fullWidthKey = "kore.mac.fullWidth"
    static let spellKey = "kore.mac.spellCheck"
    /// The custom accent as `#rrggbb` (Tauri's customAccentColor).
    nonisolated static let customAccentKey = "kore.mac.customAccent"
    nonisolated static let customAccentDefault = "#4f46e5"

    nonisolated static let movedToGrayKey = "kore.mac.movedToGray"

    nonisolated static func storedAccent(_ defaults: UserDefaults) -> KoreAccent {
        KoreAccent(rawValue: defaults.string(forKey: accentKey) ?? "") ?? .gray
    }

    /// The accent the app starts with. An indigo stored before grey became
    /// Kore's colour turns grey once; indigo picked after that stays.
    nonisolated static func startingAccent(_ defaults: UserDefaults) -> KoreAccent {
        if !defaults.bool(forKey: movedToGrayKey) {
            if storedAccent(defaults) == .indigo { defaults.removeObject(forKey: accentKey) }
            defaults.set(true, forKey: movedToGrayKey)
        }
        return storedAccent(defaults)
    }

    /// The accent is the text's own ink, so what a hue would say by itself (a
    /// link, today) needs a quiet mark. Space keeps its purple.
    nonisolated static var isNeutral: Bool { accent == .gray && schemeInks?[.accent] == nil }

    /// Read on every colour resolve, so it is a plain static, not a lookup.
    /// The colour scheme's own inks, read on every colour resolve.
    nonisolated(unsafe) static var schemeInks = (KoreTheme(rawValue: UserDefaults.standard.string(forKey: themeKey) ?? "") ?? .system).inks
    nonisolated(unsafe) static var accent = startingAccent(.standard)
    nonisolated(unsafe) static var textScale = (NoteTextSize(rawValue: UserDefaults.standard.string(forKey: textSizeKey) ?? "") ?? .medium).scale
    static var fullWidth: Bool { UserDefaults.standard.bool(forKey: fullWidthKey) }

    /// Puts the stored theme on the app (nil follows macOS).
    static func applyTheme() {
        let theme = KoreTheme(rawValue: UserDefaults.standard.string(forKey: themeKey) ?? "") ?? .system
        schemeInks = theme.inks
        NSApp.appearance = theme.isDark.map { NSAppearance(named: $0 ? .darkAqua : .aqua)! }
        MacInks.shared.changed()
    }

    /// The generated tokens of the theme and accent in force, for what leaves
    /// the app (an exported page). A colour picked by hand has no set of its own.
    static var palette: KoreTokensGen.Palette {
        let stored = KoreTokensGen.Theme(rawValue: UserDefaults.standard.string(forKey: themeKey) ?? "")
        return KoreTokensGen.palette(stored ?? (showsDark ? .dark : .light), KoreTokensGen.Accent(rawValue: accent.rawValue) ?? .gray)
    }

    private static var showsDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// Light to dark or back, from the palette or the View menu.
    static func toggleTheme() {
        let theme = KoreTheme(rawValue: UserDefaults.standard.string(forKey: themeKey) ?? "") ?? .system
        UserDefaults.standard.set(theme.toggled(systemDark: showsDark).rawValue, forKey: themeKey)
        applyTheme()
    }

    /// After an accent change: every view draws again in place (MacInks).
    static func accentChanged() {
        accent = storedAccent(.standard)
        customCache = nil
        MacInks.shared.changed()
    }

    nonisolated(unsafe) private static var customCache: (light: [MacTokens.Ink: NSColor], dark: [MacTokens.Ink: NSColor])?

    /// The custom accent's inks, derived once per pick (accent-color.ts
    /// deriveAccentTokens): the colour itself, a translucent wash stronger in
    /// dark, and a wash text darkened on light and lightened on dark.
    nonisolated static func customInks(dark: Bool) -> [MacTokens.Ink: NSColor] {
        if let customCache { return dark ? customCache.dark : customCache.light }
        let hex = UserDefaults.standard.string(forKey: customAccentKey) ?? customAccentDefault
        let base = AccentMix.color(hex) ?? AccentMix.color(customAccentDefault)!
        func inks(_ dark: Bool) -> [MacTokens.Ink: NSColor] {
            [.accent: base, .accentFill: base,
             .accentSoft: base.withAlphaComponent(dark ? 0.28 : 0.16),
             .accentSoftText: AccentMix.mix(base, toward: dark ? .white : .black, dark ? 0.55 : 0.3),
             .textOnAccent: AccentMix.luminance(base) > 0.45 ? NSColor(srgbRed: 0x0B / 255, green: 0x0B / 255, blue: 0x0E / 255, alpha: 1) : .white]
        }
        let made = (light: inks(false), dark: inks(true))
        customCache = made
        return dark ? made.dark : made.light
    }

    /// After a size, width or writing change the open pages are built again
    /// with it (RootView keys its tree on this): their text is laid out anew.
    static func changed() {
        accent = storedAccent(.standard)
        textScale = (NoteTextSize(rawValue: UserDefaults.standard.string(forKey: textSizeKey) ?? "") ?? .medium).scale
        resetNoteFonts()
        MacInks.shared.changed()
        NotificationCenter.default.post(name: .koreAppearanceChanged, object: nil)
    }
}

extension Notification.Name {
    static let koreAppearanceChanged = Notification.Name("kore.mac.appearanceChanged")
}

/// sRGB arithmetic for the custom accent (accent-color.ts).
enum AccentMix {
    static func color(_ hex: String) -> NSColor? {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).lowercased()
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    static func mix(_ color: NSColor, toward target: NSColor, _ amount: CGFloat) -> NSColor {
        let a = color.usingColorSpace(.sRGB) ?? color, b = target.usingColorSpace(.sRGB) ?? target
        func lerp(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * amount }
        return NSColor(srgbRed: lerp(a.redComponent, b.redComponent), green: lerp(a.greenComponent, b.greenComponent), blue: lerp(a.blueComponent, b.blueComponent), alpha: 1)
    }

    /// Relative luminance (WCAG), to pick the text that sits on the accent.
    static func luminance(_ color: NSColor) -> CGFloat {
        let c = color.usingColorSpace(.sRGB) ?? color
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }
}
