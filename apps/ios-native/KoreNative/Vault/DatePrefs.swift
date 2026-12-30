import Foundation

/// The Date & time and Tasks preferences, as Kore's settings document keeps
/// them (`packages/core/src/settings/schema-appearance.ts`, `schema.ts`):
/// `dateFormat` `mdy | dmy | iso`, `timeFormat` `12h | 24h`, `weekStartDay`
/// `monday | sunday | saturday`, `taskReminders` a boolean. They are
/// device-local there (the app's settings store, not the vault), so here they
/// live in this device's defaults under the same key names and the same
/// values; anything unreadable falls back to Kore's default, as the schemas'
/// `.catch` does. The formatters mirror `apps/desktop/src/lib/dates.ts`
/// (English, date-fns patterns), display only.
/// Foundation only: the Vault folder is shared with other targets.
enum DatePrefs {
    enum DateFormat: String, CaseIterable, Sendable {
        case mdy, dmy, iso
    }

    enum TimeFormat: String, CaseIterable, Sendable {
        case h12 = "12h", h24 = "24h"
    }

    enum WeekStart: String, CaseIterable, Sendable {
        case monday, sunday, saturday

        /// `Calendar.firstWeekday`: 1 is Sunday.
        var firstWeekday: Int {
            switch self {
            case .sunday: 1
            case .monday: 2
            case .saturday: 7
            }
        }
    }

    nonisolated(unsafe) static var defaults = UserDefaults.standard

    static let dateFormatKey = "dateFormat"
    static let timeFormatKey = "timeFormat"
    static let weekStartKey = "weekStartDay"
    static let taskRemindersKey = "taskReminders"

    static var dateFormat: DateFormat {
        get { defaults.string(forKey: dateFormatKey).flatMap(DateFormat.init) ?? .mdy }
        set { defaults.set(newValue.rawValue, forKey: dateFormatKey) }
    }

    static var timeFormat: TimeFormat {
        get { defaults.string(forKey: timeFormatKey).flatMap(TimeFormat.init) ?? .h12 }
        set { defaults.set(newValue.rawValue, forKey: timeFormatKey) }
    }

    static var weekStart: WeekStart {
        get { defaults.string(forKey: weekStartKey).flatMap(WeekStart.init) ?? .monday }
        set { defaults.set(newValue.rawValue, forKey: weekStartKey) }
    }

    /// Off until turned on: a notification is a capability chosen on purpose.
    static var taskReminders: Bool {
        get { defaults.object(forKey: taskRemindersKey) as? Bool ?? false }
        set { defaults.set(newValue, forKey: taskRemindersKey) }
    }

