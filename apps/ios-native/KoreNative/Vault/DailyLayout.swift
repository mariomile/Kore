import Foundation

/// Where daily notes live and how they are named, in the order Kore decides
/// (`withVaultDailySetup`, packages/core/src/graph/daily-setup.ts): what the
/// user set in Settings (`.kore.json`, `daily`), then what the Mac says
/// through Kore Cloud (`CloudLayout`), then the vault's Obsidian settings, then the dated notes found in it, then Kore's own
/// `daily/YYYY-MM-DD.md`.
/// Formats are moment's (`YYYY`, `MM`, `MMMM`, `Do`, `dddd`, `[text]`, `/`),
/// as `parseDailyFormat`.
struct DailyLayout: Equatable, Sendable {
    /// Where the folder and format came from, as Settings says it.
    enum Source: String, Sendable {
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
    /// Reads a day back out of a path; its groups follow the parts with digits or names.
    private let pattern: UnitPattern

    /// The parts and the pattern are made from the folder and the format.
    static func == (one: DailyLayout, other: DailyLayout) -> Bool {
        (one.folder, one.format, one.source) == (other.folder, other.format, other.source)
    }

    private enum Part: Sendable {
        case literal(String), year
        case month(Style), day(Style), weekday(Style)

        enum Style: Sendable { case padded, plain, long, short, ordinal }
    }

    static let standardFormat = "YYYY-MM-DD"
    private static let vaultKey = "daily"

    static func load(root: URL) -> DailyLayout {
        let kept = kept(root)
        if let kept, kept.source == .custom { return kept }
        // The Mac knows the vault's settings: over what was guessed here.
        if let cloud = CloudLayout.load(root: root), let source = Source(rawValue: cloud.dailySource), source != .kore,
           problem(folder: cloud.dailyFolder, format: cloud.dailyFormat) == nil {
            return make(folder: cloud.dailyFolder, format: cloud.dailyFormat, source: source)
        }
        if let kept { return kept }
        if let daily = ObsidianSettings(root: root).daily {
            let trimmed = trim(daily.format ?? "")
            let format = trimmed.isEmpty ? standardFormat : trimmed
            if problem(folder: daily.folder ?? "", format: format) == nil {
                return make(folder: daily.folder ?? "", format: format, source: .obsidian)
            }
        }
        return standard
    }

    /// The setup `.kore.json` holds: the user's own, or one found among the notes.
    private static func kept(_ root: URL) -> DailyLayout? {
        guard let kore = (try? vaultFile(root))?[vaultKey] as? [String: Any],
              let folder = kore["folder"] as? String, let format = kore["format"] as? String,
              problem(folder: folder, format: format) == nil else { return nil }
        return make(folder: folder, format: format, source: kore["detected"] as? Bool == true ? .files : .custom)
    }

    static let standard = make(folder: "daily", format: standardFormat, source: .kore)

    /// The layout of a vault whose settings name none, found among its notes
    /// and kept in `.kore.json` for every device (`withVaultDailySetup`). A
    /// vault with a setup, or without two dated notes, keeps `load`'s answer.
    static func load(root: URL, files paths: [String]) -> DailyLayout {
        let current = load(root: root)
        guard current.source == .kore, let found = infer(paths), found.folder != current.folder || found.format != current.format else { return current }
        return Vault.writing(url(root)) {
            guard var file = try? vaultFile(root), !isStored(file[vaultKey]) else { return load(root: root) }
            file[vaultKey] = ["folder": found.folder, "format": found.format, "detected": true] as [String: Any]
            do {
                try write(file, root: root)
                // Not from here: sync hears of writes on the main thread, which
                // may be waiting for this very answer.
                DispatchQueue.global().async { Vault.wrote(url(root)) }
            } catch {
                print("[kore-native] daily_setup_not_saved \(error.localizedDescription)")
            }
            return make(folder: found.folder, format: found.format, source: .files)
        }
    }

    private static func isStored(_ value: Any?) -> Bool {
        guard let daily = value as? [String: Any] else { return false }
        return daily["folder"] is String && daily["format"] is String
    }

