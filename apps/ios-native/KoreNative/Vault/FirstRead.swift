import Foundation

/// How far the first read of a vault is (Tauri #975's IndexProgress): the
/// list walks every file once when there is no index to answer from, and
/// on a big vault that takes long enough that lists and search look empty
/// for no reason.
struct FirstReadProgress: Equatable, Sendable {
    /// Files read so far.
    var done: Int
    /// Files in the listing.
    var total: Int
    /// Files actually read (a walk reads every file it passes).
    var worked: Int
    /// No earlier list answers while the read runs.
    var fromEmpty: Bool

    /// Below these a read ends before its progress is worth showing.
    static let minTotal = 100
    static let minWorked = 100

    /// Worth telling the user about: a from-empty read of a big vault that
    /// has really read notes.
    var shown: Bool { fromEmpty && total >= Self.minTotal && worked >= Self.minWorked }

    /// The one line every surface says it with, as on the Mac.
    var label: String { "Preparing notes… \(done.formatted()) of \(total.formatted())" }
}

/// Paces a read's progress: one tick every 250 ms at most. The start, the end
/// and a changed total go out at once. Each published tick redraws its
/// readers on the main thread the read is competing with.
struct ProgressPacer: Sendable {
    static let interval: Duration = .milliseconds(250)
    private var last: FirstReadProgress?
    private var at: ContinuousClock.Instant?

    /// Whether `next` goes out now.
    mutating func admit(_ next: FirstReadProgress, now: ContinuousClock.Instant) -> Bool {
        if next == last { return false }
        let tick = last.map { $0.total == next.total && $0.fromEmpty == next.fromEmpty } == true && next.done < next.total
        if tick, let at, now - at < Self.interval { return false }
        last = next
        at = now
        return true
    }
}
