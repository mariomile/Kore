import AppKit
import SwiftUI

/// Kore's design tokens (design-system/tokens/*.css) for the Mac, one to one
/// with the Tauri app's Mac sizes: chrome 12 to 14 pt, prose 16 pt at a 1.7
/// line, note title 28 pt (`--text-subject`). Light values are `:root`, dark
/// `.dark`. Nothing in the Mac UI uses a colour, size or radius not declared
/// here (the iPhone's `Tokens` is UIKit; this is its AppKit twin).
enum MacTokens {
    // MARK: Colours

    enum Ink { case surface, surfaceApp, surfaceHover, surfaceActive, text, textSecondary, textMuted, accent, accentFill, accentSoft, accentSoftText, accentMark, linkUnderline, textOnAccent }

    private static func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    private static let light: [Ink: NSColor] = [
        .surface: c(0xFFFFFF), .surfaceApp: c(0xF7F7F8),
        .surfaceHover: c(0x121317, 0.045), .surfaceActive: c(0x121317, 0.06),
        .text: c(0x17181C), .textSecondary: c(0x6B6F76), .textMuted: c(0x8A8E96),
        .accent: c(0x4F46E5), .accentFill: c(0x4F46E5), .accentSoft: c(0xE0E7FF), .accentSoftText: c(0x4338CA),
        .textOnAccent: c(0xFFFFFF),
    ]
    private static let dark: [Ink: NSColor] = [
        .surface: c(0x17171B), .surfaceApp: c(0x101013),
        .surfaceHover: c(0xFFFFFF, 0.045), .surfaceActive: c(0xFFFFFF, 0.07),
        .text: c(0xEDEDF0), .textSecondary: c(0x9FA1A7), .textMuted: c(0x66686F),
        .accent: c(0x7B7EF4), .accentFill: c(0x5E5CE6), .accentSoft: c(0x7B7EF4, 0.16), .accentSoftText: c(0xA5A8F8),
        .textOnAccent: c(0xFFFFFF),
    ]

    /// A colour that follows the window's light or dark appearance.
    static func ns(_ ink: Ink) -> NSColor {
        NSColor(name: nil) { resolved(ink, $0) }
    }

