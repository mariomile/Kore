import AppKit

/// Shift with the arrows: one end of the selection moves, a letter, a word or a
/// row, and the other stays (`fixedEnd`).
///
/// These steps never leave the end that moves where nobody sees it, and from a
/// line's first word, or over marks out of sight, it steps as the caret does
/// (`FirstWordSteps`). Next to a hidden marker AppKit can also lose the end
/// that stays; the step is then made again from the end that moves. Whole
/// blocks are left to `BlockSelect`, and a selection whose fixed end Kore never
/// saw to AppKit.
extension MacNoteTextView {
    private typealias Direction = NSTextSelectionNavigation.Direction

    override func moveForwardAndModifySelection(_ sender: Any?) {
        extend(.forward, by: .letter) { super.moveForwardAndModifySelection(sender) }
    }

    override func moveBackwardAndModifySelection(_ sender: Any?) {
        extend(.backward, by: .letter) { super.moveBackwardAndModifySelection(sender) }
    }

    override func moveRightAndModifySelection(_ sender: Any?) {
        extend(.right, by: .letter) { super.moveRightAndModifySelection(sender) }
    }

    override func moveLeftAndModifySelection(_ sender: Any?) {
        extend(.left, by: .letter) { super.moveLeftAndModifySelection(sender) }
    }

    override func moveWordForwardAndModifySelection(_ sender: Any?) {
        extend(.forward, by: .word) { super.moveWordForwardAndModifySelection(sender) }
    }

    override func moveWordBackwardAndModifySelection(_ sender: Any?) {
        extend(.backward, by: .word) { super.moveWordBackwardAndModifySelection(sender) }
    }

    override func moveWordRightAndModifySelection(_ sender: Any?) {
        extend(.right, by: .word) { super.moveWordRightAndModifySelection(sender) }
    }

    override func moveWordLeftAndModifySelection(_ sender: Any?) {
        extend(.left, by: .word) { super.moveWordLeftAndModifySelection(sender) }
    }

    override func moveUpAndModifySelection(_ sender: Any?) {
        extend(.up, by: .letter) { super.moveUpAndModifySelection(sender) }
    }

    override func moveDownAndModifySelection(_ sender: Any?) {
        extend(.down, by: .letter) { super.moveDownAndModifySelection(sender) }
    }

    /// The end of the selection that the next key with Shift moves, the caret
    /// when nothing is selected; nil when Kore never saw which one stays.
    var movingEnd: Int? {
        let selected = selectedRange()
        return switch fixedEnd {
        case _ where selected.length == 0: selected.location
        case selected.location: NSMaxRange(selected)
        case NSMaxRange(selected): selected.location
        default: nil
        }
    }

    private func extend(_ direction: Direction, by reach: Reach, appKitStep: () -> Void) {
        let selected = selectedRange()
        // Only a key: a delete by word asks for AppKit's own range (`deleteShown`).
        guard arrow?.extends == true, session?.blockMode != true, let moving = movingEnd else { return appKitStep() }
        let fixed = selected.location == moving ? NSMaxRange(selected) : selected.location
        if direction != .up, direction != .down {
            let next = place(forward: isForward(direction, at: moving), from: moving, by: reach)
            if isOwnStep(from: moving, to: next) {
                guard let next else { return }
                return select(settled(held(next, by: reach, at: fixed, from: moving), from: moving, fixed: fixed), back: next < fixed)
            }
        }
        if direction == .up || direction == .down, let map = caretMap, let row = rowStep(from: moving, on: map) {
            let end = direction == .up ? row.location : NSMaxRange(row)
            return select(settled(end, from: moving, fixed: fixed), back: end < fixed)
        }
        // Past the marks beside it: a step that ends among them shows nothing.
        let start = direction == .up || direction == .down ? moving : isForward(direction, at: moving) ? afterMarks(moving) : beforeMarks(moving)
        func ownStep() -> Int { held(step(direction, by: reach, from: start), by: reach, at: fixed, from: moving) }
        var isAsked = false
        // AppKit may have lost the end that stays, or have moved that one and
        // found nowhere to go: neither says where the other end lands.
        extending = { found in
            isAsked = true
            let isLost = found == selected || (found.location != fixed && NSMaxRange(found) != fixed)
            var end = isLost ? ownStep() : found.location == fixed ? NSMaxRange(found) : found.location
            if start != moving, self.seenPlace(end) == self.seenPlace(moving) { end = ownStep() }
            return self.settled(end, from: moving, fixed: fixed)
        }
        appKitStep()
        extending = nil
        if !isAsked {
            let end = ownStep()
            select(settled(end, from: moving, fixed: fixed), back: end < fixed)
        }
    }

    /// A word's step stops at the end that stays, as AppKit's does, and turns
    /// from there with the next one.
    private func held(_ end: Int, by reach: Reach, at fixed: Int, from moving: Int) -> Int {
        reach == .word && min(moving, end) < fixed && fixed < max(moving, end) ? fixed : end
    }

    /// What is selected once the end that moves is where it goes (`shown`): a
    /// mark is in it only with the one it goes with, and with no letter left
    /// the caret is back at the end that stays.
    private func settled(_ proposed: Int, from moving: Int, fixed: Int) -> NSRange {
        let end = shown(proposed, from: moving)
        let taken = wholePairs(in: NSRange(location: min(fixed, end), length: abs(end - fixed)))
        return taken.length > 0 ? taken : NSRange(location: seenPlace(fixed), length: 0)
    }

    /// Where the end that moves can be seen: past a folded section and a line
    /// out of sight, the way it goes and in its column, and out of a marker.
    private func shown(_ proposed: Int, from moving: Int) -> Int {
        guard proposed != moving else { return proposed }
        let isForward = proposed > moving, map = caretMap
        let next = map?.line(at: proposed) == .unseen ? map?.stop(at: proposed, from: NSRange(), forward: isForward) : nil
        let end = next.map { place(on: $0, forward: isForward) } ?? proposed
        return firstWord(after: end) ?? end
    }

    private func isForward(_ direction: Direction, at offset: Int) -> Bool {
        switch direction {
        case .right: !isRightToLeft(at: offset)
        case .left: isRightToLeft(at: offset)
        default: direction == .forward
        }
    }

    /// AppKit takes the start of a range it is given as the end that stays, so
    /// one that grows backward is its answer to a key that goes back.
    private func select(_ taken: NSRange, back: Bool) {
        var isAsked = false
        if back, taken.length > 0 {
            extending = { _ in
                isAsked = true
                return taken
            }
            super.moveWordBackwardAndModifySelection(nil)
            extending = nil
        }
        if !isAsked { setSelectedRange(taken) }
        scrollRangeToVisible(NSRange(location: back ? taken.location : NSMaxRange(taken), length: 0))
    }

    /// Where a caret at `offset` goes, by AppKit's own rules; from the text's
    /// first row up to its start, from its last one down to its end.
    private func step(_ direction: Direction, by reach: Reach, from offset: Int) -> Int {
        let nowhere = switch direction {
        case .up: 0
        case .down: (string as NSString).length
        default: offset
        }
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let place = content.location(content.documentRange.location, offsetBy: offset),
              let next = manager.textSelectionNavigation.destinationSelection(
                  for: NSTextSelection(place, affinity: .downstream), direction: direction,
                  destination: reach == .word ? .word : .character, extending: false, confined: false)?.textRanges.first
        else { return nowhere }
        return content.offset(from: content.documentRange.location, to: next.location)
    }
}
