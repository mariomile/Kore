import Foundation

/// How a note shows as a source at the foot of another page, alike on Mac
/// and iPhone: its name, and the icon and the word for what it is.
struct SourceLook: Hashable, Sendable {
    let title: String
    /// A daily note's day of the month: its icon.
    var day: Int?
    /// What the note is; nil for a daily note and one of no type.
    var type: NoteType?

    /// "Meeting", "Daily note", "Note".
    var kind: String { day == nil ? type?.name ?? "Note" : "Daily note" }
}

/// One row at the foot of a page: a source, and its lines about that page.
struct FootItem: Identifiable {
    let note: NoteSummary
    let look: SourceLook
    /// At the right end: when the note is from, and on the Mac what it is.
    var detail = ""
    var quotes: [SourceQuote] = []
    var id: String { note.path }
}

extension VaultStore {
    func look(of note: NoteSummary) -> SourceLook {
        let day = daily.date(of: note.path).map { Calendar.current.component(.day, from: $0) }
        return SourceLook(title: note.sourceTitle, day: day, type: day == nil ? types(of: note.path).first : nil)
    }
}

extension Backlink {
    /// What stands at the right of its row: when it is from, or how often it
    /// links here while the list is sorted by that. A day's name has its date.
    func detail(sortedBy field: BacklinkSort.Field, isDaily: Bool) -> String? {
        if field == .mentions { return mentions == 1 ? "1 mention" : "\(mentions) mentions" }
        return isDaily ? nil : DatePrefs.shortDate(date)
    }
}

extension OnThisDay {
    /// The section's rows: each earlier year's day with its words and the
    /// notes made then, newest year first, and the ones made on `day` itself.
    @MainActor func items(on day: Date, in store: VaultStore) -> [FootItem] {
        let year = Calendar.current.component(.year, from: day)
        func made(_ notes: [NoteSummary], _ detail: String) -> [FootItem] {
            notes.map { FootItem(note: $0, look: store.look(of: $0), detail: detail) }
        }
        return years.flatMap { entry in
            let ago = year - entry.year == 1 ? "1 year ago" : "\(year - entry.year) years ago"
            return [entry.day(ago, in: store)].compactMap(\.self) + made(entry.made, "Created \(ago)")
        } + made(self.made, "Created this day")
    }
}

extension OnThisDay.Year {
    /// That year's daily note, its words as a reader sees them: `[label](url)`
    /// by its label, no marks.
    @MainActor fileprivate func day(_ ago: String, in store: VaultStore) -> FootItem? {
        guard let daily, let date = store.daily.date(of: daily.path) else { return nil }
        let words = LatestDecision.plainInline(excerpt.isEmpty ? daily.preview : excerpt)
        let look = SourceLook(title: DatePrefs.weekdayYearDate(date), day: Calendar.current.component(.day, from: date))
        return FootItem(note: daily, look: look, detail: ago, quotes: words.isEmpty ? [] : [.words(words)])
    }
}