    private static func resolved(_ ink: Ink, _ appearance: NSAppearance) -> NSColor {
        resolve(ink, scheme: MacAppearance.schemeInks, dark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    /// `ink` in a colour scheme with the accent in use. The grey accent is the
    /// scheme's own text (colors.css `data-accent='gray'`), but in Space, which
    /// brings its purple. `accentMark` is a quiet line in the accent: grey when
    /// the accent is, else the accent itself. `linkUnderline` is the line under
    /// a link in running text: only a grey accent needs one, a hue says it by
    /// itself. Clear, not absent, so a new accent shows without styling again.
    private static func resolve(_ ink: Ink, scheme: [Ink: NSColor]?, dark isDark: Bool) -> NSColor {
        func own(_ ink: Ink) -> NSColor { scheme?[ink] ?? (isDark ? dark : light)[ink]! }
        let accent = MacAppearance.accent
        guard accent == .gray, scheme?[.accent] == nil else {
            if ink == .linkUnderline { return .clear }
            let ink = ink == .accentMark ? .accent : ink
            return KoreAccent.ink(ink, accent: accent, dark: isDark) ?? own(ink)
        }
        return switch ink {
        case .accent, .accentFill, .accentSoftText: own(.text)
        case .accentSoft: own(.text).withAlphaComponent(isDark ? 0.17 : 0.13)
        case .accentMark, .linkUnderline: AccentMix.mix(own(.textMuted), toward: own(.text), isDark ? 0.19 : 0.12)
        case .textOnAccent: isDark ? own(.surfaceApp) : .white
        default: own(ink)
        }
    }

    static func color(_ ink: Ink) -> Color { Color(nsColor: ns(ink)) }

    /// `ink` as a colour scheme draws it, whatever the window shows now:
    /// Settings' scheme previews paint each theme in its own colours.
    static func ink(_ ink: Ink, theme: KoreTheme, dark: Bool) -> Color {
        _ = MacInks.shared.version  // a new accent repaints the previews too
        return Color(nsColor: resolve(ink, scheme: theme.inks, dark: dark))
    }

    /// `--scrim`: black in every theme; its strength is an opacity step.
    static let scrim = Color.black
    /// The ground a What's new picture stands on; scripts/whats-new.py draws
    /// the same one into the picture (`STAGE`).
    static let stage = Color(nsColor: dynamic(c(0xE8E8EB), c(0x27272D)))
    /// Words and icons over a scrim or a picture.
    static let onScrim = Color.white
    static var surface: Color { MacInks.shared.tone(.surface) }
    static var surfaceApp: Color { MacInks.shared.tone(.surfaceApp) }
    static var surfaceHover: Color { MacInks.shared.tone(.surfaceHover) }
    static var surfaceActive: Color { MacInks.shared.tone(.surfaceActive) }
    static var text: Color { MacInks.shared.tone(.text) }
    static var textSecondary: Color { MacInks.shared.tone(.textSecondary) }
    static var textMuted: Color { MacInks.shared.tone(.textMuted) }
    static var accent: Color { MacInks.shared.tone(.accent) }
    static var accentFill: Color { MacInks.shared.tone(.accentFill) }
    static var accentSoft: Color { MacInks.shared.tone(.accentSoft) }
    static var accentSoftText: Color { MacInks.shared.tone(.accentSoftText) }
    static var accentMark: Color { MacInks.shared.tone(.accentMark) }
    static var textOnAccent: Color { MacInks.shared.tone(.textOnAccent) }

    /// A grey accent is in use, for views that then add a quiet mark.
    @MainActor static var isNeutral: Bool {
        _ = MacInks.shared.version
        return MacAppearance.isNeutral
    }
    /// The line under a link's words, for the editor and for SwiftUI's text.
    static let linkUnderlineNS = ns(.linkUnderline)
    static var linkLine: Text.LineStyle { Text.LineStyle(pattern: .solid, color: MacInks.shared.tone(.linkUnderline)) }
    /// A bare address is underlined under a hue too, in its wash.
    static let addressUnderlineNS = NSColor(name: nil) { appearance in
        resolved(MacAppearance.isNeutral ? .accentMark : .accentSoft, appearance)
    }
    /// A tag's pill: with a grey accent the resting fill, or it would read as
    /// a filter that is on.
    static let tagFillNS = NSColor(name: nil) { appearance in
        resolved(MacAppearance.isNeutral ? .surfaceActive : .accentSoft, appearance)
    }

    /// `--destructive`, `--warning`, `--success`.
    static let destructiveNS = dynamic(c(0xC42020), c(0xF87171))
    static let destructive = Color(nsColor: destructiveNS)
    /// The ground of a chip in the destructive ink.
    static let destructiveWashNS = dynamic(c(0xC42020, 0.12), c(0xF87171, 0.12))
    static let warningNS = dynamic(c(0x9A4A0A), c(0xFBBF24))
    static let warning = Color(nsColor: warningNS)
    static let success = Color(nsColor: dynamic(c(0x15703A), c(0x4ADE80)))
    /// A callout kind's colour (callouts.css `--callout-color`): note, info
    /// and todo are the accent; the status kinds read the status inks; the
    /// rest are category hues.
    static func calloutNS(_ kind: String) -> NSColor {
        switch kind {
        case "abstract", "summary", "tldr", "tip", "hint", "important": c(0x06B6D4)
        case "success", "check", "done": dynamic(c(0x15703A), c(0x4ADE80))
        case "question", "help", "faq": c(0xF59E0B)
        case "warning", "caution", "attention": dynamic(c(0x9A4A0A), c(0xFBBF24))
        case "failure", "fail", "missing", "danger", "error", "bug": dynamic(c(0xC42020), c(0xF87171))
        case "example": c(0xA855F7)
        case "quote", "cite": c(0x9CA3AF)
        default: ns(.accent)
        }
    }
    /// A chip's fill (`--text` at 7%).
    static let chipNS = NSColor(name: nil) { ($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)[.text]!.withAlphaComponent(0.07) }
    /// `--border`: a table's gridlines and the lines between Flat's panes; lists separate with space.
    static let borderNS = NSColor(name: nil) { a in
        let isDark = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return (isDark ? dark : light)[.text]!.withAlphaComponent(isDark ? 0.08 : 0.07)
    }
    static let border = Color(nsColor: borderNS)
    /// `--rule`: a `---` line's hairline, the theme's ink at 16%.
    static let ruleNS = NSColor(name: nil) { ($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)[.text]!.withAlphaComponent(0.16) }
    /// `--border-strong`: the outline rail's dashes away from the section being read.
    static let borderStrongNS = NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? c(0xFFFFFF, 0.14) : c(0x121317, 0.13)
    }
    static let borderStrong = Color(nsColor: borderStrongNS)

    /// Find's matches in a note, and the one it is on with its letters'
    /// ink (Meowdown's `--meowdown-find-match`, `-active`).
    static let foundNS = dynamic(c(0xF1E09B, 0.55), c(0x81712D, 0.45))
    static let foundActiveNS = dynamic(c(0xFFC84B), c(0xC58D04))
    static let onFoundNS = c(0x17181C)

    /// The folder card's inks (colors.css `--folder-*`): the surface mixed
    /// toward the text, the light block darkening toward the back and the
    /// dark one lifting toward the front.
    fileprivate static func folderInk(light lightShare: CGFloat, dark darkShare: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let isDark = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let base = MacAppearance.schemeInks ?? (isDark ? dark : light)
            let surface = base[.surface] ?? (isDark ? dark : light)[.surface]!
            let text = base[.text] ?? (isDark ? dark : light)[.text]!
            return surface.blended(withFraction: isDark ? darkShare : lightShare, of: text) ?? surface
        })
    }
    static var folderBack: Color { MacInks.shared.folder(0) { folderInk(light: 0.10, dark: 0.05) } }
    static var folderFront: Color { MacInks.shared.folder(1) { folderInk(light: 0, dark: 0.09) } }
    static var folderPaper: Color { MacInks.shared.folder(2) { folderInk(light: 0, dark: 0.13) } }

    private static func dynamic(_ l: NSColor, _ d: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l }
    }

    // MARK: Type (Inter, the design system's only family)

    enum Weight { case regular, medium, semibold, bold }

    /// Looked up once per size and cut: a font lookup by name costs more than
    /// drawing the row it is for, and every row and styled line asks.
    private static var fonts: [FontKey: NSFont] = [:]
    private static var swiftFonts: [FontKey: Font] = [:]
    private static let fontLock = NSLock()
    private struct FontKey: Hashable { let size: CGFloat; let weight: Weight }

    static func inter(_ size: CGFloat, _ weight: Weight = .regular) -> NSFont {
        let key = FontKey(size: size, weight: weight)
        fontLock.lock(); defer { fontLock.unlock() }
        if let cached = fonts[key] { return cached }
        let name: String
        switch weight {
        case .regular: name = "InterVariable-Text"
        case .medium: name = "InterVariable-TextMedium"
        case .semibold: name = "InterVariable-TextSemiBold"
        case .bold: name = "InterVariable-TextBold"
        }
        let font = NSFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: weight.system)
        fonts[key] = font
        return font
    }

    static func resetFonts() {
        fontLock.lock(); swiftFonts.removeAll(); fontLock.unlock()
    }

    /// Regular, or semibold for italic words inside bold ones.
    static func interItalic(_ size: CGFloat, heavy: Bool = false) -> NSFont {
        NSFont(name: heavy ? "InterVariableItalic-TextSemiBoldItalic" : "InterVariableItalic-TextItalic", size: size)
            ?? NSFontManager.shared.convert(.systemFont(ofSize: size), toHaveTrait: .italicFontMask)
    }

    /// `font` with figures of one width.
    static func tabular(_ font: NSFont) -> NSFont {
        let digits: [NSFontDescriptor.FeatureKey: Int] = [.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [digits]]), size: font.pointSize) ?? font
    }

    static func mono(_ size: CGFloat) -> NSFont { .monospacedSystemFont(ofSize: size, weight: .regular) }

    /// Settings > Appearance > Text size > Interface steps every cut.
    static func scaled(_ size: CGFloat) -> CGFloat {
        (size * MacAppearance.uiScale).rounded(.toNearestOrAwayFromZero)
    }

    /// The cut `font(_:_:)` draws, to measure its words before they show.
    static func scaledInter(_ size: CGFloat, _ weight: Weight = .regular) -> NSFont { inter(scaled(size), weight) }

    /// SwiftUI's view of the same cuts.
    static func font(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        let size = scaled(size)
        let key = FontKey(size: size, weight: weight)
        fontLock.lock()
        if let cached = swiftFonts[key] { fontLock.unlock(); return cached }
        fontLock.unlock()
        let font = Font(inter(size, weight))
        fontLock.lock(); swiftFonts[key] = font; fontLock.unlock()
        return font
    }

    /// The design system's type roles (kore-native-design-system.md §2):
    /// pages name a role, never a size.
    static var title: Font { font(titleSize, .semibold) }
    /// A page's title and a day's date step with the note text under them.
    static var titleSize: CGFloat { (textSubject * MacAppearance.textScale).rounded() }
    static var headline: Font { font(textSm, .semibold) }
    static var row: Font { font(textXs) }
    static var control: Font { font(textXs) }
    static var secondary: Font { font(text2xs) }
    static var meta: Font { font(text2xs) }

    /// `--text-2xs` … `--text-subject` (px = pt on the Mac).
    static let text2xs: CGFloat = 12
    static let textXs: CGFloat = 13
    static let textSm: CGFloat = 14
    static let textBase: CGFloat = 16
    static let textLg: CGFloat = 18
    static let textXl: CGFloat = 20
    static let text2xl: CGFloat = 24
    static let textSubject: CGFloat = 28
    /// `--leading-relaxed` (editor prose) and `--tracking-snug`.
    static let leadingRelaxed: CGFloat = 1.7
    static let trackingSnug: CGFloat = -0.011

    // MARK: Option colours (select-colors.ts)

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

    /// An option badge's wash: the 500 hue at 15% (20% for brown).
    static func optionWash(_ color: OptionColor) -> Color { Color(nsColor: optionWashNS(color)) }
    static func optionWashNS(_ color: OptionColor) -> NSColor { c(optionHues[color]!.dot, color == .brown ? 0.2 : 0.15) }

    /// An option's dot: the 500 hue (a graph node, a select dot).
    static func optionDot(_ color: OptionColor) -> Color { Color(nsColor: c(optionHues[color]!.dot)) }

    /// An option badge's text: the 700 hue, 300 in dark.
    static func optionInk(_ color: OptionColor) -> Color { Color(nsColor: optionInkNS(color)) }
    static func optionInkNS(_ color: OptionColor) -> NSColor {
        let hue = optionHues[color]!
        return dynamic(c(hue.light), c(hue.dark))
    }

    // MARK: Space and shape (4px grid, house radius 8)

    /// Page content's distance from both page edges (§11).
    static let pageGutter: CGFloat = 32
    /// Rows: single 28, two-line 44 (§3).
    static let rowSingle: CGFloat = 28
    static let rowDouble: CGFloat = 44

    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space5: CGFloat = 20
    static let space6: CGFloat = 24
    static let space8: CGFloat = 32
    static let space10: CGFloat = 40
    static let space12: CGFloat = 48
    /// The radius ramp follows Settings > Appearance > Corners (Default:
    /// 8, 12, 16). Concentric: a row 8 sits 4 inside a tone card 12 (§11).
    static var radius: CGFloat { CGFloat(MacAppearance.corners.lg) }
    static var radiusMd: CGFloat { CGFloat(MacAppearance.corners.md) }
    static var radiusLg: CGFloat { CGFloat(MacAppearance.corners.lg) }
    static var radiusXl: CGFloat { CGFloat(MacAppearance.corners.xl) }
    static var radius2xl: CGFloat { CGFloat(MacAppearance.corners.xl2) }

    /// The note column's measure (Tauri's reading width, 42rem).
    static let readingWidth: CGFloat = 672
    /// A sidebar row's height (`h-7`) and its icon (`size-4`).
    static var sidebarRow: CGFloat { MacAppearance.density.sidebarRow }
    static let sidebarIcon: CGFloat = 16
    /// The window's columns as Tauri draws them: the sidebar (`--sidebar-width`
    /// with its 8 pt gutter) and the title bar's line,
    /// which the tab strip shares with the traffic lights.
    static let sidebarWidth: CGFloat = 260
    static let titleBar: CGFloat = 44
    /// A page's own top line, its title and tools.
    static let pageBar: CGFloat = 56
    /// Where chrome starts after the traffic lights (`pl-21`).
    static let trafficLightClearance: CGFloat = 84

    // Motion lives in Motion.swift, on the shared native springs.
}

