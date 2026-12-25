import Foundation

/// A trial run's ear at the door (LivePageDoor): what the page was refused,
/// and what it asked for that no note has.
final class LivePageRehearsal: @unchecked Sendable {
    struct Heard: Sendable {
        var items = 0
        var refused: [String] = []
        var missing: [String] = []
        var absent: [String] = []
    }

    /// Every answer comes back empty, as in a vault that has none of it yet.
    let isEmpty: Bool
    /// A page that never rests still asks while this is read.
    private let lock = NSLock()
    private var soFar = Heard()
    var heard: Heard { lock.withLock { soFar } }

    init(isEmpty: Bool) { self.isEmpty = isEmpty }

    func heard(items: Int, missing: [String], absent: [String]) {
        lock.withLock {
            soFar.items += items
            for name in missing where !soFar.missing.contains(name) { soFar.missing.append(name) }
            for name in absent where !soFar.absent.contains(name) { soFar.absent.append(name) }
        }
    }

    func heard(_ refusal: LivePageDoor.Refusal) {
        lock.withLock { if !soFar.refused.contains(refusal.words) { soFar.refused.append(refusal.words) } }
    }
}

/// What a trial run found, for the agent that wrote the page: a pure reading
/// of what LivePageTrial measured.
struct LivePageFindings: Equatable, Sendable {
    /// One run: over the vault as it is, or as if it were empty.
    struct Run: Equatable, Sendable {
        var failure: String?
        var refused: [String] = []
        var missing: [String] = []
        var absent: [String] = []
        /// Notes, mentions and tasks it was given.
        var items = 0
        /// The lines a reader sees.
        var lines: [String] = []
        /// How far it runs past the side of a phone, in points.
        var overflow = 0
        var summary: LivePageSummary?
        /// It never came to rest.
        var isStuck = false
        /// The device never got to open it, which says nothing of the page.
        var wasOpened = true
    }

    let full: Run
    let empty: Run

    /// None of what it read is what it looks for: with every project up to
    /// date, a page of the quiet ones is its empty self.
    private var drawsTheSame: Bool { full.lines == empty.lines }

    /// Only then do the findings mean anything.
    var isTried: Bool { full.wasOpened && empty.wasOpened }

    /// Each has to be put right before the page is kept.
    var problems: [String] {
        var found: [String] = []
        for run in [full, empty] {
            let place = run == full ? "" : " when there is nothing to show"
            if let failure = run.failure { found.append("It stops with an error\(place): \(failure)") }
            if run.isStuck { found.append("It never stops asking or never answers\(place).") }
            if run.lines.isEmpty, run.failure == nil { found.append("It draws nothing\(place).") }
        }
        found += full.refused
        found += full.absent.map { "There is no \($0) in this vault: read only what is there." }
        if full.overflow > 0 { found.append("At a phone's width it runs \(full.overflow) points past the side: let it wrap, or stack its columns.") }
        if full.summary == nil, full.failure == nil { found.append("It never called `kore.summary`.") }
        // What an empty page says that a full one does not.
        if full.items > 0, !drawsTheSame, !empty.lines.isEmpty, !empty.lines.contains(where: { !full.lines.contains($0) && $0.contains(" ") }) {
            found.append("With nothing to show it says nothing: give it a line for that, such as “You are up to date”.")
        }
        var once: Set<String> = []
        return found.filter { once.insert($0).inserted }
    }

    /// Worth a second look, but no reason to refuse the page.
    var remarks: [String] {
        (full.missing.isEmpty ? [] : ["No note of the kind has: \(full.missing.joined(separator: ", "))."])
            + (full.items == 0 ? ["None of the notes it reads matches now, so only its empty state was seen."] : [])
            + (full.items > 0 && drawsTheSame ? ["It draws the same as in an empty vault: right only if none of the \(full.items) it read is what it looks for."] : [])
    }

    static let shownLimit = 1_500

    /// What it drew, for the agent to compare with what it was asked for.
    var shown: String { String(full.lines.joined(separator: "\n").prefix(Self.shownLimit)) }
}
