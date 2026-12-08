import SwiftUI
import UIKit
import WidgetKit

// Settings, Appearance (apps/desktop/src/mobile/settings-appearance-group.tsx):
// the theme, accent, corners, font, line spacing and haptics, applied to the
// design tokens. Every value below is ported from design-system/tokens
// (colors.css `data-theme` and `data-accent` scopes, spacing.css
// `data-radius`) and packages/core/src/settings/schema-appearance.ts.

/// A closed choice with a name for its picker.
protocol AppearanceChoice: Identifiable, Hashable {
    var title: String { get }
}

enum ThemeChoice: String, CaseIterable, AppearanceChoice {
    case system, light, ash, paper, dark, graphite, ink, space, midnight, codex
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Light or dark family; `system` follows the device.
    var family: ColorScheme? {
        switch self {
        case .system: nil
        case .light, .ash, .paper: .light
        default: .dark
        }
    }
}

/// The preset accents, in the picker's order (the custom hex stays on the Mac).
enum AccentChoice: String, CaseIterable, AppearanceChoice {
    case indigo, violet, purple, pink, rose, red, orange, amber, lime, green, emerald, teal, cyan, sky, blue, slate
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum CornerChoice: String, CaseIterable, AppearanceChoice {
    case sharp, small, standard = "default", round
    var id: String { rawValue }
    var title: String { self == .standard ? "Default" : rawValue.capitalized }

    /// `--radius`: 0, 0.25rem, 0.5rem (the house), 0.875rem.
    var radius: CGFloat {
        switch self {
        case .sharp: 0
        case .small: 4
        case .standard: 8
        case .round: 14
        }
    }
}

enum FontChoice: String, CaseIterable, AppearanceChoice {
    case sans, serif, system, mono
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum SpacingChoice: String, CaseIterable, AppearanceChoice {
    case compact, normal, relaxed
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// The editor's line height against the stock 1.7: 1.45, 1.7, 1.95.
    var scale: CGFloat {
        switch self {
        case .compact: 1.45 / 1.7
        case .normal: 1
        case .relaxed: 1.95 / 1.7
        }
    }
}

/// The saved choices, read by the tokens and by every haptic. Static, like
/// `EditorPrefs`; `AppearanceSignal` tells SwiftUI when one changed.
enum Appearance {
    /// The app's own defaults, and a copy in the App Group so the widgets
    /// and the share sheet paint with the accent and theme picked in the
    /// app rather than the default indigo.
    private static let defaults = UserDefaults.standard
    private static let group = Vault.shared

    private static func stored(_ key: String) -> Any? {
        defaults.object(forKey: key) ?? group?.object(forKey: key)
    }

    static var theme = ThemeChoice(rawValue: stored("appearance.theme") as? String ?? "") ?? .system
    static var accent = AccentChoice(rawValue: stored("appearance.accent") as? String ?? "") ?? .indigo
    static var corners = CornerChoice(rawValue: stored("appearance.corners") as? String ?? "") ?? .standard
    static var font = FontChoice(rawValue: stored("appearance.font") as? String ?? "") ?? .sans
    static var spacing = SpacingChoice(rawValue: stored("appearance.spacing") as? String ?? "") ?? .normal
    static var haptics = stored("appearance.haptics") as? Bool ?? true

    static func save() {
        for store in [defaults, group].compactMap({ $0 }) {
            store.set(theme.rawValue, forKey: "appearance.theme")
            store.set(accent.rawValue, forKey: "appearance.accent")
            store.set(corners.rawValue, forKey: "appearance.corners")
            store.set(font.rawValue, forKey: "appearance.font")
            store.set(spacing.rawValue, forKey: "appearance.spacing")
            store.set(haptics, forKey: "appearance.haptics")
        }
    }
}

/// Tells the views that a choice changed. A UIColor that resolves on its own
/// does not invalidate a SwiftUI view, so a change that moves colours or
/// shapes rebuilds the views that read the tokens: the Settings sheet at
/// once (`sheetRevision`), the pages under it when Settings closes
/// (`revision`), so they never jump while the sheet covers them.
@Observable
final class AppearanceSignal {
    static let shared = AppearanceSignal()

