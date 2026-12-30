import AppKit

/// Settings > Writing (Tauri's editor-section.tsx and date-time-section.tsx):
/// how the note editor reads and how dates and times are shown. Tauri's
/// defaults: markers hidden, Inter, normal spacing, a bullet in empty notes
/// and after a heading, dates as "June 10th, 2026", 12-hour time, Monday first.
enum MarkdownMarks: String, CaseIterable, Identifiable {
    case hide, hybrid, show
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var detail: String {
        switch self {
        case .hide: "** and # stay hidden."
        case .hybrid: "** and # appear only around the cursor."
        case .show: "** and # are always visible."
        }
    }
}

enum NoteFont: String, CaseIterable, Identifiable {
    case sans, serif, system, mono
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum LineSpacing: String, CaseIterable, Identifiable {
    case compact, normal, relaxed
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// Tauri's prose line-heights (styles/index.css): 1.45, meowdown's 1.7, 1.95.
    var multiple: CGFloat {
        switch self {
        case .compact: 1.45
        case .normal: MacTokens.leadingRelaxed
        case .relaxed: 1.95
        }
    }
}

enum DateStyle: String, CaseIterable, Identifiable {
    case mdy, dmy, iso
    var id: String { rawValue }
}

enum TimeStyle: String, CaseIterable, Identifiable {
    case h12 = "12h", h24 = "24h"
    var id: String { rawValue }
    var label: String { self == .h12 ? "12-hour" : "24-hour" }
}

enum WeekStart: String, CaseIterable, Identifiable {
    case sunday, monday, saturday
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    /// `Calendar.firstWeekday`: 1 is Sunday.
    var weekday: Int {
        switch self {
        case .sunday: 1
        case .monday: 2
        case .saturday: 7
        }
    }
}

extension MacAppearance {
    nonisolated static let marksKey = "kore.mac.markdownMarks"
    nonisolated static let noteFontKey = "kore.mac.noteFont"
    nonisolated static let lineSpacingKey = "kore.mac.lineSpacing"
    nonisolated static let defaultBulletKey = "kore.mac.defaultBullet"
    nonisolated static let bulletAfterHeadingKey = "kore.mac.bulletAfterHeading"
    /// `--` and a space write a long dash.
    nonisolated static let joinsDashesKey = "kore.mac.joinsDashes"
    /// Date & time live under Kore's own setting names, the ones the shared
    /// DatePrefs reads, so the day digest, task views and pickers agree.
    nonisolated static let dateStyleKey = DatePrefs.dateFormatKey
    nonisolated static let timeStyleKey = DatePrefs.timeFormatKey
    nonisolated static let weekStartKey = DatePrefs.weekStartKey

    /// Carries the first Mac builds' date keys over once.
    nonisolated static func migrateDateKeys() {
        let d = UserDefaults.standard
        for (old, new) in [("kore.mac.dateFormat", dateStyleKey), ("kore.mac.timeFormat", timeStyleKey), ("kore.mac.weekStart", weekStartKey)] {
            if let v = d.string(forKey: old) {
                if d.string(forKey: new) == nil { d.set(v, forKey: new) }
                d.removeObject(forKey: old)
            }
        }
    }
    nonisolated static let focusModeKey = "kore.mac.focusMode"
    /// Focus mode: every paragraph but the caret's dimmed, and the window
    /// faded for as long as nothing reaches for it (View > Focus Mode, `ChromeRest`).
    nonisolated static var focusMode: Bool { UserDefaults.standard.bool(forKey: focusModeKey) }

    @MainActor static func toggleFocusMode() {
        UserDefaults.standard.set(!focusMode, forKey: focusModeKey)
        ChromeRest.shared.wake()
        NotificationCenter.default.post(name: .koreFocusMode, object: nil)
    }