extension MacTokens.Weight {
    var system: NSFont.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        }
    }
}

/// One of Kore's own icons: the Solar linear glyphs the Tauri app draws
/// (the iPhone's `Icons.xcassets`, written by its generate-icons.mjs), tinted
/// by the foreground style. Never SF Symbols.
struct KoreIcon: View {
    let name: String
    var size: CGFloat = MacTokens.sidebarIcon
    /// Its name for VoiceOver, for an icon that is a menu's whole label: a
    /// menu whose label says nothing is left out of what VoiceOver reads.
    var spoken: String?
    /// The scale of the screen this icon is on, which follows its window:
    /// NSScreen.main is the key window's, so icons went soft on a Retina
    /// screen beside an external one.
    @Environment(\.displayScale) private var scale

    var body: some View {
        icon
            .renderingMode(.template)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(spoken == nil)
            .accessibilityLabel(spoken ?? "")
    }

    /// A bitmap made once per name, size and scale: a vector asset is drawn again
    /// through CoreSVG for every new Image, and a page with many icons spent
    /// most of its first frame there (the tasks page in the bench).
    private var icon: Image {
        if let made = Self.raster(name, size: size, scale: scale) {
            return Image(decorative: made, scale: scale)
        }
        return Image(Self.asset(name, size: size))
    }