    private(set) var scheme: ColorScheme? = Appearance.theme.family
    private(set) var revision = 0
    private(set) var sheetRevision = 0
    private var pending = false

    /// The app opening copies the choices to the App Group, so one saved
    /// before the widgets read them there reaches them too.
    private init() {
        Appearance.save()
    }

    /// Saves the choices; `repaintSheet` also redraws Settings in the new colours.
    func apply(repaintSheet: Bool = false) {
        Appearance.save()
        scheme = Appearance.theme.family
        pending = true
        if repaintSheet { sheetRevision += 1 }
    }

    /// Settings closed: redraw the pages with what changed.
    func commit() {
        guard pending else { return }
        pending = false
        revision += 1
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - Palette

enum ColorToken {
    case surface, surfaceApp, surfaceHover, surfaceActive
    case text, textSecondary, textMuted
    case accent, accentFill, accentSoft, accentSoftText, textOnAccent
}

enum Palette {
    private static func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }

    /// `:root` and `.dark`.
    private static let light: [ColorToken: UIColor] = [
        .surface: c(0xFFFFFF), .surfaceApp: c(0xF7F7F8),
        .surfaceHover: c(0x121317, 0.045), .surfaceActive: c(0x121317, 0.06),
        .text: c(0x17181C), .textSecondary: c(0x6B6F76), .textMuted: c(0x8A8E96),
        .accent: c(0x4F46E5), .accentFill: c(0x4F46E5), .accentSoft: c(0xE0E7FF), .accentSoftText: c(0x4338CA),
        .textOnAccent: c(0xFFFFFF),
    ]
    private static let dark: [ColorToken: UIColor] = [
        .surface: c(0x17171B), .surfaceApp: c(0x101013),
        .surfaceHover: c(0xFFFFFF, 0.045), .surfaceActive: c(0xFFFFFF, 0.07),
        .text: c(0xEDEDF0), .textSecondary: c(0x9FA1A7), .textMuted: c(0x66686F),
        .accent: c(0x7B7EF4), .accentFill: c(0x5E5CE6), .accentSoft: c(0x7B7EF4, 0.16), .accentSoftText: c(0xA5A8F8),
        .textOnAccent: c(0xFFFFFF),
    ]

    /// `:root[data-theme]`: what each pinned theme changes.
    private static func variant(_ theme: ThemeChoice) -> [ColorToken: UIColor] {
        switch theme {
        case .ash:
            [.surface: c(0xFFFFFF), .surfaceApp: c(0xF6F6F7), .surfaceHover: c(0x17171A, 0.05), .surfaceActive: c(0x17171A, 0.08),
             .text: c(0x17171A), .textSecondary: c(0x5C5C63), .textMuted: c(0x8C8C94)]
        case .paper:
            [.surface: c(0xFDFBF6), .surfaceApp: c(0xFAF6ED), .surfaceHover: c(0xD6C8AF, 0.28), .surfaceActive: c(0xD6C8AF, 0.28),
             .text: c(0x3C3527), .textSecondary: c(0x7A6E5A), .textMuted: c(0x978A73)]
        case .graphite:
            [.surface: c(0x1F1F1F), .surfaceApp: c(0x171717), .surfaceHover: c(0xFFFFFF, 0.055), .surfaceActive: c(0xFFFFFF, 0.085),
             .text: c(0xE8E8E8), .textSecondary: c(0xA1A1A1), .textMuted: c(0x6E6E6E)]
        case .ink:
            [.surface: c(0x201D19), .surfaceApp: c(0x16130F), .surfaceHover: c(0xF0E2C8, 0.06), .surfaceActive: c(0xF0E2C8, 0.1),
             .text: c(0xF0E6D4), .textSecondary: c(0xB3A690), .textMuted: c(0x7D7263)]
        case .space:
            [.surface: c(0x0B0A1F), .surfaceApp: c(0x030014), .surfaceHover: c(0x9465FF, 0.09), .surfaceActive: c(0x9465FF, 0.14),
             .text: c(0xF4F0FF), .textSecondary: c(0xF4F0FF, 0.6), .textMuted: c(0xF4F0FF, 0.38),
             .accent: c(0x9465FF), .accentFill: c(0x712FFF), .accentSoft: c(0x712FFF, 0.28), .accentSoftText: c(0xCFB8FF)]
        case .midnight:
            [.surface: c(0x0A0A0A), .surfaceApp: c(0x000000), .surfaceHover: c(0xFFFFFF, 0.06), .surfaceActive: c(0xFFFFFF, 0.09),
             .text: c(0xECECEC), .textSecondary: c(0x9C9C9C), .textMuted: c(0x6E6E6E)]
        case .codex:
            [.surface: c(0x060606), .surfaceApp: c(0x060606), .surfaceHover: c(0x1B1B1B), .surfaceActive: c(0x1B1B1B),
             .text: c(0xEDEDED), .textSecondary: c(0x9E9E9E), .textMuted: c(0x686868)]
        case .system, .light, .dark:
            [:]
        }
    }

    /// `:root[data-accent]` and `:root.dark[data-accent]`: accent, soft, soft text.
    private typealias Ink = (accent: UIColor, soft: UIColor, softText: UIColor)
    private static func accents(_ accent: AccentChoice, dark isDark: Bool) -> Ink? {
        func ink(_ a: UInt32, _ soft: UIColor, _ text: UInt32) -> Ink { (c(a), soft, c(text)) }
        switch (accent, isDark) {
        case (.indigo, _): return nil
        case (.violet, false): return ink(0x7C3AED, c(0xEDE9FE), 0x6D28D9)
        case (.violet, true): return ink(0x8B5CF6, c(0x4C1D95, 0.55), 0xDDD6FE)
        case (.purple, false): return ink(0x9333EA, c(0xF3E8FF), 0x7E22CE)
        case (.purple, true): return ink(0xA855F7, c(0x581C87, 0.55), 0xE9D5FF)
        case (.pink, false): return ink(0xDB2777, c(0xFCE7F3), 0xBE185D)
        case (.pink, true): return ink(0xEC4899, c(0x831843, 0.55), 0xFBCFE8)
        case (.rose, false): return ink(0xE11D48, c(0xFFE4E6), 0xBE123C)
        case (.rose, true): return ink(0xF43F5E, c(0x881337, 0.55), 0xFECDD3)
        case (.red, false): return ink(0xDC2626, c(0xFEE2E2), 0xB91C1C)
        case (.red, true): return ink(0xEF4444, c(0x7F1D1D, 0.55), 0xFECACA)
        case (.orange, false): return ink(0xEA580C, c(0xFFEDD5), 0xC2410C)
        case (.orange, true): return ink(0xF97316, c(0x7C2D12, 0.6), 0xFED7AA)
        case (.amber, false): return ink(0xD97706, c(0xFEF3C7), 0xB45309)
        case (.amber, true): return ink(0xF59E0B, c(0x78350F, 0.55), 0xFDE68A)
        case (.lime, false): return ink(0x65A30D, c(0xECFCCB), 0x4D7C0F)
        case (.lime, true): return ink(0x84CC16, c(0x365314, 0.6), 0xD9F99D)
        case (.green, false): return ink(0x059669, c(0xD1FAE5), 0x047857)
        case (.green, true): return ink(0x10B981, c(0x064E3B, 0.6), 0xA7F3D0)
        case (.emerald, false): return ink(0x10B981, c(0xD1FAE5), 0x047857)
        case (.emerald, true): return ink(0x34D399, c(0x064E3B, 0.6), 0xA7F3D0)
        case (.teal, false): return ink(0x0D9488, c(0xCCFBF1), 0x0F766E)
        case (.teal, true): return ink(0x14B8A6, c(0x134E4A, 0.6), 0x99F6E4)
        case (.cyan, false): return ink(0x0891B2, c(0xCFFAFE), 0x0E7490)
        case (.cyan, true): return ink(0x22D3EE, c(0x164E63, 0.6), 0xA5F3FC)
        case (.sky, false): return ink(0x0284C7, c(0xE0F2FE), 0x0369A1)
        case (.sky, true): return ink(0x38BDF8, c(0x0C4A6E, 0.6), 0xBAE6FD)
        case (.blue, false): return ink(0x2563EB, c(0xDBEAFE), 0x1D4ED8)
        case (.blue, true): return ink(0x3B82F6, c(0x1E3A8A, 0.55), 0xBFDBFE)
        case (.slate, false): return ink(0x475569, c(0xE2E8F0), 0x334155)
        case (.slate, true): return ink(0x94A3B8, c(0x334155, 0.6), 0xE2E8F0)
        }
    }

    /// `--text-on-brand`: near-black where white would not clear 4.5:1.
    private static func darkLabel(_ accent: AccentChoice, dark isDark: Bool) -> Bool {
        if accent == .indigo { return false }
        if isDark { return true }
        return [.teal, .green, .amber, .orange, .lime, .emerald, .cyan, .sky].contains(accent)
    }

    static func color(_ token: ColorToken, _ traits: UITraitCollection) -> UIColor {
        let theme = Appearance.theme
        let isDark = (theme.family ?? (traits.userInterfaceStyle == .dark ? .dark : .light)) == .dark
        let accent = Appearance.accent

        if let ink = accents(accent, dark: isDark) {
            switch token {
            case .accent, .accentFill: return ink.accent
            case .accentSoft: return ink.soft
            case .accentSoftText: return ink.softText
            case .textOnAccent: return darkLabel(accent, dark: isDark) ? c(0x0B0B0E) : c(0xFFFFFF)
            default: break
            }
        }
        if let value = variant(theme)[token] { return value }
        return (isDark ? dark : light)[token]!
    }

    /// The accent's swatch in a picker: its light-theme ink (`ACCENT_SWATCH_HEX`).
    static func swatch(_ accent: AccentChoice) -> UIColor {
        accents(accent, dark: false)?.accent ?? c(0x4F46E5)
    }

    /// A theme's page and ink, for its chip in the picker; `system` shows the device's.
    static func preview(_ theme: ThemeChoice, _ traits: UITraitCollection) -> (page: UIColor, ink: UIColor) {
        let isDark = (theme.family ?? (traits.userInterfaceStyle == .dark ? .dark : .light)) == .dark
        let base = isDark ? dark : light
        let over = variant(theme)
        return (over[.surfaceApp] ?? base[.surfaceApp]!, over[.text] ?? base[.text]!)
    }

    /// `--rule`: the theme's own ink, faded.
    static func rule(_ traits: UITraitCollection) -> UIColor {
        color(.text, traits).withAlphaComponent(0.16)
    }
}

// MARK: - Note text

extension Tokens {
    /// The note's own face (Settings, Appearance, Font); chrome stays Inter.
    static func prose(_ size: CGFloat, _ weight: Weight = .regular) -> UIFont {
        switch Appearance.font {
        case .sans: return inter(size, weight)
        case .mono: return mono(size)
        case .system: return .systemFont(ofSize: size, weight: weight.system)
        case .serif:
            let base = UIFont.systemFont(ofSize: size, weight: weight.system)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        }
    }

    static func proseItalic(_ size: CGFloat) -> UIFont {
        guard Appearance.font != .sans else { return interItalic(size) }
        let base = prose(size)
        return base.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: size) } ?? base
    }

    /// A paragraph's line-height multiple, opened or tightened by Line spacing.
    static func lineHeight(_ multiple: CGFloat) -> CGFloat { multiple * Appearance.spacing.scale }
}

/// Rebuilds a view hosted inside UIKit (the editor's header and footer) when
/// the appearance changes: those hosts outlive the SwiftUI rebuild that
/// repaints the pages, so they would keep the old accent and corners.
private struct AppearanceRepaint: ViewModifier {
    @State private var signal = AppearanceSignal.shared

    func body(content: Content) -> some View {
        content.id(signal.revision)
    }
}

extension View {
    func repaintsWithAppearance() -> some View {
        modifier(AppearanceRepaint())
    }
}