    nonisolated static func stored<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        T(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? fallback
    }
    nonisolated private static func flag(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    nonisolated static var marks: MarkdownMarks { stored(marksKey, .hide) }
    nonisolated static var noteFont: NoteFont { stored(noteFontKey, .sans) }
    nonisolated static var lineSpacing: LineSpacing { stored(lineSpacingKey, .normal) }
    nonisolated static var defaultBullet: Bool { flag(defaultBulletKey, true) }
    nonisolated static var bulletAfterHeading: Bool { flag(bulletAfterHeadingKey, true) }
    nonisolated static var joinsDashes: Bool { flag(joinsDashesKey, false) }
    nonisolated static var dateStyle: DateStyle { stored(dateStyleKey, .mdy) }
    nonisolated static var timeStyle: TimeStyle { stored(timeStyleKey, .h12) }
    nonisolated static var weekStart: WeekStart { stored(weekStartKey, .monday) }

    private struct FontKey: Hashable { let family: NoteFont; let size: CGFloat; let weight: MacTokens.Weight }
    nonisolated(unsafe) private static var fonts: [FontKey: NSFont] = [:]

    /// The note editor's typeface at `size`, or another `family`'s, made once per family, size and cut.
    nonisolated static func noteFont(_ size: CGFloat, _ weight: MacTokens.Weight = .regular, family: NoteFont? = nil) -> NSFont {
        let family = family ?? noteFont
        if family == .sans { return MacTokens.inter(size, weight) }
        let key = FontKey(family: family, size: size, weight: weight)
        if let made = fonts[key] { return made }
        let made = makeFont(family, size, weight)
        fonts[key] = made
        return made
    }

    nonisolated static func resetNoteFonts() { fonts.removeAll() }

    nonisolated static func noteItalic(_ size: CGFloat, heavy: Bool = false) -> NSFont {
        noteFont == .sans ? MacTokens.interItalic(size, heavy: heavy) : NSFontManager.shared.convert(noteFont(size, heavy ? .semibold : .regular), toHaveTrait: .italicFontMask)
    }

    nonisolated private static func makeFont(_ font: NoteFont, _ size: CGFloat, _ weight: MacTokens.Weight) -> NSFont {
        let ns: NSFont.Weight = switch weight {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        }
        switch font {
        case .mono: return NSFont.monospacedSystemFont(ofSize: size, weight: ns)
        case .serif:
            let system = NSFont.systemFont(ofSize: size, weight: ns)
            let serif = system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
            return NSFont(name: weight == .regular ? "IowanOldStyle-Roman" : "IowanOldStyle-Bold", size: size) ?? serif ?? system
        default: return NSFont.systemFont(ofSize: size, weight: ns)
        }
    }
}

/// Dates and times as Tauri shows them (lib/dates.ts), per Settings > Writing.
enum DateDisplay {
    private static let english = Locale(identifier: "en_US")

    static func ordinal(_ n: Int) -> String {
        switch (n % 10, n % 100) {
        case (_, 11...13): "\(n)th"
        case (1, _): "\(n)st"
        case (2, _): "\(n)nd"
        case (3, _): "\(n)rd"
        default: "\(n)th"
        }
    }

    /// One formatter per pattern: making a DateFormatter costs more than
    /// using it, and every row of a list asks for a date.
    private static let formatters = NSCache<NSString, DateFormatter>()

    private static func format(_ date: Date, _ pattern: String) -> String {
        if let f = formatters.object(forKey: pattern as NSString) { return f.string(from: date) }
        let f = DateFormatter()
        f.locale = english
        f.dateFormat = pattern
        formatters.setObject(f, forKey: pattern as NSString)
        return f.string(from: date)
    }

    /// `June 10th, 2026`, `10th June, 2026` or `2026-06-10`.
    static func full(_ date: Date, _ style: DateStyle = MacAppearance.dateStyle) -> String {
        let n = ordinal(Calendar.current.component(.day, from: date))
        switch style {
        case .mdy: return "\(format(date, "MMMM")) \(n), \(format(date, "yyyy"))"
        case .dmy: return "\(n) \(format(date, "MMMM")), \(format(date, "yyyy"))"
        case .iso: return format(date, "yyyy-MM-dd")
        }
    }

    /// A daily note's title: the weekday, then the full date.
    static func dailyTitle(_ date: Date) -> String {
        "\(format(date, "EEE")), \(full(date))"
    }

    /// `Mon, Nov 23`, `Mon 23 Nov` or `2026-11-23`.
    static func weekdayShort(_ date: Date) -> String {
        switch MacAppearance.dateStyle {
        case .mdy: format(date, "EEE, MMM d")
        case .dmy: format(date, "EEE d MMM")
        case .iso: format(date, "yyyy-MM-dd")
        }
    }

    /// `8:22pm` or `20:22`.
    static func time(_ date: Date) -> String {
        MacAppearance.timeStyle == .h24 ? format(date, "HH:mm") : format(date, "h:mma").lowercased()
    }

    /// The calendar weeks are drawn with: Tauri's week start.
    static var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = MacAppearance.weekStart.weekday
        return c
    }
}
