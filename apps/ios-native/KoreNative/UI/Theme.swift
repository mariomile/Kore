import SwiftUI
import UIKit

/// Kore's design tokens (design-system/tokens/*.css), mirrored one to one.
/// Light values come from `:root`, dark from `.dark`. Nothing in the UI uses a
/// colour, size or radius that is not declared here.
enum Tokens {
    // MARK: Colours

    private static func themed(_ token: ColorToken) -> UIColor {
        UIColor { Palette.color(token, $0) }
    }

    static let surface = themed(.surface)
    static let surfaceApp = themed(.surfaceApp)
    static let surfaceHover = themed(.surfaceHover)
    static let surfaceActive = themed(.surfaceActive)

    static let text = themed(.text)
    static let textSecondary = themed(.textSecondary)
    static let textMuted = themed(.textMuted)

    static let accent = themed(.accent)
    /// `--accent-fill`: a solid accent block with a label on it.
    static let accentFill = themed(.accentFill)
    /// `--text-on-brand`.
    static let textOnAccent = themed(.textOnAccent)
    static let accentSoft = themed(.accentSoft)
    static let accentSoftText = themed(.accentSoftText)
    /// `--accent-mark`: a quiet line in the accent, grey when the accent is.
    static let accentMark = themed(.accentMark)
    /// The tint of a control the system draws with white on top (a calendar's
    /// day, a slider's knob, a sheet's check): near white would hide it.
    static let controlTint = UIColor { Palette.color(Appearance.isNeutral && isDark($0) ? .accentMark : .accent, $0) }
    /// The line under a link in running text: only a grey accent needs one,
    /// a hue says it by itself. Clear, not absent, so a new accent shows
    /// without styling the note again.
    static let linkUnderline = UIColor { Appearance.isNeutral ? Palette.color(.accentMark, $0) : .clear }
    /// A tag's pill: with a grey accent the resting fill, or it would read as
    /// a filter that is on.
    static let tagFill = UIColor { Palette.color(Appearance.isNeutral ? .surfaceActive : .accentSoft, $0) }
    /// A task's High flag: grey beside Medium's grey would say nothing, so it
    /// takes the red its chip already has.
    static let highPriority = UIColor { Palette.color(Appearance.isNeutral ? .danger : .accent, $0) }
    /// `--destructive` (`--danger`): only the delete action carries it.
    static let destructive = themed(.danger)
    /// A destructive action's round button: the red, softened (`--danger-soft`).
    static let destructiveSoft = themed(.dangerSoft)
    /// `--warning`: offline, needs review, a nearly full space.
    static let warning = themed(.warning)
    static let success = themed(.success)
    /// A date chip's fill (Tauri's `--text` at 7%): neutral, so the tag keeps the accent.
    static let chip = UIColor { Palette.color(.text, $0).withAlphaComponent(0.07) }
    /// The callout category hues (`--cyan-500`, `--amber-500`, `--purple-500`,
    /// `--coolgray-400`): tip and abstract, question, example, quote.
    static let cyan = rgb(0x06B6D4)
    static let amber = rgb(0xF59E0B)
    static let purple = rgb(0xA855F7)
    static let coolgray = rgb(0x9CA3AF)
    /// `--scrim`: behind a menu or modal, black in every theme, its strength
    /// an opacity step.
    static let scrim = UIColor.black
    /// The ground a What's new picture stands on; scripts/whats-new.py draws
    /// the same one into the picture (`STAGE`).
    static let stage = UIColor { $0.userInterfaceStyle == .dark ? rgb(0x27272D) : rgb(0xE8E8EB) }
    /// Ink on a scrim, white in every theme.
    static let onScrim = UIColor.white
    /// `--rule`: the theme's ink at 16%.
    static let rule = themed(.rule)
    /// `--border`: hairline dividers, the theme's ink at 7% (8% in dark).
    /// Only a table's gridlines draw it; lists separate with space.
    static let border = themed(.border)

    /// A folder card's layers (`--folder-back`, `--folder-front`,
    /// `--folder-paper`, Tauri #938): mixed from the theme's surface and
    /// ink. Light brightens toward the front; dark lifts instead.
    static let folderBack = UIColor { mixInk($0, light: 0.10, dark: 0.05) }
    static let folderFront = UIColor { mixInk($0, light: 0, dark: 0.09) }
    static let folderPaper = UIColor { mixInk($0, light: 0, dark: 0.13) }
    /// The pocket's top highlight (`--folder-pocket-shadow`'s inset line).
    static let folderPocketEdge = UIColor { isDark($0) ? UIColor.white.withAlphaComponent(0.06) : UIColor.white.withAlphaComponent(0.9) }

