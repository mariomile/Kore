import Foundation

/// A note's Undo and Redo: one list of what changed in its text, whoever
/// changed it (a key, the keyboard's correction, a paste, the editor's own
/// edits), so each step is undone against the very text it left.
///
/// It keeps its own copy of the text and is told of every change
/// (`changed(to:edited:delta:)`), as the text storage reports it. Changes
/// made in one event are one step; typing, and deleting, go on in one step
/// while the caret stays where it was left.
final class TextHistory {
    /// `old` stood at `at`; `new` stands there now. Both are the storage's
    /// own units: an edit can leave half an emoji, which a String can't hold,
    /// and Undo must find it again to make the emoji whole.
    struct Change: Equatable {
        fileprivate(set) var at: Int
        fileprivate(set) var old: [UInt16]
        fileprivate(set) var new: [UInt16]

        /// What `new` replaces.
        var range: NSRange { NSRange(location: at, length: old.count) }
        /// `new`, to put in the text. Made from its units, not decoded, so a
        /// half stays a half on its way to the storage.
        var string: String { NSString(characters: new, length: new.count) as String }
        /// The change that takes this one back.
        var inverse: Change { Change(at: at, old: new, new: old) }
    }

    /// What can still join a step.
    private enum Run { case letters, deletions, closed }

    private struct Step {
        var changes: [Change]
        /// The selection before it, and after.
        var before: NSRange
        var after: NSRange
        var run: Run

        /// The caret right after its last change.
        var end: NSRange { NSRange(location: changes.last.map { $0.at + $0.new.count } ?? after.location, length: 0) }
    }

    /// What is known of the event under way.
    private struct Turn {
        /// What the key writes, none for a deletion; nil when no key does it.
        var letters: String?
        var before: NSRange?
        /// The key writes over letters nobody selected: a correction.
        var corrects = false
        /// How much the key itself goes over.
        var over = 0
        /// The last step is this event's already.
        var hasStep = false
        /// It goes on with letters not yet settled (Japanese, dictation).
        var isComposing = false
    }

    private var text: [UInt16]
    private var undos: [Step] = []
    private var redos: [Step] = []
    private var turn = Turn()
    /// While a step is taken back: what that changes, the step for the other way.
    private var reversed: [Change]?

    /// Called for each new step, not for what joins the last one.
    var onStep: (() -> Void)?

    init(_ text: NSString) { self.text = text.units() }

    var canUndo: Bool { !undos.isEmpty }
    var canRedo: Bool { !redos.isEmpty }
    /// Whether the next Undo takes back typing or deleting.
    var undoesTyping: Bool { undos.last.map { $0.run != .closed } ?? false }

    // MARK: Hearing of changes

    /// Before a key: the letters it writes, none for a deletion, what they
    /// go over, and the selection it finds. An event of its own: it ends the
    /// one before.
    func willType(_ letters: String, over range: NSRange, selection: NSRange, isComposing: Bool) {
        endTurn(selection: selection, isComposing: isComposing)
        turn.letters = letters
        turn.before = selection
        turn.corrects = range.length > 0 && selection.length == 0
        turn.over = range.length
    }

    /// Before an edit of the app's own: a picked link, the toolbar, a moved block.
    func willEdit(selection: NSRange) {
        turn.letters = nil
        if turn.before == nil { turn.before = selection }
    }

    /// The text is `next` now: `edited` of it is new, and it grew by `delta`.
    func changed(to next: NSString, edited: NSRange, delta: Int) {
        let replaced = NSRange(location: edited.location, length: edited.length - delta)
        guard replaced.length >= 0, NSMaxRange(replaced) <= text.count, text.count + delta == next.length else { return clear(next) }
        let new = next.units(in: edited), stretch = replaced.location..<NSMaxRange(replaced)
        let change = Self.change(at: edited.location, from: Array(text[stretch]), to: new, near: turn.before?.location)
        text.replaceSubrange(stretch, with: new)
        guard let change else { return }
        if reversed != nil {
            reversed?.append(change)
            return
        }
        redos = []
        let run = self.run(of: change)
        if turn.hasStep || turn.isComposing || goesOn(change, run) {
            add(change)
            if run == .closed { undos[undos.count - 1].run = .closed }
        } else {
            let caret = NSRange(location: NSMaxRange(change.range), length: 0)
            undos.append(Step(changes: [change], before: turn.before ?? caret, after: caret, run: run))
            onStep?()
        }
        turn.hasStep = true
    }

    /// The event is over: where it left the selection, and whether letters
    /// are being composed.
    func endTurn(selection: NSRange, isComposing: Bool) {
        if turn.hasStep, let last = undos.indices.last {
            // The text view can tell of a key before it moves the caret.
            let isLate = turn.letters != nil && selection == turn.before && undos[last].run != .closed
            undos[last].after = isLate ? undos[last].end : selection
        }
        turn = Turn(isComposing: isComposing && (turn.hasStep || turn.isComposing))
    }

    /// What comes next is a step of its own.
    func seal() {
        if let last = undos.indices.last { undos[last].run = .closed }
    }