    @MainActor private static var rasters: [String: CGImage] = [:]

    @MainActor static func raster(_ name: String, size: CGFloat, scale: CGFloat) -> CGImage? {
        raster(asset: asset(name, size: size), size: size, scale: scale)
    }

    /// Any one-colour image of the app, whole in a square.
    @MainActor static func raster(asset: String, size: CGFloat, scale: CGFloat) -> CGImage? {
        let key = "\(asset) \(size) \(scale)"
        if let known = rasters[key] { return known }
        guard let vector = NSImage(named: asset), vector.size.width > 0, vector.size.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let pixels = Int((size * scale).rounded(.up))
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let fit = CGFloat(pixels) / max(vector.size.width, vector.size.height)
        let drawn = NSSize(width: vector.size.width * fit, height: vector.size.height * fit)
        vector.draw(in: NSRect(x: (CGFloat(pixels) - drawn.width) / 2, y: (CGFloat(pixels) - drawn.height) / 2, width: drawn.width, height: drawn.height))
        NSGraphicsContext.restoreGraphicsState()
        let made = context.makeImage()
        rasters[key] = made
        return made
    }

    /// The variant whose grid stroke draws near 1.33 pt at `size` (the Mac's
    /// stroke 2 on a 24 grid at 16 pt).
    static func asset(_ name: String, size: CGFloat) -> String {
        size < 20 ? "\(name)-s" : size > 30 ? "\(name)-l" : name
    }
}

