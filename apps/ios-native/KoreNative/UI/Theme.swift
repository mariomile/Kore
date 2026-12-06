import SwiftUI
import UIKit

/// Kore's design tokens (design-system/tokens/*.css), mirrored one to one.
/// Light values come from `:root`, dark from `.dark`. Nothing in the UI uses a
/// colour, size or radius that is not declared here.
enum Tokens {
    // MARK: Colours

    static let surface = dynamic(light: rgb(0xFFFFFF), dark: rgb(0x17171B))
    static let surfaceApp = dynamic(light: rgb(0xF7F7F8), dark: rgb(0x101013))
    static let surfaceHover = dynamic(light: ink(0.045), dark: glow(0.045))
    static let surfaceActive = dynamic(light: ink(0.06), dark: glow(0.07))

    static let text = dynamic(light: rgb(0x17181C), dark: rgb(0xEDEDF0))
    static let textSecondary = dynamic(light: rgb(0x6B6F76), dark: rgb(0x9FA1A7))
    static let textMuted = dynamic(light: rgb(0x8A8E96), dark: rgb(0x66686F))

    static let accent = dynamic(light: rgb(0x4F46E5), dark: rgb(0x7B7EF4))
    /// `--accent-fill`: a solid accent block with a label on it.
    static let accentFill = dynamic(light: rgb(0x4F46E5), dark: rgb(0x5E5CE6))
    /// `--text-on-brand`.
    static let textOnAccent = UIColor.white
    static let accentSoft = dynamic(light: rgb(0xE0E7FF), dark: UIColor(red: 123 / 255, green: 126 / 255, blue: 244 / 255, alpha: 0.16))
    static let accentSoftText = dynamic(light: rgb(0x4338CA), dark: rgb(0xA5A8F8))
    /// `--destructive` (`--danger`): only the delete action carries it.
    static let destructive = dynamic(light: rgb(0xC42020), dark: rgb(0xF87171))
    static let success = dynamic(light: rgb(0x15703A), dark: rgb(0x4ADE80))
    /// The accent glow (`--indigo-400`, `--purple-light`, `--indigo-600`,
    /// `--purple-glow`, `--indigo-300`): the chat's thinking light, the same
    /// in both themes.
    static let glow = [rgb(0x818CF8), rgb(0x9465FF), rgb(0x4F46E5), rgb(0x712FFF), rgb(0xA5B4FC)]
    /// `--scrim`: behind a menu or modal, black in every theme, its strength
    /// an opacity step.
    static let scrim = UIColor.black
    /// `--rule`: the theme's ink at 16%.
    static let rule = dynamic(light: ink(0.16), dark: UIColor(red: 237 / 255, green: 237 / 255, blue: 240 / 255, alpha: 0.16))

    // MARK: Type (Inter, the design system's only family)

    enum Weight { case regular, medium, semibold, bold }

    static func inter(_ size: CGFloat, _ weight: Weight = .regular) -> UIFont {
        let name: String
        switch weight {
        case .regular: name = "InterVariable-Text"
        case .medium: name = "InterVariable-TextMedium"
        case .semibold: name = "InterVariable-TextSemiBold"
        case .bold: name = "InterVariable-TextBold"
        }
        return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: weight.system)
    }

    static func interItalic(_ size: CGFloat) -> UIFont {
        UIFont(name: "InterVariableItalic-TextItalic", size: size) ?? .italicSystemFont(ofSize: size)
    }

    static func mono(_ size: CGFloat) -> UIFont {
        .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// iPhone reading size (the Tauri app's 17px body, Plan "readable note
    /// page"), or the one picked in Settings, Editor. Editors opened after a
    /// change use the new size.
    static var bodySize: CGFloat = EditorPrefs.textSize
    /// `--text-subject`, the note title, moving with the body size.
    static var subjectSize: CGFloat { 28 + bodySize - 17 }
    /// `--tracking-snug`, Inter's optical default, in points per point of size.
    static let trackingSnug: CGFloat = -0.011
    /// `--leading-relaxed` for prose.
    static let leadingRelaxed: CGFloat = 1.5

    // MARK: Space and shape (4px grid, house radius 8)

    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space5: CGFloat = 20
    static let space6: CGFloat = 24
    static let radiusLg: CGFloat = 8
    static let radiusXl: CGFloat = 12
    static let radius2xl: CGFloat = 16

    // MARK: Helpers

    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    /// The light theme's translucent ink, rgba(18, 19, 23, a).
    private static func ink(_ alpha: CGFloat) -> UIColor {
        UIColor(red: 18 / 255, green: 19 / 255, blue: 23 / 255, alpha: alpha)
    }

    /// The dark theme's translucent light, rgba(255, 255, 255, a).
    private static func glow(_ alpha: CGFloat) -> UIColor {
        UIColor(white: 1, alpha: alpha)
    }

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}

private extension Tokens.Weight {
    var system: UIFont.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        }
    }
}

extension Color {
    init(token: UIColor) { self.init(uiColor: token) }
}

extension Font {
    static func inter(_ size: CGFloat, _ weight: Tokens.Weight = .regular) -> Font {
        Font(Tokens.inter(size, weight))
    }
}

/// Settings, Editor: the note text's size and the keyboard's help.
enum EditorPrefs {
    static let sizes: [CGFloat] = [15, 17, 19, 21]

    static var textSize: CGFloat {
        get {
            let stored = CGFloat(UserDefaults.standard.double(forKey: "editor.textSize"))
            return sizes.contains(stored) ? stored : 17
        }
        set {
            UserDefaults.standard.set(Double(newValue), forKey: "editor.textSize")
            Tokens.bodySize = newValue
        }
    }

    static var autocorrect: Bool {
        get { UserDefaults.standard.object(forKey: "editor.autocorrect") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "editor.autocorrect") }
    }

    static var spellCheck: Bool {
        get { UserDefaults.standard.object(forKey: "editor.spellCheck") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "editor.spellCheck") }
    }
}