    /// Another text, or one changed by somebody else: nothing to take back.
    func clear(_ next: NSString) {
        text = next.units()
        undos = []
        redos = []
        turn = Turn()
        if reversed != nil { reversed = [] }
    }

    private func run(of change: Change) -> Run {
        guard let letters = turn.letters else { return .closed }
        if letters.isEmpty {
            // More than the key goes over is a marker the editor takes off; a
            // block break that goes with the last letter is none.
            let marks = change.old.count { !Self.isNewline($0) } > turn.over
            return !marks && change.new.allSatisfy(Self.isNewline) ? .deletions : .closed
        }
        guard !letters.allSatisfy(\.isNewline), letters != "\t" else { return .closed }
        // A correction, or what the editor makes of the letters (`->` an arrow).
        if turn.corrects || !change.old.isEmpty && turn.before?.length == 0 { return .closed }
        return .letters
    }

    private static func isNewline(_ unit: UInt16) -> Bool { unit == 10 || unit == 13 }

    /// Whether `change` carries on the last step: the same kind of key, with
    /// the caret where that step left it.
    private func goesOn(_ change: Change, _ run: Run) -> Bool {
        guard let last = undos.last, run != .closed, last.run == run, last.after.length == 0, turn.before == last.after else { return false }
        return change.at <= last.after.location && last.after.location <= NSMaxRange(change.range)
    }

    /// Adds `change` to the last step; letters in a row are one change.
    private func add(_ change: Change) {
        let step = undos.count - 1, last = undos[step].changes.count - 1
        let previous = undos[step].changes[last]
        if change.old.isEmpty, previous.old.isEmpty, change.at == previous.at + previous.new.count {
            undos[step].changes[last].new += change.new
        } else if change.new.isEmpty, previous.new.isEmpty, NSMaxRange(change.range) == previous.at {
            undos[step].changes[last].at = change.at
            undos[step].changes[last].old = change.old + previous.old
        } else {
            undos[step].changes.append(change)
        }
    }

    /// The least that turns `old` into `new`, never half a character; nil
    /// for the same text. A space typed before a space could be either of
    /// them: it is the one at the caret, `near`.
    private static func change(at start: Int, from before: [UInt16], to after: [UInt16], near: Int?) -> Change? {
        if before.isEmpty != after.isEmpty { return Change(at: start, old: before, new: after) }
        guard before != after else { return nil }
        let least = trim(before, after, headAtMost: .max)
        guard let near, start + least.head > near else { return cut(before, after, least, start) }
        let atCaret = trim(before, after, headAtMost: max(0, near - start))
        return cut(before, after, atCaret.head + atCaret.tail == least.head + least.tail ? atCaret : least, start)
    }

    /// How much the two share at each end.
    private static func trim(_ before: [UInt16], _ after: [UInt16], headAtMost limit: Int) -> (head: Int, tail: Int) {
        let shorter = min(before.count, after.count)
        var head = 0
        while head < min(shorter, limit), before[head] == after[head] { head += 1 }
        if head > 0, UTF16.isLeadSurrogate(before[head - 1]) { head -= 1 }
        var tail = 0
        while tail < shorter - head, before[before.count - 1 - tail] == after[after.count - 1 - tail] { tail += 1 }
        if tail > 0, UTF16.isTrailSurrogate(before[before.count - tail]) { tail -= 1 }
        return (head, tail)
    }

    private static func cut(_ before: [UInt16], _ after: [UInt16], _ shared: (head: Int, tail: Int), _ start: Int) -> Change {
        Change(at: start + shared.head,
               old: Array(before[shared.head..<(before.count - shared.tail)]),
               new: Array(after[shared.head..<(after.count - shared.tail)]))
    }

    // MARK: Taking back

    /// Takes the last step back: `write` puts each change in the text (which
    /// tells `changed`), then `settle` gets the selection to set. What
    /// `settle` changes besides goes with the step.
    func undo(write: (Change) -> Void, settle: (NSRange) -> Void) {
        guard let step = undos.popLast(), let back = reverse(step, write, settle) else { return }
        redos.append(back)
        seal()
    }

    /// Does the last step taken back again.
    func redo(write: (Change) -> Void, settle: (NSRange) -> Void) {
        guard let step = redos.popLast(), let back = reverse(step, write, settle) else { return }
        undos.append(back)
        seal()
    }

    /// The step that undoes the undoing; nil when nothing changed.
    private func reverse(_ step: Step, _ write: (Change) -> Void, _ settle: (NSRange) -> Void) -> Step? {
        reversed = []
        for change in step.changes.reversed() { write(change.inverse) }
        settle(step.before)
        let changes = reversed ?? []
        reversed = nil
        turn = Turn()
        return changes.isEmpty ? nil : Step(changes: changes, before: step.after, after: step.before, run: .closed)
    }
}

private extension NSString {
    /// The UTF-16 units of `range`, or of the whole text, as they are.
    func units(in range: NSRange? = nil) -> [UInt16] {
        let range = range ?? NSRange(location: 0, length: length)
        guard range.length > 0 else { return [] }
        return [UInt16](unsafeUninitializedCapacity: range.length) { buffer, count in
            guard let start = buffer.baseAddress else { return }
            getCharacters(start, range: range)
            count = range.length
        }
    }
}