extension NSImage {
    /// A Kore icon for AppKit drawing, `size` points square, tinted `color`.
    static func kore(_ name: String, size: CGFloat, color: NSColor) -> NSImage? {
        tinted(KoreIcon.asset(name, size: size), size: size, color: color)
    }

    /// The one-colour image `asset`, `size` points square, in `color`.
    static func tinted(_ asset: String, size: CGFloat, color: NSColor) -> NSImage? {
        guard let vector = NSImage(named: asset) else { return nil }
        let box = NSSize(width: size, height: size)
        return NSImage(size: box, flipped: false) { rect in
            vector.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

/// A collection page's header title: headline, then the count in meta,
/// quiet on the same line (§9: "Notes 18 notes", "Tasks 5 open").
struct PageTitle: View {
    let title: String
    var count: String? = nil
    /// The title is a file's own name, of any length: it shortens in the middle.
    var shortens = false
    init(_ title: String, count: String? = nil, shortens: Bool = false) {
        self.title = title; self.count = count; self.shortens = shortens
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
            // The count gives way first.
            Text(title).font(MacTokens.headline).foregroundStyle(MacTokens.text)
                .truncationMode(.middle)
                .fixedSize(horizontal: !shortens, vertical: true)
            if let count { Text(count).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit().contentTransition(.numericText()).layoutPriority(-1) }
        }
        .lineLimit(1)
    }
}

/// The scheme's and accent's inks as SwiftUI reads them. A view that draws
/// a token reads `version`, so a new accent or colour scheme redraws exactly
/// the views that use one, in place: no page is rebuilt, no state is lost,
/// nothing moves (a rebuild of the window was the 250 ms "bounce" of a
/// settings change). Each version hands out new `Color` values, which is
/// what tells SwiftUI the old ones are stale.
@Observable
final class MacInks: @unchecked Sendable {
    static let shared = MacInks()
    private(set) var version = 0
    @ObservationIgnored private var tones: [MacTokens.Ink: Color] = [:]
    @ObservationIgnored private var folders: [Int: Color] = [:]

    func tone(_ ink: MacTokens.Ink) -> Color {
        _ = version
        if let known = tones[ink] { return known }
        let made = MacTokens.color(ink)
        tones[ink] = made
        return made
    }

    func folder(_ slot: Int, _ make: () -> Color) -> Color {
        _ = version
        if let known = folders[slot] { return known }
        let made = make()
        folders[slot] = made
        return made
    }

    /// The accent or colour scheme changed: SwiftUI redraws what reads a
    /// token; AppKit views (the editor) draw again with the new inks.
    @MainActor func changed() {
        ActionSignpost.begin("inksChange")
        tones = [:]; folders = [:]
        version &+= 1
        for window in NSApp.windows { Self.redraw(window.contentView) }
    }

    @MainActor private static func redraw(_ view: NSView?) {
        guard let view else { return }
        view.needsDisplay = true
        if let text = view as? NSTextView, let manager = text.textLayoutManager {
            manager.invalidateRenderingAttributes(for: manager.documentRange)
        }
        view.subviews.forEach(redraw)
    }
}

extension View {
    /// Centres a glyph (an icon, a dot, a task circle) on the first line of
    /// the text beside it, in an `HStack(alignment: .firstTextBaseline)`:
    /// its middle sits half a cap height above that line's baseline, so it
    /// lines up with the words however many lines they wrap to. Without it
    /// a glyph's bottom sits on the baseline and it rides high.
    func onFirstTextLine(_ textSize: CGFloat) -> some View {
        let cap = MacTokens.scaledInter(textSize).capHeight
        return alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + cap / 2 }
    }
}
