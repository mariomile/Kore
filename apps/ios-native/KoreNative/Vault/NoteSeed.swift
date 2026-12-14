import Foundation

extension NoteTemplates {
    // MARK: Periodic seeds

    /// The Markdown a note starts life with, or nil: today's daily note
    /// (`templates/daily.md` or the vault's Obsidian daily template) and any
    /// week's note (`templates/weekly.md`). Past and future days stay empty,
    /// as Tauri's `useDailyNoteSeed`. Nothing is written until the note is.
    static func seed(forPath path: String, dailyDate: Date?, vault: Vault, now: Date = .now) -> String? {
        let layout = Layout.load(root: vault.root)
        let templatePath: String, title: String, day: Date
        if let dailyDate {
            guard Calendar.current.isDate(dailyDate, inSameDayAs: now) else { return nil }
            templatePath = layout.dailyTemplate
            title = dayLabel(dailyDate)
            day = dailyDate
        } else if let week = IsoWeek(path: path) {
            templatePath = Layout.weekly
            title = week.title
            day = week.start
        } else {
            return nil
        }
        guard let source = try? vault.read(templatePath) else { return nil }
        // Kore's own templates drop their frontmatter; an Obsidian daily
        // template is copied whole, as Obsidian copies it.
        let template = templatePath == "templates/daily.md" || templatePath == Layout.weekly ? body(source) : source
        guard !template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let values = Values(
            title: title,
            date: layout.dateFormat.map { moment(day, $0) } ?? dayLabel(day),
            dateIso: isoDay(day),
            time: layout.timeFormat.map { moment(now, $0) } ?? DatePrefs.time(now),
            now: now
        )
        return expand(template, values)
    }
}