    /// The device calendar with the week starting where the setting says.
    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = weekStart.firstWeekday
        return calendar
    }

    // MARK: Formatting

    /// One formatter per pattern, made once: a list row asked for its date
    /// built a new DateFormatter each time, and a search result list paid
    /// for dozens of them per keystroke. Formatting from many threads is
    /// safe; the cache itself is locked.
    private static func formatter(_ pattern: String) -> DateFormatter {
        formattersLock.lock()
        defer { formattersLock.unlock() }
        if let made = formatters[pattern] { return made }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        // What a new formatter would use now, also after the zone changes.
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = pattern
        formatters[pattern] = f
        return f
    }
    private static var formatters: [String: DateFormatter] = [:]
    private static let formattersLock = NSLock()

    private static func ordinal(_ day: Int) -> String {
        let suffix = (11...13).contains(day % 100) ? "th" : ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][day % 10]
        return "\(day)\(suffix)"
    }

    private static func iso(_ date: Date) -> String { formatter("yyyy-MM-dd").string(from: date) }

    /// `Tue, June 9th, 2026`, `Tue, 9th June, 2026`, `2026-06-09`
    /// (`formatDayLabel`): the daily subject and the `{{date}}` of a template.
    static func dayLabel(_ date: Date, _ format: DateFormat = dateFormat) -> String {
        let day = ordinal(Calendar.current.component(.day, from: date))
        switch format {
        case .mdy: return "\(formatter("EEE, MMMM").string(from: date)) \(day), \(formatter("yyyy").string(from: date))"
        case .dmy: return "\(formatter("EEE,").string(from: date)) \(day) \(formatter("MMMM, yyyy").string(from: date))"
        case .iso: return iso(date)
        }
    }

    /// The iPhone daily heading, no year: `Sunday, November 15`, `Sunday 15 November`
    /// (`formatMobileDayTitle`).
    static func mobileDayTitle(_ date: Date, _ format: DateFormat = dateFormat) -> String {
        switch format {
        case .mdy: formatter("EEEE, MMMM d").string(from: date)
        case .dmy: formatter("EEEE d MMMM").string(from: date)
        case .iso: iso(date)
        }
    }

    /// A day of the last week in a menu: Today, Yesterday, then its heading.
    static func recentDay(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        return calendar.isDateInYesterday(date) ? "Yesterday" : mobileDayTitle(date)
    }

    /// `June 9` / `9 June`, no weekday and no year.
    static func monthDay(_ date: Date, _ format: DateFormat = dateFormat) -> String {
        switch format {
        case .mdy: formatter("MMMM d").string(from: date)
        case .dmy: formatter("d MMMM").string(from: date)
        case .iso: iso(date)
        }
    }

    /// `Jun 9` / `9 Jun`, with the year away from the current one; the key
    /// for `iso` (`formatShortDate`).
    static func shortDate(_ date: Date, now: Date = .now, _ format: DateFormat = dateFormat) -> String {
        if format == .iso { return iso(date) }
        let sameYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        switch format {
        case .dmy: return formatter(sameYear ? "d MMM" : "d MMM yyyy").string(from: date)
        default: return formatter(sameYear ? "MMM d" : "MMM d, yyyy").string(from: date)
        }
    }

    /// `November`, or `November 2025` with its year.
    static func monthName(_ date: Date, year: Bool) -> String {
        formatter(year ? "MMMM yyyy" : "MMMM").string(from: date)
    }

    /// `Mon, Nov 23` / `Mon 23 Nov` / the key (`formatWeekdayShortDate`).
    static func weekdayShortDate(_ date: Date, _ format: DateFormat = dateFormat) -> String {
        switch format {
        case .mdy: formatter("EEE, MMM d").string(from: date)
        case .dmy: formatter("EEE d MMM").string(from: date)
        case .iso: iso(date)
        }
    }

    /// `Mon, Nov 23, 2026` / `Mon 23 Nov 2026` / the key: a day of another year.
    static func weekdayYearDate(_ date: Date, _ format: DateFormat = dateFormat) -> String {
        let day = weekdayShortDate(date, format), year = formatter("yyyy").string(from: date)
        switch format {
        case .mdy: return "\(day), \(year)"
        case .dmy: return "\(day) \(year)"
        case .iso: return day
        }
    }

    /// `June 10th, 2026` / `10th June, 2026` / `2026-06-10`, the options as
    /// the settings screen shows them (`formatFullDate`).
    static func fullDate(_ date: Date, _ format: DateFormat = dateFormat) -> String {
        let day = ordinal(Calendar.current.component(.day, from: date))
        switch format {
        case .mdy: return "\(formatter("MMMM").string(from: date)) \(day), \(formatter("yyyy").string(from: date))"
        case .dmy: return "\(day) \(formatter("MMMM, yyyy").string(from: date))"
        case .iso: return iso(date)
        }
    }

    /// `8:22pm` or `20:22` (`formatTimeOfDay`).
    static func time(_ date: Date, _ format: TimeFormat = timeFormat) -> String {
        switch format {
        case .h24: formatter("HH:mm").string(from: date)
        case .h12: formatter("h:mma").string(from: date).lowercased()
        }
    }

    /// The time today, `Yesterday`, the weekday within a week, then the
    /// compact date (`formatRecencyLabel`).
    static func recency(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return time(date) }
        if days == 1 { return "Yesterday" }
        if days < 7 { return formatter("EEE").string(from: date) }
        return shortDate(date, now: now)
    }

    /// `Jun 9, 8:22pm` (`formatDateTime`).
    static func dateTime(_ date: Date, now: Date = .now) -> String {
        "\(shortDate(date, now: now)), \(time(date))"
    }
}
