import Foundation

/// Daily-note targets read from what was typed after `[[`, as Kore's
/// core indexing/date-suggestions.ts (and date-suggestions-months.ts):
/// relative offsets ("3 days ago"), phrases ("tomorrow", "next friday"),
/// typed dates ("12/25", "2026-06-19") and month names ("December 2nd"),
/// merged one per day, at most three. Days are ISO `yyyy-MM-dd`, computed
/// in UTC so a daylight-saving change never skips or repeats one.
enum DateSuggestions {
    struct Suggestion: Equatable, Sendable {
        /// The daily note's day, `yyyy-MM-dd`.
        let date: String
        /// The menu label ("3 days ago", "Next Friday"); nil for a bare ISO date.
        let phrase: String?
    }

    struct Context: Sendable {
        /// Today's local day, `yyyy-MM-dd`.
        var today: String
        /// The first day of the week, Calendar style (1 Sunday ... 7 Saturday).
        var firstWeekday: Int
        /// Typed slash dates read day first ("23/2").
        var dayFirst: Bool

        static func now(calendar: Calendar = DatePrefs.calendar, locale: Locale = .current) -> Context {
            let parts = calendar.dateComponents([.year, .month, .day], from: Date())
            let today = String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
            let pattern = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? "M/d"
            let dayFirst = (pattern.firstIndex(of: "d") ?? pattern.endIndex) < (pattern.firstIndex(of: "M") ?? pattern.endIndex)
            return Context(today: today, firstWeekday: calendar.firstWeekday, dayFirst: dayFirst)
        }
    }

    static let maxResults = 3
    private static let maxRelativeYears = 15
    private static let minPhraseChars = 3