    private static func isDark(_ traits: UITraitCollection) -> Bool {
        (Appearance.theme.family ?? (traits.userInterfaceStyle == .dark ? .dark : .light)) == .dark
    }

    /// `color-mix(in srgb, var(--surface), var(--text) <ink>)`.
    private static func mixInk(_ traits: UITraitCollection, light: CGFloat, dark: CGFloat) -> UIColor {
        let ink = isDark(traits) ? dark : light
        var a = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), o: CGFloat(0)), b = a
        Palette.color(.surface, traits).getRed(&a.r, green: &a.g, blue: &a.b, alpha: &a.o)
        Palette.color(.text, traits).getRed(&b.r, green: &b.g, blue: &b.b, alpha: &b.o)
        return UIColor(red: a.r + (b.r - a.r) * ink, green: a.g + (b.g - a.g) * ink, blue: a.b + (b.b - a.b) * ink, alpha: 1)
    }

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

    /// Regular, or semibold for italic words inside bold ones.
    static func interItalic(_ size: CGFloat, heavy: Bool = false) -> UIFont {
        UIFont(name: heavy ? "InterVariableItalic-TextSemiBoldItalic" : "InterVariableItalic-TextItalic", size: size) ?? .italicSystemFont(ofSize: size)
    }

    static func mono(_ size: CGFloat) -> UIFont {
        .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// iPhone reading size (the Tauri app's 17px body, Plan "readable note
    /// page"), or the one picked in Settings, Editor. Editors opened after a
    /// change use the new size.
    static var bodySize: CGFloat = scaledBody()

    /// The picked size moved by the system text size (Dynamic Type), as
    /// `.body` scales: the picked size at the default setting, up to twice
    /// it at the largest accessibility sizes. Half-point steps.
    static func scaledBody(_ category: UIContentSizeCategory = UITraitCollection.current.preferredContentSizeCategory) -> CGFloat {
        let base = EditorPrefs.textSize
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: base, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        return (min(scaled, base * 2) * 2).rounded() / 2
    }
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
    static let space8: CGFloat = 32

    // MARK: Layout keylines (Apple HIG, Layout and Lists and tables)
    //
    // One margin and one set of leading edges for every list screen: a
    // card sits `screenMargin` from the screen's edge; its content starts
    // `cardPadding` in (an icon, or text with no icon); text after an icon
    // starts on `textLeading`; a section label sits on the card content's
    // edge, `sectionInset` from the screen's edge, as iOS's inset grouped lists.

    /// A card's (and any full-width content's) distance from the screen's edge.
    static let screenMargin: CGFloat = space4
    /// A card's own padding: the room a row's pressed shape keeps from its edge.
    static let cardInset: CGFloat = space1
    /// A card's content from its edge: the system's own row inset in an
    /// inset grouped list, so Kore's cards and SwiftUI's lists share one edge.
    static let cardPadding: CGFloat = space4
    /// A row's padding inside a card, so its content lands on `cardPadding`.
    static let rowPadding: CGFloat = cardPadding - cardInset
    /// The column a row's icon sits in (a tile, a disc or a glyph, centred).
    static let iconColumn: CGFloat = 24
    /// The gap between that column and the row's text.
    static let iconGap: CGFloat = space3
    /// Text after an icon, from the card's edge.
    static let textLeading: CGFloat = cardPadding + iconColumn + iconGap
    /// A section label (Pinned, a settings group) from the screen's edge.
    static let sectionInset: CGFloat = screenMargin + cardPadding
    /// The least a tappable row is tall.
    static let rowMinHeight: CGFloat = 44
    /// `--radius` (Settings, Appearance, Corners) and its ramp.
    static var radiusMd: CGFloat { max(0, Appearance.corners.radius - 2) }
    static var radiusLg: CGFloat { Appearance.corners.radius }
    static var radiusXl: CGFloat { Appearance.corners.radius + 4 }
    static var radius2xl: CGFloat { Appearance.corners.radius + 8 }

    // MARK: Motion (spacing.css)

    /// `--duration-base`.
    static let durationBase: TimeInterval = 0.15
    /// `--duration-fast`.
    static let durationFast: TimeInterval = 0.1
    /// `--ease-swift`: cubic-bezier(0.22, 1, 0.36, 1).
    static var easeSwift: UICubicTimingParameters {
        UICubicTimingParameters(controlPoint1: CGPoint(x: 0.22, y: 1), controlPoint2: CGPoint(x: 0.36, y: 1))
    }

    // MARK: Helpers

    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
}

