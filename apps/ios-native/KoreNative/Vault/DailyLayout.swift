import Foundation

/// Where daily notes live and how they are named, in the order Kore decides
/// (`withVaultDailySetup`, packages/core/src/graph/daily-setup.ts): what the
/// user set in Settings (`.kore.json`, `daily`), then the vault's
/// `.obsidian/daily-notes.json`, then Kore's own `daily/YYYY-MM-DD.md`.
/// Formats are moment's (`YYYY`, `MM`, `MMMM`, `Do`, `dddd`, `[text]`, `/`),
/// as `parseDailyFormat`.
struct DailyLayout: Sendable {
    /// Where the folder and format came from, as Settings says it.
    enum Source: Sendable {
        case kore, obsidian, files, custom

        var label: String {
            switch self {
            case .kore: "Kore’s own layout"
            case .obsidian: "Found in this vault’s Obsidian settings"
            case .files: "Found among this vault’s notes"
            case .custom: "Set by you"
            }
        }
    }

    let folder: String
    let format: String
    let source: Source
    private let parts: [Part]

    private enum Part: Sendable {
        case literal(String), year
        case month(Style), day(Style), weekday(Style)

        enum Style: Sendable { case padded, plain, long, short, ordinal }
    }

    static let standardFormat = "YYYY-MM-DD"
    private static let vaultKey = "daily"

    static func load(root: URL) -> DailyLayout {
        let kore = (try? vaultFile(root))?[vaultKey] as? [String: Any]
        if let folder = kore?["folder"] as? String, let format = kore?["format"] as? String,
           problem(folder: folder, format: format) == nil {
            let detected = kore?["detected"] as? Bool == true
            return make(folder: folder, format: format, source: detected ? .files : .custom)
        }
        let config = root.appendingPathComponent(".obsidian/daily-notes.json")
        guard let data = try? Data(contentsOf: config),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return make(folder: "daily", format: standardFormat, source: .kore)
        }
        let folder = ((json["folder"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let format = ((json["format"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        let usable = !format.isEmpty && parse(format) != nil
        return make(folder: folder, format: usable ? format : standardFormat, source: .obsidian)
    }

    private static func make(folder: String, format: String, source: Source) -> DailyLayout {
        let trimmed = format.trimmingCharacters(in: .whitespaces)
        return DailyLayout(folder: normalize(folder) ?? "", format: trimmed, source: source, parts: parse(trimmed) ?? parse(standardFormat)!)
    }

    /// Stores the user's setup in `.kore.json` (every other key kept), or
    /// forgets it for `nil` so Obsidian's settings or Kore's layout decide again.
    static func save(folder: String?, format: String, root: URL) throws {
        var file = try vaultFile(root)
        if let folder {
            file[vaultKey] = ["folder": normalize(folder) ?? "", "format": format.trimmingCharacters(in: .whitespaces)]
        } else {
            file[vaultKey] = nil
        }
        let data = try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: url(root), options: .atomic)
    }

    private static func url(_ root: URL) -> URL { root.appendingPathComponent(".kore.json") }

    /// The vault settings file as a dictionary; a missing file is an empty one,
    /// and one that is not a JSON object throws so nothing writes over it.
    private static func vaultFile(_ root: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: url(root)) else { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: ".kore.json is not valid JSON; fix or delete it"])
        }
        return object
    }

    /// Why a folder and format can't name the vault's daily notes, or nil
    /// (`dailySetupProblem`).
    static func problem(folder: String, format: String) -> String? {
        guard let normalized = normalize(folder) else { return "Use a folder inside the vault, without .. or hidden folders." }
        guard let parts = parse(format.trimmingCharacters(in: .whitespaces)) else {
            return "Include YYYY, a month (MM, M, MMMM or MMM) and a day (DD, D or Do); text in [brackets] is kept as written."
        }
        let name = parts.map { part -> String in if case let .literal(text) = part { text } else { "x1" } }.joined()
        let sample = normalized.isEmpty ? name : "\(normalized)/\(name)"
        return normalize(sample) == sample ? nil : "The file name can’t leave the folder."
    }

    /// A vault-relative folder without outer slashes; nil when unsafe.
    private static func normalize(_ folder: String) -> String? {
        let trimmed = folder.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty { return "" }
        if trimmed.contains("\\") { return nil }
        let safe = trimmed.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != ".." && !$0.hasPrefix(".") }
        return safe ? trimmed : nil
    }

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// The day a daily note's path is for, or nil for any other note.
    func date(of path: String) -> Date? {
        guard path.hasSuffix(".md") else { return nil }
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let digits = stem.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard digits.count >= 3 else { return nil }
        var components = DateComponents()
        (components.year, components.month, components.day) = (digits[0], digits[1], digits[2])
        guard let day = Calendar.current.date(from: components), self.path(for: day) == path else { return nil }
        return day
    }

    /// Vault-relative path of the daily note for `date` (local calendar day).
    func path(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .weekday], from: date)
        let month = c.month ?? 1, day = c.day ?? 1
        let body = parts.map { part -> String in
            switch part {
            case let .literal(text): return text
            case .year: return String(format: "%04d", c.year ?? 0)
            case let .month(style):
                switch style {
                case .padded: return String(format: "%02d", month)
                case .long: return Self.months[month - 1]
                case .short: return String(Self.months[month - 1].prefix(3))
                default: return String(month)
                }
            case let .day(style):
                switch style {
                case .padded: return String(format: "%02d", day)
                case .ordinal: return "\(day)\(Self.ordinalSuffix(day))"
                default: return String(day)
                }
            case let .weekday(style):
                let name = Self.weekdays[(c.weekday ?? 1) - 1]
                return style == .long ? name : String(name.prefix(3))
            }
        }.joined()
        return folder.isEmpty ? "\(body).md" : "\(folder)/\(body).md"
    }

    private static func ordinalSuffix(_ day: Int) -> String {
        if (11...13).contains(day % 100) { return "th" }
        switch day % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

    /// Moment-style tokens; nil for a token Kore can't round-trip or a
    /// format without a year, a month and a day (`parseDailyFormat`).
    private static func parse(_ format: String) -> [Part]? {
        let tokens: [(String, Part)] = [
            ("YYYY", .year), ("MMMM", .month(.long)), ("MMM", .month(.short)), ("MM", .month(.padded)), ("M", .month(.plain)),
            ("Do", .day(.ordinal)), ("DD", .day(.padded)), ("D", .day(.plain)), ("dddd", .weekday(.long)), ("ddd", .weekday(.short)),
        ]
        var parts: [Part] = []
        var rest = Substring(format)
        while !rest.isEmpty {
            if rest.hasPrefix("[") {
                guard let close = rest.firstIndex(of: "]") else { return nil }
                parts.append(.literal(String(rest[rest.index(after: rest.startIndex)..<close])))
                rest = rest[rest.index(after: close)...]
            } else if let (token, part) = tokens.first(where: { rest.hasPrefix($0.0) }) {
                parts.append(part)
                rest = rest.dropFirst(token.count)
            } else if let c = rest.first, c.isLetter {
                return nil
            } else {
                parts.append(.literal(String(rest.first!)))
                rest = rest.dropFirst()
            }
        }
        func has(_ test: (Part) -> Bool) -> Bool { parts.contains(where: test) }
        let complete = has { if case .year = $0 { true } else { false } }
            && has { if case .month = $0 { true } else { false } }
            && has { if case .day = $0 { true } else { false } }
        return complete ? parts : nil
    }
}

extension Vault {
    /// Today's daily note, where captures and today's tasks live.
    func todayPath() -> String { DailyLayout.load(root: root).path(for: Date()) }
}