    static func suggestions(_ query: String, context: Context) -> [Suggestion] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let lower = trimmed.lowercased()
        let tokens = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        let collected = typed(lower, raw: trimmed, context)
            + monthNames(lower, tokens, raw: trimmed, context)
            + relative(tokens, context)
            + phrases(lower, tokens, context)
        var seen: Set<String> = []
        var result: [Suggestion] = []
        for suggestion in collected where !seen.contains(suggestion.date) {
            seen.insert(suggestion.date)
            result.append(suggestion)
            if result.count >= maxResults { break }
        }
        return result
    }

    // MARK: Calendar arithmetic on ISO days

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func date(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func iso(_ date: Date) -> String {
        let p = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    static func iso(year: Int, month: Int, day: Int) -> String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// A real day of the calendar (no February 30th).
    static func isCalendarDate(_ value: String) -> Bool {
        guard value.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil, let d = date(value) else { return false }
        return iso(d) == value
    }

    static func addDays(_ day: String, _ n: Int) -> String {
        guard let d = date(day), let moved = utc.date(byAdding: .day, value: n, to: d) else { return day }
        return iso(moved)
    }

    /// Months added with the day clamped to the target month's last day.
    static func addMonths(_ day: String, _ n: Int) -> String {
        guard let d = date(day), let moved = utc.date(byAdding: .month, value: n, to: d) else { return day }
        return iso(moved)
    }

    /// 0 Sunday ... 6 Saturday.
    private static func weekday(_ day: String) -> Int {
        guard let d = date(day) else { return 0 }
        return utc.component(.weekday, from: d) - 1
    }

    // MARK: Relative offsets ("3 days ago", "2 weeks from now", "1")

    private enum Unit: String, CaseIterable { case day, week, month, year }
    private static let spelled = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10]

    private static func relative(_ tokens: [String], _ context: Context) -> [Suggestion] {
        guard let amount = tokens.lazy.compactMap({ token -> Int? in
            if token.wholeMatch(of: /\d+/) != nil { return Int(token) }
            return spelled[token]
        }).first else { return [] }
        let unitFilter = tokens.lazy.compactMap { token in
            Unit.allCases.first { $0.rawValue.hasPrefix(token) || ($0.rawValue + "s").hasPrefix(token) }
        }.first
        let past = tokens.contains("ago")
        let future = tokens.contains { ["from", "now", "later", "in", "hence"].contains($0) }
        let direction: Bool? = past && !future ? false : future && !past ? true : nil
        // A bare number offers every unit; otherwise a unit or direction word
        // must anchor it, so "december 2" never reads as "2 days from now".
        if tokens.count != 1, unitFilter == nil, direction == nil { return [] }
        let low = addMonths(context.today, -12 * maxRelativeYears), high = addMonths(context.today, 12 * maxRelativeYears)
        var results: [Suggestion] = []
        for forward in [true, false] where direction == nil || direction == forward {
            for unit in Unit.allCases where unitFilter == nil || unitFilter == unit {
                let n = forward ? amount : -amount
                let day: String
                switch unit {
                case .day: day = addDays(context.today, n)
                case .week: day = addDays(context.today, n * 7)
                case .month: day = addMonths(context.today, n)
                case .year: day = addMonths(context.today, n * 12)
                }
                guard day >= low, day <= high else { continue }
                let plural = amount == 1 ? "" : "s"
                results.append(Suggestion(date: day, phrase: forward ? "\(amount) \(unit.rawValue)\(plural) from now" : "\(amount) \(unit.rawValue)\(plural) ago"))
            }
        }
        return results
    }

    // MARK: Phrases ("tomorrow", "next friday", "this week")

    private static let modifiers = ["this", "next", "last"]
    private static let weekdays: [(word: String, dow: Int)] = [
        ("monday", 1), ("tuesday", 2), ("wednesday", 3), ("thursday", 4), ("friday", 5), ("saturday", 6), ("sunday", 0),
    ]

    private static func firstOfWeek(_ context: Context) -> String {
        let start = context.firstWeekday - 1
        return addDays(context.today, -((weekday(context.today) - start + 7) % 7))
    }

    private static func weekend(_ context: Context) -> String {
        let start = context.firstWeekday - 1
        let weekendDow = start == 6 ? 5 : 6
        return addDays(firstOfWeek(context), (weekendDow - start + 7) % 7)
    }

    private static func shift(_ anchor: String, _ modifier: String, by step: Int) -> String {
        modifier == "this" ? anchor : addDays(anchor, modifier == "next" ? step : -step)
    }

    private static func phrases(_ lower: String, _ tokens: [String], _ context: Context) -> [Suggestion] {
        guard lower.count >= minPhraseChars else { return [] }
        struct Candidate { let phrase: String; let date: String; let modifier: String?; let word: String; let sort: Int }
        var candidates = [
            Candidate(phrase: "Today", date: context.today, modifier: nil, word: "today", sort: 0),
            Candidate(phrase: "Yesterday", date: addDays(context.today, -1), modifier: nil, word: "yesterday", sort: 1),
            Candidate(phrase: "Tomorrow", date: addDays(context.today, 1), modifier: nil, word: "tomorrow", sort: 2),
        ]
        var units: [(word: String, display: String, resolve: (String) -> String)] = weekdays.map { entry in
            (entry.word, entry.word.capitalized, { modifier in
                let upcoming = addDays(context.today, (entry.dow - weekday(context.today) + 7) % 7)
                return shift(upcoming, modifier, by: 7)
            })
        }
        units.append(("week", "Week", { shift(firstOfWeek(context), $0, by: 7) }))
        units.append(("weekend", "Weekend", { shift(weekend(context), $0, by: 7) }))
        units.append(("month", "Month", { modifier in
            let first = String(context.today.prefix(8)) + "01"
            return modifier == "this" ? first : addMonths(first, modifier == "next" ? 1 : -1)
        }))
        for (m, modifier) in modifiers.enumerated() {
            for (order, unit) in units.enumerated() {
                candidates.append(Candidate(phrase: "\(modifier.capitalized) \(unit.display)", date: unit.resolve(modifier),
                                            modifier: modifier, word: unit.word, sort: 10 + order * modifiers.count + m))
            }
        }
        return candidates
            .filter { c in
                if tokens.count == 1 { return c.word.hasPrefix(tokens[0]) }
                if tokens.count == 2, let modifier = c.modifier { return modifier.hasPrefix(tokens[0]) && c.word.hasPrefix(tokens[1]) }
                return false
            }
            .sorted { $0.sort < $1.sort }
            .map { Suggestion(date: $0.date, phrase: $0.phrase) }
    }

    // MARK: Typed dates ("2026-06-19", "12/25", "23/2/2023")

    private static func typed(_ lower: String, raw: String, _ context: Context) -> [Suggestion] {
        if lower.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil {
            return isCalendarDate(lower) ? [Suggestion(date: lower, phrase: nil)] : []
        }
        guard lower.contains("/") else { return [] }
        let parts = lower.split(separator: "/", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && Int($0) != nil }) else { return [] }
        // An explicit year has four digits: "12/25/23" names no day.
        if parts.count == 3, parts[2].count != 4 { return [] }
        let first = Int(parts[0])!, second = Int(parts[1])!
        let year = parts.count == 3 ? Int(parts[2])! : Int(context.today.prefix(4)) ?? 1970
        let readings = context.dayFirst ? [(day: first, month: second), (day: second, month: first)]
            : [(day: second, month: first), (day: first, month: second)]
        var seen: Set<String> = []
        var results: [Suggestion] = []
        for (index, reading) in readings.enumerated() {
            if index == 1, parts.count == 3 { continue }
            guard (1...12).contains(reading.month) else { continue }
            let day = iso(year: year, month: reading.month, day: reading.day)
            guard isCalendarDate(day), !seen.contains(day) else { continue }
            seen.insert(day)
            results.append(Suggestion(date: day, phrase: raw))
        }
        return results
    }

    // MARK: Month names ("December 2nd", "dec 2 2027")

    private static let monthAbbreviations = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "sept": 9, "oct": 10, "nov": 11, "dec": 12]
    private static let monthNames = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    private static func monthNames(_ lower: String, _ tokens: [String], raw: String, _ context: Context) -> [Suggestion] {
        guard lower.count >= minPhraseChars else { return [] }
        var month: Int?, day: Int?, year: Int?
        for token in tokens {
            if month == nil, token.count >= 3,
               let m = monthAbbreviations[token] ?? monthNames.firstIndex(where: { $0.hasPrefix(token) }).map({ $0 + 1 }) {
                month = m
                continue
            }
            if year == nil, token.wholeMatch(of: /\d{4}/) != nil { year = Int(token); continue }
            if day == nil, let match = token.wholeMatch(of: /(\d{1,2})(?:st|nd|rd|th)?/), let d = Int(match.1), (1...31).contains(d) {
                day = d
            }
        }
        guard let month, let day else { return [] }
        let value = iso(year: year ?? Int(context.today.prefix(4)) ?? 1970, month: month, day: day)
        return isCalendarDate(value) ? [Suggestion(date: value, phrase: raw)] : []
    }
}
