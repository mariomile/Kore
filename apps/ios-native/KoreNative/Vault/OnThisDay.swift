import Foundation

/// "On this day" under a daily note, as Kore's iPhone section
/// (mobile/on-this-day.tsx, core's loadOnThisDay): the notes created on
/// this day, then each earlier year's daily note as a card with the notes
/// created that day under it, newest year first, ten years at most.
struct OnThisDay: Equatable {
    struct Year: Equatable {
        let year: Int
        let daily: NoteSummary?
        /// The daily's opening lines, one per line, as Tauri's card reads them.
        var excerpt: String = ""
        let made: [NoteSummary]
    }
    var made: [NoteSummary] = []
    var years: [Year] = []
    var isEmpty: Bool { made.isEmpty && years.isEmpty }
}

/// Every note's created day (`created:` or `date:` in its frontmatter, as
/// `YYYY-MM-DD`), read from the notes' heads once per vault load.
@MainActor
final class CreatedDays {
    static let shared = CreatedDays()
    private var key: (root: URL, revision: Int, count: Int)?
    private var days: [String: [String]] = [:]
    private var building: Task<[String: [String]], Never>?

    func days(in store: VaultStore) async -> [String: [String]] {
        let now = (store.vault.root, store.revision, store.notes.count)
        if let key, key == now { return days }
        if let building { return await building.value }
        let vault = store.vault, paths = store.notes.map(\.path)
        let task = Task.detached(priority: .utility) { vault.createdDays(of: paths) }
        building = task
        days = await task.value
        key = now
        building = nil
        return days
    }
}

extension Vault {
    /// Every `created:` and `date:` day of each note: core takes the earliest
    /// of those on the asked calendar day (`min(madeDay)`), not the first key.
    nonisolated func createdDays(of paths: [String]) -> [String: [String]] {
        var out = [[String]](repeating: [], count: paths.count)
        out.withUnsafeMutableBufferPointer { buffer in
            let buffer = buffer
            DispatchQueue.concurrentPerform(iterations: paths.count) { i in
                guard let handle = try? FileHandle(forReadingFrom: url(for: paths[i])) else { return }
                defer { try? handle.close() }
                let head = String(decoding: (try? handle.read(upToCount: 2048)) ?? Data(), as: UTF8.self)
                guard head.hasPrefix("---") else { return }
                for line in head.split(separator: "\n").dropFirst() {
                    if line.hasPrefix("---") { break }
                    guard line.hasPrefix("created:") || line.hasPrefix("date:") else { continue }
                    let value = line.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    let day = String(value.prefix(10))
                    if day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { buffer[i].append(day) }
                }
            }
        }
        var map: [String: [String]] = [:]
        for (i, days) in out.enumerated() where !days.isEmpty { map[paths[i]] = days }
        return map
    }
}

extension VaultStore {
    /// Worked out off the main thread: it reads up to fifty earlier dailies
    /// and their opening lines from disk, and goes through every note's
    /// created days, each time a daily's rail is built.
    func onThisDay(_ date: Date, yearLimit: Int = 10) async -> OnThisDay {
        let created = await CreatedDays.shared.days(in: self)
        let notes = self.notes, daily = self.daily, vault = self.vault
        return await Task.detached(priority: .userInitiated) {
            Self.onThisDay(date, yearLimit: yearLimit, notes: notes, created: created, daily: daily, vault: vault)
        }.value
    }

    nonisolated private static func onThisDay(_ date: Date, yearLimit: Int, notes: [NoteSummary], created: [String: [String]],
                                              daily: DailyLayout, vault: Vault) -> OnThisDay {
        let calendar = Calendar.current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = c.year, let month = c.month, let day = c.day else { return OnThisDay() }
        let iso = String(format: "%04d-%02d-%02d", year, month, day)
        let monthDay = String(iso.dropFirst(4))
        let byPath = Dictionary(notes.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var result = OnThisDay()
        var years: [Int: (daily: NoteSummary?, made: [NoteSummary])] = [:]
        // The templates folder, read once (core: kind = 'note' leaves templates out).
        let templates = NoteTemplates.Layout.load(root: vault.root).folder + "/"
        for (path, days) in created {
            guard let made = days.filter({ $0.hasSuffix(monthDay) && $0 <= iso }).min() else { continue }
            // Notes only: not a daily, not a template.
            guard let note = byPath[path], daily.date(of: path) == nil, !path.hasPrefix(templates) else { continue }
            if made == iso { result.made.append(note) } else { years[Int(made.prefix(4)) ?? 0, default: (nil, [])].made.append(note) }
        }
        for back in 1...50 {
            guard let earlier = calendar.date(byAdding: .year, value: -back, to: date) else { break }
            let path = daily.path(for: earlier)
            // The note list leaves daily notes out: read the file itself.
            if let note = byPath[path] ?? vault.summary(of: path), !note.preview.isEmpty {
                years[year - back, default: (nil, [])].daily = note
            } else {
                // That year's daily still in iCloud: asked for, and the
                // section reads again once it lands (the list reloads).
                let url = vault.url(for: path)
                if Vault.present(url), !FileManager.default.fileExists(atPath: url.path) {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                }
            }
        }
        result.made.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        result.years = years.keys.sorted(by: >).prefix(yearLimit).map { y in
            OnThisDay.Year(year: y, daily: years[y]?.daily, excerpt: years[y]?.daily.map { Self.excerpt(of: $0, in: vault) } ?? "", made: (years[y]?.made ?? []).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
        }
        return result
    }

    /// A note's first lines of text, markers off: Tauri's daily card.
    nonisolated static func excerpt(of note: NoteSummary, in vault: Vault, characters limit: Int = 400) -> String {
        guard let text = try? vault.read(note.path) else { return note.preview }
        let lines = NoteText.splitFrontmatter(text).1.components(separatedBy: "\n").compactMap { raw -> String? in
            var line = raw.trimmingCharacters(in: .whitespaces)
            for prefix in [#"^#{1,6}\s+"#, #"^[-*+]\s+(\[[ xX]\]\s+)?"#, #"^\d+[.)]\s+"#, #"^>\s?"#] {
                if let r = line.range(of: prefix, options: .regularExpression) { line.removeSubrange(r) }
            }
            line = line.replacingOccurrences(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, with: "$2", options: .regularExpression)
                .replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
            return line.isEmpty ? nil : line
        }
        // One paragraph, as Tauri's card: every line joins it and the view
        // cuts it at 3 lines with "…", so short lines never end it early.
        var out = ""
        for line in lines where out.count < limit { out += out.isEmpty ? line : " " + line }
        return out.isEmpty ? note.preview : out
    }
}