    /// The layouts `infer` knows, the likeliest first: Kore's and Obsidian's
    /// defaults, the Periodic Notes ones, then what people type.
    private static let known: [DailyLayout] = [
        "YYYY-MM-DD", "DD-MM-YYYY", "MM-DD-YYYY", "YYYY_MM_DD", "YYYY.MM.DD", "DD.MM.YYYY", "YYYYMMDD",
        "YYYY/MM/YYYY-MM-DD", "YYYY/MM/DD", "YYYY/YYYY-MM-DD", "YYYY-MM-DD dddd", "YYYY-MM-DD ddd",
        "dddd, MMMM Do, YYYY", "MMMM Do, YYYY", "MMM D, YYYY",
    ].map { make(folder: "", format: $0, source: .files) }

    /// The folder and format most of the vault's dated notes share
    /// (`inferDailySetup`); nil below two of them.
    static func infer(_ paths: [String]) -> (folder: String, format: String)? {
        var counts: [String: (folder: String, rank: Int, count: Int)] = [:]
        // Every known format holds the year as four digits.
        for path in paths where path.utf8.lazy.filter({ $0 >= 48 && $0 <= 57 }).count >= 5 {
            let segments = path.split(separator: "/", omittingEmptySubsequences: false)
            for (rank, layout) in known.enumerated() {
                let depth = layout.format.utf8.lazy.filter { $0 == 47 }.count + 1
                guard segments.count >= depth,
                      let day = layout.day(of: segments.suffix(depth).joined(separator: "/")), isCalendarDay(day) else { continue }
                let folder = segments.dropLast(depth).joined(separator: "/")
                counts["\(rank)/\(folder)", default: (folder, rank, 0)].count += 1
            }
        }
        let best = counts.values.max { a, b in
            a.count != b.count ? a.count < b.count : a.rank != b.rank ? a.rank > b.rank : a.folder > b.folder
        }
        guard let best, best.count >= 2 else { return nil }
        return (best.folder, known[best.rank].format)
    }

    static func make(folder: String, format: String, source: Source) -> DailyLayout {
        let trimmed = trim(format)
        let parts = parse(trimmed) ?? parse(standardFormat)!
        let folder = normalize(folder) ?? ""
        return DailyLayout(folder: folder, format: trimmed, source: source, parts: parts, pattern: pattern(parts, folder: folder))
    }

    /// Stores the user's setup in `.kore.json` (every other key kept), or
    /// forgets it for `nil` so Obsidian's settings or Kore's layout decide again.
    static func save(folder: String?, format: String, root: URL) throws {
        try Vault.writing(url(root)) {
            var file = try vaultFile(root)
            if let folder {
                file[vaultKey] = ["folder": normalize(folder) ?? "", "format": trim(format)]
            } else {
                file[vaultKey] = nil
            }
            try write(file, root: root)
            Vault.wrote(url(root))
        }
    }

    private static func write(_ file: [String: Any], root: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (data + Data("\n".utf8)).write(to: url(root), options: .atomic)
    }

    private static func url(_ root: URL) -> URL { root.appendingPathComponent(".kore.json") }

