import Foundation

/// The notes opened or edited last, newest first, without sorting the whole
/// vault: one pass keeping the best `limit` (Quick Open and a new pane's
/// launcher, both on an empty query). On a tie the note listed first wins,
/// as a stable sort would order them.
enum RecentNotes {
    static func top(_ notes: [NoteSummary], opens: [String: Date], limit: Int) -> [NoteSummary] {
        var top: [(note: NoteSummary, date: Date)] = []
        top.reserveCapacity(limit + 1)
        for note in notes {
            let date = opens[note.path] ?? note.modified
            if top.count == limit, let last = top.last, date <= last.date { continue }
            let index = top.firstIndex { $0.date < date } ?? top.count
            top.insert((note, date), at: index)
            if top.count > limit { top.removeLast() }
        }
        return top.map(\.note)
    }
}
