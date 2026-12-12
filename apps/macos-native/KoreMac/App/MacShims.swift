import Foundation

/// The iPhone puts every note in Spotlight as an iOS 27 `NoteEntity`; the Mac
/// build leaves Spotlight for a later slice, so the shared store's calls land
/// here and do nothing.
enum NoteSearchIndex {
    static func replaceAll(with notes: [NoteSummary]) async {}
    static func update(_ note: NoteSummary) async {}
    static func remove(_ path: String) async {}
}

// TEMPORARY until the Native thread moves these into Vault/ (asked
// 2026-12-12): the shared store calls them, the iPhone defines them in UI
// files the Mac does not compile. Delete this block when that move merges.
extension Notification.Name {
    static let koreNoteChangedOnDisk = Notification.Name("koreNoteChangedOnDisk")
    static let koreFilesChangedOnDisk = Notification.Name("koreFilesChangedOnDisk")
    static let koreRetireEditor = Notification.Name("koreRetireEditor")
    static let koreAddTag = Notification.Name("koreAddTag")
}

extension Vault {
    func frontmatter(of paths: [String]) -> [String: [String: FrontmatterValue]] {
        var out: [String: [String: FrontmatterValue]] = [:]
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            guard let handle = try? FileHandle(forReadingFrom: url(for: paths[i])) else { return }
            defer { try? handle.close() }
            let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
            guard head.hasPrefix("---") else { return }
            let values = Dictionary(NoteText.frontmatterValues(head).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            lock.lock(); out[paths[i]] = values; lock.unlock()
        }
        return out
    }
}

/// TEMPORARY (same move request): the frontmatter keys Kore owns, from the
/// iPhone's UI/NoteFields.swift, which the shared type schema reads.
enum NoteField {
    static let reserved: Set<String> = ["id", "title", "aliases", "private", "pinned", "gist", "ignoredContacts", "lore", "properties", "template", "cover", "cover_y", "icon", "kore", "koreCollection", "tags", "up"]
}

/// TEMPORARY (same move request): the shared store's write hook. The iPhone's
/// version (Intents/NoteIntents.swift) also reloads widgets and Spotlight,
/// which the Mac build does not have yet.
func noteChanged(_ path: String) {}

/// TEMPORARY (same move request): from the iPhone's UI/WeeklyNote.swift,
/// which the shared NoteSeed reads; the file also holds an iPhone view.
/// An ISO week (Monday to Sunday, in the year that holds its Thursday) and
/// its note, `weekly/2026-W47.md`: the same file the Mac app and Obsidian's
/// Periodic Notes use (`weeklyPath` in packages/core/src/graph/weekly.ts).
struct IsoWeek: Equatable {
    let year: Int
    let week: Int

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }()

    init(date: Date) {
        let parts = Self.calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        year = parts.yearForWeekOfYear ?? 1970
        week = parts.weekOfYear ?? 1
    }

    /// The week a `weekly/YYYY-Www.md` path names; nil for any other path
    /// and for a week the year does not have (`2026-W60`).
    init?(path: String) {
        guard path.hasPrefix("weekly/"), path.hasSuffix(".md") else { return nil }
        let key = path.dropFirst("weekly/".count).dropLast(3)
        let parts = key.split(separator: "-")
        guard parts.count == 2, parts[1].hasPrefix("W"), let year = Int(parts[0]), let week = Int(parts[1].dropFirst()) else { return nil }
        var components = DateComponents()
        components.yearForWeekOfYear = year
        components.weekOfYear = week
        components.weekday = 2
        guard let monday = Self.calendar.date(from: components) else { return nil }
        let resolved = IsoWeek(date: monday)
        guard resolved.year == year, resolved.week == week else { return nil }
        self = resolved
    }

    var key: String { String(format: "%04d-W%02d", year, week) }
    var path: String { "weekly/\(key).md" }
    var title: String { "Week \(week)" }

    var summary: NoteSummary {
        NoteSummary(path: path, title: title, preview: "", modified: .now, folder: "weekly")
    }

    var start: Date {
        var components = DateComponents()
        components.yearForWeekOfYear = year
        components.weekOfYear = week
        components.weekday = 2
        return Self.calendar.date(from: components) ?? .now
    }

    var days: [Date] { (0..<7).compactMap { Self.calendar.date(byAdding: .day, value: $0, to: start) } }

    func adding(weeks: Int) -> IsoWeek {
        IsoWeek(date: Self.calendar.date(byAdding: .day, value: weeks * 7, to: start) ?? start)
    }

    /// `Dec 1 – 7, 2026`, as Kore's `formatWeekRange`, in the phone's
    /// locale (`7–13 Dec 2026` in British English). An interval format, so a
    /// same-month week never prints a bare "day and year" pattern.
    var range: String {
        (start..<(days.last ?? start)).formatted(.interval.month(.abbreviated).day().year())
    }
}