extension Tokens.Weight {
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

extension Text.LineStyle {
    /// The line under a link in an attributed string (`Tokens.linkUnderline`).
    static let koreLink = Text.LineStyle(pattern: .solid, color: Color(token: Tokens.linkUnderline))
}

extension Font {
    static func inter(_ size: CGFloat, _ weight: Tokens.Weight = .regular) -> Font {
        Font(Tokens.inter(size, weight))
    }
}

/// Settings, Editor: the note text's size and the keyboard's help.
enum EditorPrefs {
    static let sizes: [CGFloat] = [15, 17, 19, 21]
    /// What Settings offers, named as Tauri names its three sizes.
    static let choices: [(size: CGFloat, title: String)] = [(15, "Small"), (17, "Medium"), (19, "Large")]

    static var textSize: CGFloat {
        get {
            let stored = CGFloat(UserDefaults.standard.double(forKey: "editor.textSize"))
            return sizes.contains(stored) ? stored : 17
        }
        set {
            UserDefaults.standard.set(Double(newValue), forKey: "editor.textSize")
            Tokens.bodySize = Tokens.scaledBody()
        }
    }

    /// "Show who wrote each line" (Tauri's `editorLineAuthors`), off until asked.
    static let lineAuthorsKey = "editor.lineAuthors"

    static var autocorrect: Bool {
        get { UserDefaults.standard.object(forKey: "editor.autocorrect") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "editor.autocorrect") }
    }

    static var spellCheck: Bool {
        get { UserDefaults.standard.object(forKey: "editor.spellCheck") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "editor.spellCheck") }
    }

    /// An empty note opens on one empty bullet, caret inside, like
    /// the Tauri app (`editorDefaultBullet`, on by default). The bullet is never saved
    /// on its own: the note stays empty until something is typed.
    static var startWithBullet: Bool {
        get { UserDefaults.standard.object(forKey: "editor.defaultBullet") == nil || UserDefaults.standard.bool(forKey: "editor.defaultBullet") }
        set { UserDefaults.standard.set(newValue, forKey: "editor.defaultBullet") }
    }

    /// Return at the end of a heading starts a bullet on the next line
    /// (`editorBulletAfterHeading`, on by default).
    static var bulletAfterHeading: Bool {
        get { UserDefaults.standard.object(forKey: "editor.bulletAfterHeading") == nil || UserDefaults.standard.bool(forKey: "editor.bulletAfterHeading") }
        set { UserDefaults.standard.set(newValue, forKey: "editor.bulletAfterHeading") }
    }

    /// `--` and a space write a long dash (off by default).
    static var joinsDashes: Bool {
        get { UserDefaults.standard.bool(forKey: "editor.joinsDashes") }
        set { UserDefaults.standard.set(newValue, forKey: "editor.joinsDashes") }
    }

    /// The caret glides between positions instead of jumping
    /// (`editorSmoothCaretAnimation`, on by default). Display only.
    static var smoothCaret: Bool {
        get { UserDefaults.standard.object(forKey: "editor.smoothCaret") == nil || UserDefaults.standard.bool(forKey: "editor.smoothCaret") }
        set { UserDefaults.standard.set(newValue, forKey: "editor.smoothCaret") }
    }
}

/// Select option colours, as Kore's select-colors.ts paints them: a badge is
/// the 500 hue as a wash (20% for brown, 15% otherwise) with 700 text, 300
/// in dark; a dot is the solid hue.
extension Tokens {
    private static let optionHues: [OptionColor: (dot: UInt32, light: UInt32, dark: UInt32)] = [
        .gray: (0x737373, 0x404040, 0xD4D4D4),
        .brown: (0x78716C, 0x44403C, 0xD6D3D1),
        .red: (0xEF4444, 0xB91C1C, 0xFCA5A5),
        .orange: (0xF97316, 0xC2410C, 0xFDBA74),
        .amber: (0xF59E0B, 0xB45309, 0xFCD34D),
        .green: (0x22C55E, 0x15803D, 0x86EFAC),
        .teal: (0x14B8A6, 0x0F766E, 0x5EEAD4),
        .blue: (0x3B82F6, 0x1D4ED8, 0x93C5FD),
        .violet: (0x8B5CF6, 0x6D28D9, 0xC4B5FD),
        .pink: (0xEC4899, 0xBE185D, 0xF9A8D4),
    ]

    static func optionWash(_ color: OptionColor) -> UIColor {
        rgb(color == .gray ? 0x737373 : optionHues[color]!.dot).withAlphaComponent(color == .brown ? 0.2 : 0.15)
    }

    static func optionInk(_ color: OptionColor) -> UIColor {
        let hue = optionHues[color]!
        return dynamic(light: rgb(hue.light), dark: rgb(hue.dark))
    }

    /// Tauri's dot is neutral-400 for gray, the 500 hue otherwise.
    static func optionDot(_ color: OptionColor) -> UIColor {
        rgb(color == .gray ? 0xA3A3A3 : optionHues[color]!.dot)
    }
}
