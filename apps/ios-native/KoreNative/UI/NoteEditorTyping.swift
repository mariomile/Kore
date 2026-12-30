import UIKit

/// What a key does: the typing rules, Delete, Return and Tab in lists, and the numbers that follow.
extension NoteEditor.Coordinator {
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        leaves(text, over: range, in: textView)
    }

    /// Words that come whole, pasted or dropped, written where the rules for
    /// keys and posts put them; false when they only go in at `range`.
    func takes(_ words: String, over range: NSRange, in view: UITextView) -> Bool {
        !leaves(words, over: range, in: view, isKey: false)
    }

    /// `leavesKey`, for the Undo and for the page, which goes to the caret of what is typed.
    private func leaves(_ text: String, over range: NSRange, in view: UITextView, isKey: Bool = true) -> Bool {
        let page = view as? NoteTextView
        page?.keyComes()
        page?.arrow = nil
        let isLeft = view.undoableKey(text, over: range) { leavesKey(range, text, in: view, isKey: isKey) }
        if !isLeft { page?.keyDone() }
        return isLeft
    }

    /// Before Undo or Redo writes `change`: when whole lines, a fence's marks
    /// or the properties come or go, lines away from it can read otherwise.
    func willUndo(_ change: TextHistory.Change, in view: UITextView) {
        substitution = nil
        let text = view.textStorage.string as NSString
        let reshapes = [change.old, change.new].contains { units in
            let words = String(decoding: units, as: UTF16.self)
            return words.contains("```") || words.contains("---") || words.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline)
        }
        if reshapes || change.at < styler.textStart ?? 0 || text.substring(with: text.lineRange(for: change.range)).contains("``") {
            styler.needsFullRestyle = true
        }
    }

    /// What the key does is written here (false), or UIKit writes it (true).
    private func leavesKey(_ range: NSRange, _ text: String, in textView: UITextView, isKey: Bool = true) -> Bool {
        keyTyped = DispatchTime.now().uptimeNanoseconds
        // Dictation and Japanese or Chinese input compose in marked text:
        // nothing rewrites or restyles it until the words are committed.
        styler.composing = textView.markedTextRange != nil
        if styler.composing { return true }
        let justTyped = substitution
        substitution = nil
        // A saved X post is one block: no key goes into it.
        if changeAtPost(range, text, in: textView) { return false }
        let storage = textView.textStorage.string as NSString
        let replaced = storage.substring(with: range)
        // Deleting a fence or the frontmatter fence reshapes blocks below
        // it, also one backtick of it (the line held the fence before).
        let touchedLines = storage.lineRange(for: range)
        if replaced.contains("```") || replaced.contains("---") || storage.substring(with: touchedLines).contains("```") { styler.needsFullRestyle = true }
        // No key reaches into the properties, which are not drawn.
        if let start = styler.textStart, let kept = BlockModel.keepingProperties(range, text, in: storage, start: start) {
            guard kept.range.length > 0 || !kept.typed.isEmpty else { return false }
            textView.edit(kept.range, kept.typed)
            textView.selectedRange = NSRange(location: kept.range.location + (kept.typed as NSString).length, length: 0)
            textViewDidChange(textView)
            return false
        }
        if text == "\n", range.length == 0 {
            // Return while the link or mention picker offers notes picks
            // the first, as Enter does in Tauri's picker.
            // On a finished link's name (`[[X posts|]]`) Return leaves the
            // link as it is and acts after it (BlockGaps).
            let finished = BlockGaps.caretEndsLinkName(at: range.location, in: textView.textStorage.string as NSString) { [weak self] name in
                self?.suggest(name).contains { $0.title.caseInsensitiveCompare(name) == .orderedSame } ?? false
            }
            if !finished, let query = linkQuery(in: textView), let first = suggest(query.text).first(where: { $0.path != path }) {
                complete(with: first)
                return false
            }
            if let query = mentionQuery(in: textView), let first = suggest(query.text).first(where: { $0.path != path }) {
                completeMention(with: first)
                return false
            }
        }
        // Return takes the first of the slash menu, as on the Mac.
        if text == "\n", range.length == 0, let menu = slashMenu, slash?.query.isEmpty == false, let first = menu.commands.first {
            run(first)
            return false
        }
        if text == "\n" {
            press(.enter, in: textView)
            return false
        }
        if text.isEmpty, justTyped == nil, let edit = (textView as? NoteTextView)?.deletingInCell(range) {
            apply(edit, in: textView)
            if edit.range.length > 0 { textViewDidChange(textView) }
            return false
        }
        if text.isEmpty { return !press(.delete(range), after: justTyped, in: textView) }
        guard range == textView.selectedRange, !isKey || text == " " || text == "\t" || !composesWords(textView) || TableKeys.clearing(range, in: storage) != nil else { return true }
        return !press(.type(text), in: textView)
    }

    /// Carries out what `NoteKeys` says `key` does; false when the text view
    /// does it by itself. `after` is what the last key substituted.
    @discardableResult
    func press(_ key: NoteKeys.Key, after last: NoteKeys.Substitution? = nil, in view: UITextView) -> Bool {
        var page = NoteKeys.Page(text: view.textStorage.string as NSString, selection: view.selectedRange,
                                 isBulletAfterHeading: EditorPrefs.bulletAfterHeading, joinsDashes: EditorPrefs.joinsDashes, substitution: last, keepsThingsWhole: true)
        if key == .tab || key == .backtab { page.shut = shut }
        guard let outcome = NoteKeys.press(key, on: page, open: styler.openPages) else { return false }
        func carryOut() {
            for edit in outcome.edits { apply(edit, in: view) }
            if view.selectedRange != outcome.selection { view.selectedRange = outcome.selection }
            substitution = outcome.substitution
            outcome.edits.isEmpty ? textViewDidChangeSelection(view) : textViewDidChange(view)
        }
        // Lines that moved together stay selected, from end to end of a long
        // note maybe: the page stays where it is read, not at either end.
        if key == .tab || key == .backtab || key == .numbered, FormatBar.Target(page.selection, in: page.text) == .lines, let note = view as? NoteTextView {
            note.keepingPlace(carryOut)
            return true
        }
        carryOut()
        if case .type = key { return true }
        if !outcome.edits.isEmpty { revealCaret(in: view) }
        return true
    }

    /// Whether the keyboard builds words in marked text: its first letter can
    /// come before the mark, and an edit in its place would cut the word off.
    private func composesWords(_ view: UITextView) -> Bool {
        ["ja", "zh", "ko"].contains { view.textInputMode?.primaryLanguage?.hasPrefix($0) == true }
    }

    /// A `PostBlock` or `BlockGaps` edit as one Undo step; one that only moves the caret is none.
    func apply(_ edit: PostBlock.Edit, in view: UITextView) {
        let caret = NSRange(location: edit.caret, length: 0)
        guard edit.range.length > 0 || !edit.text.isEmpty else { return view.selectedRange = caret }
        view.edit(edit.range, edit.text, selecting: caret)
    }

    func textViewDidChange(_ textView: UITextView) {
        textView.editorUndo?.textChanged()
        (textView as? NoteTextView)?.textWritten()
        if styler.composing, textView.markedTextRange == nil { styler.finishComposing(textView.textStorage) }
        if diskChangeWaiting, textView.markedTextRange == nil { DispatchQueue.main.async { [weak self] in self?.diskChanged() } }
        web?.textChanged()
        if let player { DispatchQueue.main.async { player.follow() } }
        refreshMoments(in: textView)
        placeholder?.isHidden = !NoteText.asksPrompt(textView.textStorage.mutableString)
        if FocusMode.shared.active { focusCount(textView) }
        if let start = keyTyped, styler.editStarted >= start {
            keyTyped = nil
            // Main-thread work for this key alone (edit + styling), which a
            // burst of keys cannot inflate the way the next-turn timer can.
            Perf.shared.record("keystroke_work", ms: Double(DispatchTime.now().uptimeNanoseconds - styler.editStarted) / 1_000_000)
            DispatchQueue.main.async {
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                Perf.shared.record("keystroke", ms: ms)
            }
        }
        // The styler's caret follows the real selection after every
        // change. During an edit it can only guess where the caret
        // lands, and when the selection ends where it stood (a task
        // ticked, `1. ` made a heading) no selection change corrects it:
        // the caret's line stayed styled as away, its marks collapsed
        // under the caret (EditorFuzzTests seeds 5313666, 4474252).
        // Only with a caret: an edit made while reading or selecting blocks
        // (a tick, a drag, Turn into) leaves a stale selection behind, and
        // its line would show its Markdown with no caret on it.
        if textView.isFirstResponder, blockSelector?.active != true {
            moveCaret(to: textView.selectedRange.location, in: textView)
        }
        updateSuggestions(in: textView)
        placeTitleLine()
        inkMarks?.textChanged()
        liveMarks?.typed()
        scheduleSave()
    }

    /// The note's own `#` title line, which the type, tags and fields sit
    /// under (vault v2: the title first). A note with an inline title has
    /// them under that instead, above the text.
    func placeTitleLine() {
        guard let view = textView as? NoteTextView, view.belowTitle != nil else { return }
        let line = chrome.inlineName == nil ? styler.titleLineRange(in: view.textStorage.string as NSString) : nil
        if view.titleLine != line { view.titleLine = line }
        if chrome.fieldsBelowTitle != (line != nil) { chrome.fieldsBelowTitle = line != nil }
        placeTitleIcon()
    }

    /// The note's icon sits in its own `#` title line when it has one,
    /// above the text otherwise (Tauri's note-title-icon).
    func placeTitleIcon() {
        guard let view = textView else { return }
        styler.setTitleFold(chrome.titleFold, in: view.textStorage)
        styler.setTitleGlyph(chrome.fieldsBelowTitle ? chrome.appearance.glyph : nil, in: view.textStorage)
    }

    /// A block was dropped somewhere else: restyle and save as any edit.
    func didMoveBlock() {
        guard let view = textView else { return }
        view.textStorage.beginEditing()
        styler.restyleAll(view.textStorage)
        view.textStorage.endEditing()
        textViewDidChange(view)
        refreshOutline()
    }

    /// Numbered items count by position, as Tauri's ordered lists do:
    /// each depth of the list around `location` counts up from its first
    /// item's number (a nested list from 1), after any edit that adds,
    /// removes, moves or re-nests an item. `starts` keeps a top-level
    /// list's first number from before a move.
    func renumber(around location: Int, in view: UITextView, start: Int? = nil) {
        let edits = BlockOps.renumbered(around: location, in: view.textStorage.string as NSString, start: start)
        guard !edits.isEmpty else { return }
        var caret = view.selectedRange.location
        for (range, number) in edits.reversed() {
            view.edit(range, number)
            if caret > range.location { caret += (number as NSString).length - range.length }
        }
        view.selectedRange = NSRange(location: min(caret, view.textStorage.length), length: 0)
    }

    /// The bullets or checklist command over a selection of lines: every line
    /// that has text takes the marker, or every line loses it when all had it
    /// already. Numbers are a key of their own (`NoteKeys.Key.numbered`).
    func prefixLines(_ kind: NoteTextView.Command, in view: UITextView) -> Bool {
        let text = view.textStorage.string as NSString
        let selection = view.selectedRange
        guard selection.length > 0, text.substring(with: selection).contains("\n") else { return false }
        let lines = text.lineRange(for: selection)
        let rows = text.substring(with: lines).components(separatedBy: "\n")
        let marker = #"^(\s*)([-*+] "# + NoteMarks.box + #" |[-*+] |\d+\. )?"#
        let has: (String) -> Bool = { l in
            switch kind {
            case .checklist: return l.range(of: #"^\s*[-*+] "# + NoteMarks.box + #" "#, options: .regularExpression) != nil
            default: return l.range(of: #"^\s*[-*+] (?!"# + NoteMarks.box + #" )"#, options: .regularExpression) != nil
            }
        }
        let filled = rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let off = !filled.isEmpty && filled.allSatisfy(has)
        let out = rows.map { l -> String in
            guard !l.trimmingCharacters(in: .whitespaces).isEmpty, let m = l.range(of: marker, options: .regularExpression) else { return l }
            let indent = String(l.prefix { $0 == " " || $0 == "\t" })
            let body = String(l[m.upperBound...])
            if off { return indent + body }
            switch kind {
            case .checklist: return indent + "- [ ] " + body
            default: return indent + "- " + body
            }
        }
        let joined = out.joined(separator: "\n")
        view.edit(lines, joined)
        view.selectedRange = NSRange(location: lines.location, length: (joined as NSString).length - (joined.hasSuffix("\n") ? 1 : 0))
        return true
    }
}