    /// The vault settings file as a dictionary; a missing file is an empty one.
    /// One that cannot be read now (still in iCloud, where a stand-in holds its
    /// place) or is not a JSON object throws, so nothing writes over it.
    private static func vaultFile(_ root: URL) throws -> [String: Any] {
        let data: Data
        do { data = try Data(contentsOf: url(root)) } catch CocoaError.fileReadNoSuchFile
            where !FileManager.default.fileExists(atPath: root.appendingPathComponent("..kore.json.icloud").path) { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: ".kore.json is not valid JSON; fix or delete it"])
        }
        return object
    }

    /// Why a folder and format can't name the vault's daily notes, or nil
    /// (`dailySetupProblem`).
    static func problem(folder: String, format: String) -> String? {
        guard let normalized = normalize(folder) else { return "Use a folder inside the vault, without .. or hidden folders." }
        guard let parts = parse(trim(format)) else {
            return "Include YYYY, a month (MM, M, MMMM or MMM) and a day (DD, D or Do); text in [brackets] is kept as written."
        }
        let name = parts.map { part -> String in if case let .literal(text) = part { text } else { "x1" } }.joined()
        let sample = normalized.isEmpty ? name : "\(normalized)/\(name)"
        return normalize(sample) == sample ? nil : "The file name can’t leave the folder."
    }

    /// A vault-relative folder without outer slashes; nil when unsafe.
    static func normalize(_ folder: String) -> String? {
        let trimmed = trim(folder).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty { return "" }
        if trimmed.contains("\\") { return nil }
        let safe = trimmed.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != ".." && !$0.hasPrefix(".") }
        return safe ? trimmed : nil
    }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// The day a daily note's path is for, or nil for any other note.
    func date(of path: String) -> Date? {
        guard let day = day(of: path), Self.isCalendarDay(day) else { return nil }
        let digits = day.split(separator: "-").compactMap { Int($0) }
        var components = DateComponents()
        (components.year, components.month, components.day) = (digits[0], digits[1], digits[2])
        return Calendar.current.date(from: components)
    }

    /// The `YYYY-MM-DD` a path names, checked by its shape alone: a file named
    /// for 31 February is still a daily note (`dateFromDailyPath`).
    func day(of path: String) -> String? {
        guard path.utf8.reversed().starts(with: "dm.".utf8) else { return nil }
        let text = path as NSString
        guard let match = pattern.first(text) else { return nil }
        var year = 0, month = 0, day = 0
        var group = 1
        for part in parts {
            switch part {
            case .literal, .weekday: continue
            case .year: year = Int(text.substring(with: match.range(at: group))) ?? 0
            case .month(let style):
                let written = text.substring(with: match.range(at: group))
                month = style == .long || style == .short ? (Self.months.firstIndex { $0.hasPrefix(written) } ?? -1) + 1 : Int(written) ?? 0
            case .day: day = Int(text.substring(with: match.range(at: group))) ?? 0
            }
            group += 1
        }
        guard (1...12).contains(month), self.path(year: year, month: month, day: day).utf8.elementsEqual(path.utf8) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// A `YYYY-MM-DD` that is on the calendar (`isCalendarDate`).
    static func isCalendarDay(_ day: String) -> Bool {
        let bytes = Array(day.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
              bytes.indices.allSatisfy({ $0 == 4 || $0 == 7 || (bytes[$0] >= 48 && bytes[$0] <= 57) }) else { return false }
        let number = { (range: Range<Int>) in bytes[range].reduce(0) { $0 * 10 + Int($1) - 48 } }
        let (year, month, day) = (number(0..<4), number(5..<7), number(8..<10))
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        guard (1...12).contains(month), day >= 1 else { return false }
        return day <= [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
    }

    /// Vault-relative path of the daily note for `date` (local calendar day).
    func path(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return path(year: c.year ?? 0, month: c.month ?? 1, day: c.day ?? 1)
    }

    private func path(year: Int, month: Int, day: Int) -> String {
        let body = parts.map { part -> String in
            switch part {
            case let .literal(text): return text
            case .year: return String(format: "%04d", year)
            case let .month(style):
                switch style {
                case .padded: return String(format: "%02d", month)
                case .plain: return String(month)
                default:
                    guard (1...12).contains(month) else { return String(format: "%02d", month) }
                    return style == .long ? Self.months[month - 1] : String(Self.months[month - 1].prefix(3))
                }
            case let .day(style):
                switch style {
                case .padded: return String(format: "%02d", day)
                case .ordinal: return "\(day)\(Self.ordinalSuffix(day))"
                default: return String(day)
                }
            case let .weekday(style):
                let name = Self.weekdays[Self.weekday(year, month, day)]
                return style == .long ? name : String(name.prefix(3))
            }
        }.joined()
        return folder.isEmpty ? "\(body).md" : "\(folder)/\(body).md"
    }

    /// Sunday is 0. A day past its month counts on into the next, as JavaScript's dates do.
    private static func weekday(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let months = year * 12 + month - 1
        let (y, m) = (months / 12 - (months % 12 < 2 ? 1 : 0), months % 12)
        // Sakamoto's method.
        let offset = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4][m]
        return (((y + y / 4 - y / 100 + y / 400 + offset + day) % 7) + 7) % 7
    }

    private static func pattern(_ parts: [Part], folder: String) -> UnitPattern {
        func names(_ names: [String], _ style: Part.Style) -> String {
            names.map { style == .short ? String($0.prefix(3)) : $0 }.joined(separator: "|")
        }
        var source = "^" + NSRegularExpression.escapedPattern(for: folder.isEmpty ? "" : folder + "/")
        for part in parts {
            switch part {
            case .literal(let text): source += NSRegularExpression.escapedPattern(for: text)
            case .year: source += "([0-9]{4})"
            case .month(let style):
                source += style == .long || style == .short ? "(\(names(months, style)))" : style == .padded ? "([0-9]{2})" : "([0-9]{1,2})"
            case .day(let style):
                source += style == .padded ? "([0-9]{2})" : style == .plain ? "([0-9]{1,2})" : "([0-9]{1,2})(?:st|nd|rd|th)"
            case .weekday(let style): source += "(?:\(names(weekdays, style)))"
            }
        }
        return UnitPattern(source + "\\.md\\z")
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
        while let first = rest.first {
            if first == "[" {
                rest = rest.dropFirst()
                // A bracket nobody closes is not part of the name.
                guard let close = rest.firstIndex(of: "]") else { continue }
                parts.append(.literal(String(rest[..<close])))
                rest = rest[rest.index(after: close)...]
            } else if let (token, part) = tokens.first(where: { rest.hasPrefix($0.0) }) {
                parts.append(part)
                rest = rest.dropFirst(token.count)
            } else if first.isASCII, first.isLetter {
                return nil
            } else {
                parts.append(.literal(String(first)))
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

/// The `.obsidian` settings Kore follows (`vaultLayoutFromObsidian`,
/// packages/core/src/graph/vault-layout.ts). A file that says something of
/// the wrong type is ignored whole, as there.
struct ObsidianSettings {
    struct Daily {
        var folder: String?
        var format: String?
        var template: String?
    }

    /// The Periodic Notes daily when that plugin is on, else the core plugin's.
    let daily: Daily?
    /// Where templates live: the core plugin's folder, else Templater's.
    let templates: String?
    let dateFormat: String?
    let timeFormat: String?
    /// Notes are named after their files (`.obsidian/app.json` reads as settings).
    let namesFilesByTitle: Bool

    init(root: URL) {
        func json(_ name: String) -> Any? {
            (try? Data(contentsOf: root.appendingPathComponent(".obsidian/" + name))).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        }
        func settings(_ value: Any?, strings: [String]) -> [String: Any]? {
            guard let object = value as? [String: Any], strings.allSatisfy({ object[$0] == nil || object[$0] is String }) else { return nil }
            return object
        }
        func folder(_ value: Any?) -> String? {
            guard let folder = DailyLayout.normalize(value as? String ?? ""), !folder.isEmpty else { return nil }
            return folder
        }
        let plugins = json("community-plugins.json") as? [String] ?? []
        let dayKeys = ["folder", "format", "template", "templatePath"]
        var day: [String: Any]?
        if plugins.contains("periodic-notes"), let periodic = settings(json("plugins/periodic-notes/data.json"), strings: ["activeCalendarSet"]) {
            let sets = periodic["calendarSets"] as? [[String: Any]] ?? []
            let active = periodic["activeCalendarSet"] as? String
            day = settings((sets.first { $0["id"] as? String == active } ?? sets.first)?["day"] ?? periodic["daily"], strings: dayKeys)
        }
        if let day, day["enabled"] as? Bool == true {
            daily = Daily(folder: day["folder"] as? String, format: day["format"] as? String, template: day["templatePath"] as? String ?? day["template"] as? String)
        } else {
            daily = settings(json("daily-notes.json"), strings: ["folder", "format", "template"]).map {
                Daily(folder: $0["folder"] as? String, format: $0["format"] as? String, template: $0["template"] as? String)
            }
        }
        let core = settings(json("templates.json"), strings: ["folder", "dateFormat", "timeFormat"])
        templates = folder(core?["folder"])
            ?? folder(settings(json("plugins/templater-obsidian/data.json"), strings: ["templates_folder"])?["templates_folder"])
        dateFormat = core?["dateFormat"] as? String
        timeFormat = core?["timeFormat"] as? String
        namesFilesByTitle = settings(json("app.json"), strings: ["attachmentFolderPath", "newFileLocation", "newFileFolderPath"]) != nil
    }
}
