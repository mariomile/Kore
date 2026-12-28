import AppKit

/// Tauri's block keys (Meowdown's EDITOR_KEY_BINDINGS), as the iPhone's
/// NoteTextView shortcuts: ⌘1…6 headings and ⌘0 body text, ⌘⇧7/8/9
/// numbered, bulleted and checklist lines, ⌘] and ⌘[ nest list items.
enum BlockKey {
    case heading(Int), numbers, bullets, checklist, nest(Int)

    /// The key an event names, if it is one of these.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers ?? ""
        if flags == .command {
            switch key {
            case "0"..."6": self = .heading(Int(key) ?? 0)
            case "]": self = .nest(1)
            case "[": self = .nest(-1)
            default: return nil
            }
        } else if flags == [.command, .shift] {
            // By key code: Shift turns the digits into symbols on every layout.
            switch event.keyCode {
            case 26: self = .numbers
            case 28: self = .bullets
            case 25: self = .checklist
            default: return nil
            }
        } else {
            return nil
        }
    }

    /// The marker this kind of line has after its indent.
    var pattern: String {
        switch self {
        case .checklist: #"^[ \t]*[-*+] "# + TaskMarks.box + " "
        default: #"^[ \t]*[-*+] (?!"# + TaskMarks.box + " )"
        }
    }
}

extension EditorSession {
    /// Runs a block key on the caret's lines, as one undo step. False when
    /// it does nothing here (⌘[ on a paragraph), so the app's own shortcut
    /// runs, as Tauri's editor lets Back through.
    func run(_ key: BlockKey) -> Bool {
        guard let view = textView, view.isEditable else { return false }
        let text = view.string as NSString
        let sel = view.selectedRange()
        // A selection that ends at a line's start leaves that line out.
        let lines = self.lines(of: text.lineRange(for: NSRange(location: sel.location, length: max(0, sel.length - 1))), in: text)
            .filter { line in !styler.fences.contains { NSIntersectionRange($0, line).length > 0 } }
        guard !lines.isEmpty else { return false }
        if case .nest(let step) = key {
            // Words go into the item above and come out, as with Tab.
            guard lines.contains(where: { ListItem.parse(text.substring(with: $0)) != nil })
                || BlockOps.canStep(lines, by: step, in: text, fences: styler.fences) else { return false }
            guard !blockMode else { nestSelectedBlocks(by: step); return true }
            // It is Tab: what is under each item moves with it.
            return view.press(step > 0 ? .tab : .backtab)
        }
        // The number of an item is `NoteKeys`' too, on both apps.
        if case .numbers = key { return view.press(.numbered) }
        // Lines with words take the marker, or every one loses it when all
        // had it already; a lone line toggles even when empty.
        // A page keeps its kind, as a card or as the title of what is read.
        let own = lines.filter { line in !isOpenPageTitle(line, in: text) && !styler.pages.contains { NSLocationInRange(line.location, $0.card) } }
        let filled = own.count == 1 ? own : own.filter { !text.substring(with: $0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !filled.isEmpty else { return true }
        let prefix: String
        var keepIndent = true, isOff = false
        switch key {
        case .heading(let level):
            prefix = level == 0 ? "" : String(repeating: "#", count: level) + " "
            keepIndent = false
        default:
            isOff = filled.allSatisfy { text.substring(with: $0).range(of: key.pattern, options: .regularExpression) != nil }
            switch key {
            case _ where isOff: prefix = ""
            case .checklist: prefix = "- [ ] "
            default: prefix = "- "
            }
        }
        view.undoManager?.beginUndoGrouping()
        // A line of words that kept a page's mark loses it, or a bullet would make it one again.
        if filled.count == 1, let edit = PageBlocks.unpaged(filled[0], into: prefix, in: text) {
            defer { view.undoManager?.endUndoGrouping() }
            if replace(edit.range, with: edit.replacement) { placeCaret(PageBlocks.caret(after: edit)) }
            return true
        }
        let edits = filled.map { line in
            let retyped = isOff ? BlockOps.remarked(line, item: "", in: text) : BlockOps.retyped(line, prefix: prefix, keepIndent: keepIndent, in: text)
            return sel.length == 0 ? BlockGaps.retyping(retyped.range, with: retyped.replacement, caret: sel.location, in: text)
                : BlockGaps.marking(retyped.range, with: retyped.replacement, in: text)
        }
        var delta = 0
        for edit in edits.reversed() where replace(edit.range, with: edit.text) {
            delta += (edit.text as NSString).length - edit.range.length
        }
        renumber(around: edits[0].range.location)
        view.undoManager?.endUndoGrouping()
        if sel.length == 0 {
            view.setSelectedRange(NSRange(location: edits[0].caret, length: 0))
        } else {
            let start = edits[0].range.location
            view.setSelectedRange(NSRange(location: start, length: max(0, NSMaxRange(sel) + delta - start)))
        }
        return true
    }

    /// The lines of `range`, one by one; the empty last line counts.
    func lines(of range: NSRange, in text: NSString) -> [NSRange] {
        var lines: [NSRange] = []
        var at = range.location
        repeat {
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            lines.append(line)
            at = NSMaxRange(line)
        } while at < NSMaxRange(range) && at < text.length
        return lines
    }
}
