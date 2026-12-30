import Foundation

// What the Activity page says about a session, the same on the iPhone and
// the Mac, and the one log each open vault has.

extension ActivityModel {
    /// Under a session's title: "Claude · 14:02 · 3 notes".
    func line(_ session: ActivitySession, working: Set<String> = [], in store: VaultStore) -> String {
        let who = session.author.label
        if undone(session) != nil { return "\(who) · undone" }
        if isLive(session, working: working) { return "\(who) · Writing in \(store.shownTitle(session.writes[0].path))" }
        return "\(who) · \(moment(session)) · \(session.notes.count == 1 ? "1 note" : "\(session.notes.count) notes")"
    }

    /// Over an open session: "Claude · 14:02 to 14:14".
    func span(_ session: ActivitySession, working: Set<String> = []) -> String {
        let start = DatePrefs.time(Date(timeIntervalSince1970: Double(session.startMs) / 1000)), end = DatePrefs.time(session.end)
        let when = if !keepsTexts(session) { moment(session) } else if isLive(session, working: working) { "Started \(start)" } else {
            start == end ? start : "\(start) to \(end)"
        }
        return "\(session.author.label) · \(when)"
    }

    /// The hour, or the day of one too old for its words.
    private func moment(_ session: ActivitySession) -> String {
        keepsTexts(session) ? DatePrefs.time(session.end) : NoteVersions.dayLabel(session.end)
    }

    /// Beside a session's Undo or Put back; nil when there is nothing to say.
    func footer(_ session: ActivitySession, working: Set<String> = []) -> String? {
        if let undone = undone(session) { return NoteUndo.words(stayed: undone.notes.reduce(0) { $0 + $1.stayed }) }
        if isLive(session, working: working) { return "\(session.author.label) is still writing." }
        return nil
    }

    static let tooOld = "After 90 days Kore keeps who, when and which notes."
}

extension ActivityModel.Host {
    /// `left` closes the pages of the notes that are gone.
    @MainActor init(_ store: VaultStore, left: @escaping @MainActor ([Departure]) async -> Void = { _ in }) {
        self.init(
            settle: { _ = await NoteWrites.shared.settled(store.vault.url(for: $0)) },
            changed: { outcome in
                for path in outcome.restored { store.noteChangedOnDisk(path) }
                for departure in outcome.departures { store.noteRemovedOnDisk(departure.path) }
                await left(outcome.departures)
            }
        )
    }
}

extension ActivityModel {
    private static var last: (key: String, model: ActivityModel)?

    /// The log of the vault in `store`, kept while the same vault is read from
    /// the same `place`, so the page opens on what it showed.
    static func shared(of store: VaultStore, from source: any ActivitySource, place: String, host: Host) -> ActivityModel {
        let key = "\(place) \(store.vault.root.path)"
        if let last, last.key == key { return last.model }
        let model = ActivityModel(source: source, vault: store.vault, undone: UndoneSessions(of: store.vault.root), host: host)
        last = (key, model)
        return model
    }
}

extension VaultStore {
    /// A daily note by its day ("Thursday, December 10"), others by title.
    func shownTitle(_ path: String) -> String {
        if let day = dailyDate(of: path) { return DatePrefs.mobileDayTitle(day) }
        return note(at: path)?.title ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
