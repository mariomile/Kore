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
/// Gray is Kore's own: black, white and what is in between.
enum AccentChoice: String, CaseIterable, AppearanceChoice {
    case gray, indigo, violet, purple, pink, rose, red, orange, amber, lime, green, emerald, teal, cyan, sky, blue, slate
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// What the app starts with. Every launch stores the accent, so a stored
    /// indigo doesn't say who chose it: it becomes grey once, when grey became
    /// Kore's colour, and indigo picked after that stays.
    static func starting(stored: String?, hasMovedToGray: Bool) -> AccentChoice {
        let choice = stored.flatMap(AccentChoice.init(rawValue:)) ?? .gray
        return choice == .indigo && !hasMovedToGray ? .gray : choice
    }
}

enum CornerChoice: String, CaseIterable, AppearanceChoice {
    case sharp, small, standard = "default", round
    var id: String { rawValue }
    var title: String { self == .standard ? "Default" : rawValue.capitalized }

    /// `--radius` per `data-radius` (KoreTokensGen.Corners).
    var radius: CGFloat { KoreTokensGen.Corners(rawValue: rawValue)?.radius ?? 8 }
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
    /// app rather than the default grey.
    private static let defaults = UserDefaults.standard
    private static let group = Vault.shared

    private static func stored(_ key: String) -> Any? {
        defaults.object(forKey: key) ?? group?.object(forKey: key)
    }

    static var theme = ThemeChoice(rawValue: stored("appearance.theme") as? String ?? "") ?? .system
    private static let movedToGrayKey = "appearance.movedToGray"
    static var accent = AccentChoice.starting(stored: stored("appearance.accent") as? String,
                                              hasMovedToGray: stored(movedToGrayKey) as? Bool ?? false)
    /// The accent is the text's own ink, so what a hue would say by itself (a
    /// link, today) needs a quiet mark. Space keeps its purple.
    static var isNeutral: Bool { accent == .gray && theme != .space }
    static var corners = CornerChoice(rawValue: stored("appearance.corners") as? String ?? "") ?? .standard
    static var font = FontChoice(rawValue: stored("appearance.font") as? String ?? "") ?? .sans
    static var spacing = SpacingChoice(rawValue: stored("appearance.spacing") as? String ?? "") ?? .normal
    static var haptics = stored("appearance.haptics") as? Bool ?? true

    static func save() {
        for store in [defaults, group].compactMap({ $0 }) {
            store.set(theme.rawValue, forKey: "appearance.theme")
            store.set(accent.rawValue, forKey: "appearance.accent")
            store.set(true, forKey: movedToGrayKey)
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
    case accent, accentFill, accentSoft, accentSoftText, accentMark, textOnAccent
    case border, borderStrong, rule, danger, dangerSoft, warning, success
}

/// The colours, read from the generated tokens (KoreTokensGen, design-system/tokens/colors.css).
enum Palette {
    static func ui(_ c: KoreRGBA) -> UIColor {
        UIColor(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }

    /// The theme and accent in force for these traits (`system` follows the device).
    static func palette(_ traits: UITraitCollection, theme: ThemeChoice = Appearance.theme) -> KoreTokensGen.Palette {
        let isDark = (theme.family ?? (traits.userInterfaceStyle == .dark ? .dark : .light)) == .dark
        let named: KoreTokensGen.Theme = theme == .system ? (isDark ? .dark : .light) : KoreTokensGen.Theme(rawValue: theme.rawValue) ?? .light
        return KoreTokensGen.palette(named, KoreTokensGen.Accent(rawValue: Appearance.accent.rawValue) ?? .gray)
    }

    static func color(_ token: ColorToken, _ traits: UITraitCollection) -> UIColor { ui(value(token, traits)) }

    static func value(_ token: ColorToken, _ traits: UITraitCollection) -> KoreRGBA {
        let p = palette(traits)
        let value: KoreRGBA
        switch token {
        case .surface: value = p.surface
        case .surfaceApp: value = p.surfaceApp
        case .surfaceHover: value = p.surfaceHover
        case .surfaceActive: value = p.surfaceActive
        case .text: value = p.text
        case .textSecondary: value = p.textSecondary
        case .textMuted: value = p.textMuted
        case .accent: value = p.accent
        case .accentFill: value = p.accentFill
        case .accentSoft: value = p.accentSoft
        case .accentSoftText: value = p.accentSoftText
        case .accentMark: value = p.accentMark
        case .textOnAccent: value = p.textOnBrand
        case .border: value = p.border
        case .borderStrong: value = p.borderStrong
        case .rule: value = p.rule
        case .danger: value = p.danger
        case .dangerSoft: value = p.dangerSoft
        case .warning: value = p.warning
        case .success: value = p.success
        }
        return value
    }

    /// The accent's swatch in a picker: its light-theme ink (`ACCENT_SWATCH_HEX`).
    static func swatch(_ accent: AccentChoice) -> UIColor {
        ui(KoreTokensGen.palette(.light, KoreTokensGen.Accent(rawValue: accent.rawValue) ?? .gray).accent)
    }

    /// `--rule`: the theme's own ink, faded.
    static func rule(_ traits: UITraitCollection) -> UIColor {
        color(.rule, traits)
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

    static func proseItalic(_ size: CGFloat, heavy: Bool = false) -> UIFont {
        guard Appearance.font != .sans else { return interItalic(size, heavy: heavy) }
        let base = prose(size, heavy ? .semibold : .regular)
        return base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(.traitItalic)).map { UIFont(descriptor: $0, size: size) } ?? base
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
