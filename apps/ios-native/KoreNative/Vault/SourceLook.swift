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

extension NoteSummary {
    /// The name as a source: a day with its weekday and year ("Tue, December
    /// 22nd, 2026"), since the days in one list can be years apart.
    var sourceTitle: String { Self.day(titled: title).map { DatePrefs.dayLabel($0) } ?? title }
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
