import Foundation
import Observation

/// From one version of a note to the next, word by word: a text that holds
/// both, and how much of what changed has happened. The order is the
/// reader's, top to bottom: nobody kept the order it was typed in.
struct VersionStep: Sendable {
    let diff: NoteVersions.Diff
    /// Where each changed word ends in `diff.text`.
    private let ends: [Int]

    /// The properties are left out, as the page leaves them out.
    init(from older: String?, to newer: String) {
        diff = NoteVersions.diff(before: older.map { String(NoteText.splitFrontmatter($0).1) }, after: String(NoteText.splitFrontmatter(newer).1))
        let text = diff.text as NSString
        ends = (diff.added + diff.removed).sorted { $0.location < $1.location }.flatMap { Self.wordEnds(in: $0, of: text) }
    }

    /// The first change, for a page to open on.
    var start: Int? { (diff.added + diff.removed).map(\.location).min() }

    /// How far down the text the changes have come with `part` of them done.
    func edge(at part: Double) -> Int {
        let done = Int((min(1, max(0, part)) * Double(ends.count)).rounded())
        // None yet: where the first one is, which the page has in sight.
        return done == 0 ? start ?? 0 : ends[done - 1]
    }

    /// With the changes come down to `edge`: the words now written, those not
    /// there yet, and those already taken out.
    func words(at edge: Int) -> (written: [NSRange], unwritten: [NSRange], gone: [NSRange]) {
        func above(_ range: NSRange) -> NSRange { NSRange(location: range.location, length: max(0, min(edge, NSMaxRange(range)) - range.location)) }
        func below(_ range: NSRange) -> NSRange { let start = max(range.location, min(edge, NSMaxRange(range))); return NSRange(location: start, length: NSMaxRange(range) - start) }
        return (diff.added.map(above).filter { $0.length > 0 }, diff.added.map(below).filter { $0.length > 0 }, diff.removed.map(above).filter { $0.length > 0 })
    }

    /// The part of the text that looks different once the changes have gone
    /// from one edge to another; nil when nothing does.
    func changed(from old: Int, to new: Int) -> NSRange? {
        let between = NSRange(location: min(old, new), length: abs(old - new))
        return (diff.added + diff.removed).map { NSIntersectionRange($0, between) }.filter { $0.length > 0 }.reduce(nil) { whole, range in whole.map { NSUnionRange($0, range) } ?? range }
    }

    /// The end of each word of `range`, the space after it included.
    private static func wordEnds(in range: NSRange, of text: NSString) -> [Int] {
        var ends: [Int] = [], at = range.location
        let end = NSMaxRange(range)
        while at < end {
            let space = text.rangeOfCharacter(from: .whitespacesAndNewlines, range: NSRange(location: at, length: end - at))
            guard space.location != NSNotFound else { break }
            let next = text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, range: NSRange(location: NSMaxRange(space), length: end - NSMaxRange(space)))
            at = next.location == NSNotFound ? end : next.location
            ends.append(at)
        }
        if ends.last != end { ends.append(end) }
        return ends
    }
}

/// Where a note's versions stand along a row as wide as the page: one bar
/// each, all as wide, the oldest first and the note as it is now last. Those
/// of one sitting stand together, and space parts the sittings.
struct RibbonShape: Equatable {
    struct Bar: Equatable {
        let x: Double
        let width: Double
        var middle: Double { x + width / 2 }
    }
    let bars: [Bar]

    /// `sittings`: the versions of each, in order.
    init(sittings: [Range<Int>], width: Double) {
        let count = sittings.last?.upperBound ?? 0
        guard count > 0, width > 0 else { bars = []; return }
        // Nearly a third of a crowded row goes to space, never more.
        let gap = sittings.count > 1 ? min(12, width * 0.3 / Double(sittings.count - 1)) : 0
        let slot = (width - gap * Double(sittings.count - 1)) / Double(count)
        let between = slot > 6 ? 2.0 : 0
        var bars: [Bar] = []
        for (index, sitting) in sittings.enumerated() {
            for version in sitting { bars.append(Bar(x: Double(version) * slot + Double(index) * gap, width: slot - (version == sitting.upperBound - 1 ? 0 : between))) }
        }
        self.bars = bars
    }

    /// Between which versions `x` is: 2.25 is a quarter of the way from the
    /// third to the fourth.
    func position(at x: Double) -> Double {
        guard let next = bars.firstIndex(where: { $0.middle >= x }) else { return Double(max(0, bars.count - 1)) }
        guard next > 0 else { return 0 }
        let from = bars[next - 1].middle, to = bars[next].middle
        return Double(next - 1) + (to > from ? (x - from) / (to - from) : 0)
    }

    func x(at position: Double) -> Double {
        guard !bars.isEmpty else { return 0 }
        let position = min(Double(bars.count - 1), max(0, position)), below = Int(position)
        guard below + 1 < bars.count else { return bars[below].middle }
        return bars[below].middle + (bars[below + 1].middle - bars[below].middle) * (position - Double(below))
    }

