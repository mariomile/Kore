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

    private func extend(_ direction: Direction, by reach: Reach, appKitStep: () -> Void) {
        let selected = selectedRange(), ends = [selected.location, NSMaxRange(selected)]
        // Only a key: a delete by word asks for AppKit's own range (`deleteShown`).
        guard arrow?.extends == true, session?.blockMode != true,
              let fixed = selected.length == 0 ? selected.location : fixedEnd, ends.contains(fixed) else { return appKitStep() }
        let moving = selected.location == fixed ? NSMaxRange(selected) : selected.location
        if direction != .up, direction != .down {
            let next = place(forward: isForward(direction, at: moving), from: moving, by: reach)
            if isOwnStep(from: moving, to: next) {
                guard let next else { return }
                return select(from: fixed, to: settled(held(next, by: reach, at: fixed, from: moving), from: moving, fixed: fixed))
            }
        }
        func ownStep() -> Int { held(step(direction, by: reach, from: moving), by: reach, at: fixed, from: moving) }
        var isAsked = false
        // AppKit may have lost the end that stays, or have moved that one and
        // found nowhere to go: neither says where the other end lands.
        extending = { found in
            isAsked = true
            let isLost = found == selected || (found.location != fixed && NSMaxRange(found) != fixed)
            let end = isLost ? ownStep() : found.location == fixed ? NSMaxRange(found) : found.location
            return self.range(from: fixed, to: self.settled(end, from: moving, fixed: fixed))
        }
        appKitStep()
        extending = nil
        if !isAsked { select(from: fixed, to: settled(ownStep(), from: moving, fixed: fixed)) }
    }

    /// A word's step stops at the end that stays, as AppKit's does, and turns
    /// from there with the next one.
    private func held(_ end: Int, by reach: Reach, at fixed: Int, from moving: Int) -> Int {
        reach == .word && min(moving, end) < fixed && fixed < max(moving, end) ? fixed : end
    }

    /// Where the end that moves goes (`shown`): beside the letters it takes,
    /// not the marks around them, and back to the end that stays when only
    /// marks out of sight are left between the two.
    private func settled(_ proposed: Int, from moving: Int, fixed: Int) -> Int {
        let end = shown(proposed, from: moving)
        guard withoutMarks(range(from: fixed, to: end)).length > 0 else { return fixed }
        return end < fixed ? afterMarks(end) : beforeMarks(end)
    }

    /// Where the end that moves can be seen: past a folded section and a line
    /// out of sight, the way it goes, and out of a marker.
    private func shown(_ proposed: Int, from moving: Int) -> Int {
        guard proposed != moving else { return proposed }
        let back = proposed < moving
        var end = pastFolds(proposed, back: back)
        while let line = unseenLine(at: NSRange(location: end, length: 0)) {
            let next = back ? line.location - 1 : NSMaxRange(line)
            guard next >= 0, next != end else { break }
            end = pastFolds(next, back: back)
        }
        return firstWord(after: end) ?? end
    }

    private func isForward(_ direction: Direction, at offset: Int) -> Bool {
        switch direction {
        case .right: !isRightToLeft(at: offset)
        case .left: isRightToLeft(at: offset)
        default: direction == .forward
        }
    }

    private func range(from fixed: Int, to end: Int) -> NSRange {
        NSRange(location: min(fixed, end), length: abs(end - fixed))
    }

    /// AppKit takes the start of a range it is given as the end that stays, so
    /// one that grows backward is its answer to a key that goes back.
    private func select(from fixed: Int, to end: Int) {
        let taken = range(from: fixed, to: end)
        var isAsked = false
        if end < fixed {
            extending = { _ in
                isAsked = true
                return taken
            }
            super.moveWordBackwardAndModifySelection(nil)
            extending = nil
        }
        if !isAsked { setSelectedRange(taken) }
        scrollRangeToVisible(NSRange(location: end, length: 0))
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