    /// Of `sittings`, those with room over them for a mark `width` wide,
    /// the latest first in line for it.
    func signed(_ sittings: [Range<Int>], width: Double) -> [Range<Int>] {
        var room = Double.infinity, signed: [Range<Int>] = []
        for sitting in sittings.reversed() where bars.indices.contains(sitting.lowerBound) && bars[sitting.lowerBound].x + width <= room {
            signed.append(sitting)
            room = bars[sitting.lowerBound].x - 2
        }
        return signed.reversed()
    }
}

/// A note's versions under the hand: the one picked, and while a finger or
/// the pointer goes along the ribbon, what the note reads between two of them.
@MainActor @Observable
final class VersionScrub {
    struct Version: Sendable {
        let id: String
        let date: Date
        /// The same for all one writer wrote.
        let writer: String
        let text: String
    }

    /// What the page shows: the way into version `into`, all of it with what
    /// changed marked (`edge` nil), or its changes come down to `edge`.
    struct Shown: Equatable {
        let into: Int
        let edge: Int?
    }

    /// Oldest first.
    private(set) var versions: [Version] = []
    private(set) var sittings: [Range<Int>] = []
    private(set) var picked = 0
    /// Where the hand is along them, nil when it is off the ribbon.
    private(set) var hand: Double?
    /// The drag was called off: the rest of it does nothing.
    @ObservationIgnored private var isOff = false
    @ObservationIgnored private var steps: [Int: VersionStep] = [:]
    @ObservationIgnored private var reading: Task<Void, Never>?

    /// The version the hand is nearest to, else the one picked.
    var nearest: Int { hand.map { Int($0.rounded()) } ?? picked }

    /// Shows `versions`, any order (the newer first of two kept in the same
    /// second); `id` picked, else the last one.
    func show(_ versions: [Version], picking id: String?) {
        self.versions = versions.enumerated().sorted { ($0.element.date, $1.offset) < ($1.element.date, $0.offset) }.map(\.element)
        sittings = Self.sittings(self.versions)
        picked = self.versions.firstIndex { $0.id == id } ?? max(0, versions.count - 1)
        hand = nil
        steps = [:]
        readAhead()
    }

    /// One writer's versions, each within half an hour of the one before.
    static func sittings(_ versions: [Version]) -> [Range<Int>] {
        var found: [Range<Int>] = []
        for (index, version) in versions.enumerated() {
            let before = index > 0 ? versions[index - 1] : nil
            if let before, let last = found.last, before.writer == version.writer, version.date.timeIntervalSince(before.date) * 1000 <= Double(ActivitySession.gapMs) {
                found[found.count - 1] = last.lowerBound..<index + 1
            } else {
                found.append(index..<index + 1)
            }
        }
        return found
    }

    // MARK: The hand

    func drag(to position: Double) {
        guard !isOff else { return }
        hand = min(Double(max(0, versions.count - 1)), max(0, position))
    }

    /// The nearest version is the one picked.
    func letGo() {
        picked = nearest
        hand = nil
        isOff = false
    }

    /// The drag under way is called off: what was picked stays.
    func cancel() {
        isOff = hand != nil
        hand = nil
    }

    func pick(_ id: String) {
        hand = nil
        if let index = versions.firstIndex(where: { $0.id == id }) { picked = index }
    }

    func move(by: Int) {
        guard !versions.isEmpty else { return }
        hand = nil
        picked = min(versions.count - 1, max(0, picked + by))
    }

    /// To the first version of the sitting before, or the last of the one after.
    func moveSitting(by: Int) {
        guard let at = sittings.firstIndex(where: { $0.contains(picked) }) else { return }
        hand = nil
        picked = by < 0 ? (picked > sittings[at].lowerBound ? sittings[at].lowerBound : sittings[max(0, at - 1)].lowerBound)
            : (picked < sittings[at].upperBound - 1 ? sittings[at].upperBound - 1 : sittings[min(sittings.count - 1, at + 1)].upperBound - 1)
    }

    // MARK: What it reads

    var shown: Shown? {
        guard !versions.isEmpty else { return nil }
        guard let hand else { return Shown(into: picked, edge: nil) }
        let into = min(versions.count - 1, Int(hand.rounded(.down)) + 1)
        return Shown(into: into, edge: step(into: into).edge(at: hand - Double(into - 1)))
    }

    func step(into index: Int) -> VersionStep {
        if let step = steps[index] { return step }
        let step = VersionStep(from: index > 0 ? versions[index - 1].text : nil, to: versions[index].text)
        steps[index] = step
        return step
    }

    /// The steps the hand can come to are worked out before it does, off the
    /// main thread, the latest first.
    private func readAhead() {
        reading?.cancel()
        let versions = versions
        reading = Task { [weak self] in
            for index in versions.indices.reversed() {
                let step = await Task.detached(priority: .utility) { VersionStep(from: index > 0 ? versions[index - 1].text : nil, to: versions[index].text) }.value
                guard let self, !Task.isCancelled else { return }
                if steps[index] == nil { steps[index] = step }
            }
        }
    }
}
