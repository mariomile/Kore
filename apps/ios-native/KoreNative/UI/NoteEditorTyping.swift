import UIKit

/// What a key does: the typing rules, Delete, Return and Tab in lists, and the numbers that follow.
extension NoteEditor.Coordinator {
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        keyTyped = DispatchTime.now().uptimeNanoseconds
        // Dictation and Japanese or Chinese input compose in marked text:
        // nothing rewrites or restyles it until the words are committed.
        styler.composing = textView.markedTextRange != nil
        if styler.composing { return true }
        let justTyped = substitution
        substitution = nil
        // UIKit's own Undo and Redo put text back through this delegate:
        // a restored newline is not a Return, a restored character not a
        // Backspace. Continuing the list there wrote `- ` twice.
        if let undo = textView.undoManager, undo.isUndoing || undo.isRedoing {
            // Styling offscreen suppresses UIKit's automatic scroll. Once
            // undo has restored the selection, reveal that edit explicitly.
            DispatchQueue.main.async { [weak textView] in (textView as? NoteTextView)?.revealCaret() }
            if text.contains("\n") || (textView.textStorage.string as NSString).substring(with: range).contains("\n") { styler.needsFullRestyle = true }
            return true
        }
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
        if text == "\n" {
            // Return over a selection: the selection goes, then Return acts where it was.
            var at = NSRange(location: range.location, length: 0)
            if range.length > 0 { textView.edit(range, ""); textView.selectedRange = at }
            if applyTypingRule(TypingRules.atReturn, typing: "", at: at.location, in: textView) { at = textView.selectedRange }
            // A caret in a link's hidden `]]` never splits the link (BlockGaps).
            let acts = BlockGaps.returnCaret(at: at.location, in: textView.textStorage.string as NSString)
            if acts != at.location { at = NSRange(location: acts, length: 0); textView.selectedRange = at }
            if leaveCode(in: textView, at: at.location) || leaveCard(in: textView, at: at.location) || continueList(in: textView, at: at) { return false }
            // Each Return is its own undo step: UIKit's typing undo ran
            // a burst of them together, so one Undo took them all back.
            // Next to a block it writes the empty line it shows (BlockGaps).
            apply(BlockGaps.returning(at: at.location, in: textView.textStorage.string as NSString), in: textView)
            textViewDidChange(textView)
            return false
        }
        if text == " " || text == "\t", range.length == 0 {
            let joined = BlockGaps.change(range, typing: text, selection: range, in: storage)
            if let joined { apply(joined, in: textView) }
            if applyTypingRule(TypingRules.afterSpace, typing: joined == nil ? text : "", at: joined?.caret ?? range.location, in: textView) || joined != nil {
                textViewDidChange(textView)
                return false
            }
        }
        // Backspace right after a substitution puts back what was typed.
        if text.isEmpty, let justTyped, range.length == 1, NSMaxRange(range) == NSMaxRange(justTyped.range), textView.selectedRange == NSRange(location: NSMaxRange(range), length: 0) {
            textView.edit(justTyped.range, justTyped.original)
            textView.selectedRange = NSRange(location: justTyped.range.location + (justTyped.original as NSString).length, length: 0)
            textViewDidChange(textView)
            return false
        }
        if text.isEmpty, range.length == 1, textView.selectedRange.length == 0, handleDelete(range, forward: textView.selectedRange.location == range.location, in: textView) {
            return false
        }
        // The first letter of an empty line, the last one deleted, Backspace
        // over a block break: the lines around stay put (BlockGaps).
        if text.isEmpty || textView.selectedRange.length == 0 && !composesWords(textView),
           let edit = BlockGaps.change(range, typing: text, selection: textView.selectedRange, in: storage) {
            apply(edit, in: textView)
            if replaced.contains("\n") { renumber(around: edit.caret, in: textView) }
            textViewDidChange(textView)
            return false
        }
        // A deletion across lines of a numbered list: the rest counts on.
        if text.isEmpty, replaced.contains("\n"), storage.substring(with: touchedLines).range(of: #"(^|\n)\s*\d+\. "#, options: .regularExpression) != nil {
            textView.edit(range, "")
            textView.selectedRange = NSRange(location: range.location, length: 0)
            renumber(around: range.location, in: textView)
            textViewDidChange(textView)
            return false
        }
        // A correction over letters the editor wrote (an empty line's first
        // one) is the editor's too. UIKit joined it to its own typing step,
        // which starts after them, and Undo then left letters behind.
        if !text.isEmpty, let own = (textView as? NoteTextView)?.ownText, NSIntersectionRange(range, own).length > 0 {
            apply(PostBlock.Edit(range: range, text: text, caret: range.location + (text as NSString).length), in: textView)
            textViewDidChange(textView)
            return false
        }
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

    /// Applies one of Meowdown's typing rules to the caret's line with
    /// `typing` at its end; true when the line changed. Never in code or
    /// in the properties.
    private func applyTypingRule(_ rule: (String) -> TypingRules.Edit?, typing: String, at caret: Int, in view: UITextView) -> Bool {
        let text = view.textStorage.string as NSString
        let line = text.lineRange(for: NSRange(location: caret, length: 0)).location
        guard let edit = rule(text.substring(with: NSRange(location: line, length: caret - line)) + typing) else { return false }
        let protected = BlockModel.protectedRanges(text)
        guard !protected.fences.contains(where: { NSLocationInRange(line, $0) }),
              protected.frontmatter.map({ NSLocationInRange(line, $0) }) != true else { return false }
        let start = line + edit.range.location
        view.edit(NSRange(location: start, length: caret - start), edit.replacement)
        let typed = NSRange(location: start, length: (edit.replacement as NSString).length)
        view.selectedRange = NSRange(location: NSMaxRange(typed), length: 0)
        if edit.undoable { substitution = (typed, edit.original) }
        return true
    }

    /// The third Return at the end of a code block leaves it, as Tauri's:
    /// the two empty lines go and the caret lands below the closing fence.
    private func leaveCode(in view: UITextView, at caret: Int) -> Bool {
        let text = view.textStorage.string as NSString
        guard caret >= 2, caret < text.length, text.substring(with: NSRange(location: caret - 2, length: 3)) == "\n\n\n",
              let fence = BlockModel.protectedRanges(text).fences.first(where: { NSLocationInRange(caret, $0) }) else { return false }
        let closing = text.lineRange(for: NSRange(location: caret + 1, length: 0))
        guard NSMaxRange(closing) == NSMaxRange(fence), text.substring(with: closing).hasPrefix("```") else { return false }
        let close = text.substring(with: closing).trimmingCharacters(in: .newlines), end = closing.location + (close as NSString).length
        // Then as Return does at the closing fence's end.
        let under = BlockGaps.returning(at: end, in: text), start = caret - 1
        apply(BlockGaps.Edit(range: NSRange(location: start, length: end - start), text: close + under.text,
                             caret: under.caret - (closing.location - start)), in: view)
        textViewDidChange(view)
        revealCaret(in: view)
        return true
    }

    /// Backspace (or forward delete) of one character, where the blocks
    /// decide what goes: a block's marker as a whole, a nested item one
    /// level up, never a fence into its neighbour. True when handled.
    private func handleDelete(_ range: NSRange, forward: Bool, in view: UITextView) -> Bool {
        let text = view.textStorage.string as NSString
        let removed = text.substring(with: range)
        if forward {
            // The newline goes with the next line's hidden list marker.
            guard removed == "\n", NSMaxRange(range) < text.length,
                  let marker = listMarker(around: NSMaxRange(range), in: view), marker.location == NSMaxRange(range) else { return false }
            view.edit(NSRange(location: range.location, length: 1 + marker.length), "")
            view.selectedRange = NSRange(location: range.location, length: 0)
            renumber(around: range.location, in: view)
            textViewDidChange(view)
            return true
        }
        let caret = NSMaxRange(range)
        // Backspace right after a block's marker: the marker as a whole.
        if let marker = listMarker(around: caret, in: view), NSMaxRange(marker) == caret {
            let markerText = text.substring(with: marker)
            if markerText.first == " " || markerText.first == "\t" {
                // A nested item lifts one level, as Tauri's lists do.
                shiftIndent(by: -1, in: view)
            } else {
                apply(BlockGaps.emptying(marker, marker: true, in: text), in: view)
            }
            renumber(around: view.selectedRange.location, in: view)
            textViewDidChange(view)
            revealCaret(in: view)
            return true
        }
        let protected = BlockModel.protectedRanges(text)
        if removed == "\n" {
            let above = text.lineRange(for: NSRange(location: range.location, length: 0))
            let aboveText = text.substring(with: above).trimmingCharacters(in: .whitespacesAndNewlines)
            // Never into the properties' closing fence.
            if let fm = protected.frontmatter, NSMaxRange(fm) == caret { return true }
            if aboveText.hasPrefix("```"), let fence = protected.fences.first(where: { $0.location == above.location }) {
                // An empty code block goes as a whole; else the first
                // code line never joins its opening fence.
                let inner = text.substring(with: NSRange(location: NSMaxRange(above), length: max(0, NSMaxRange(fence) - NSMaxRange(above))))
                let lines = inner.components(separatedBy: "\n").filter { !$0.isEmpty }
                if lines.count == 1, lines[0].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    styler.needsFullRestyle = true
                    view.edit(fence, "")
                    view.selectedRange = NSRange(location: fence.location, length: 0)
                    textViewDidChange(view)
                }
                return true
            }
            // Nor a body line into a code block's closing fence.
            if aboveText.hasPrefix("```"), protected.fences.contains(where: { NSMaxRange($0) == caret }) { return true }
        }
        // A table's pipes stay: Backspace at a cell's start only moves left.
        if removed == "|", EditorSyntax.table(text, text.lineRange(for: range)) != nil {
            view.selectedRange = NSRange(location: range.location, length: 0)
            return true
        }
        return false
    }

    /// The block marker of the line holding `offset`: a list item's
    /// (`- [ ] `, `- `, `1. `), a heading's or a quote's.
    func listMarker(around offset: Int, in view: UITextView, listsOnly: Bool = false) -> NSRange? {
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(max(0, offset), text.length - 1), length: 0))
        let lineText = text.substring(with: line)
        let pattern = listsOnly ? #"^\s*[-*+] ("# + NoteMarks.box + #" )?"# : #"^(\s*([-*+] ("# + NoteMarks.box + #" )?|\d+\. )|#{1,6} |> ?)"#
        guard let m = lineText.range(of: pattern, options: .regularExpression) else { return nil }
        return NSRange(location: line.location, length: (String(lineText[m]) as NSString).length)
    }

    func textViewDidChange(_ textView: UITextView) {
        if styler.composing, textView.markedTextRange == nil { styler.finishComposing(textView.textStorage) }
        if diskChangeWaiting, textView.markedTextRange == nil { DispatchQueue.main.async { [weak self] in self?.diskChanged() } }
        web?.textChanged()
        if let player { DispatchQueue.main.async { player.follow() } }
        refreshMoments(in: textView)
        placeholder?.isHidden = !textView.textStorage.string.isEmpty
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

    /// Return at the very end of an X post's card starts the next item under
    /// the card (BlockGaps), never a new line of the saved post.
    private func leaveCard(in view: UITextView, at caret: Int) -> Bool {
        guard let next = BlockGaps.returnLeavingCard(at: caret, in: view.textStorage.string as NSString) else { return false }
        view.edit(NSRange(location: caret, length: 0), next)
        view.selectedRange = NSRange(location: caret + (next as NSString).length, length: 0)
        textViewDidChange(view)
        revealCaret(in: view)
        return true
    }

    /// Return in a list item starts the next item; on an empty nested item it
    /// goes up a level, and on an empty top-level item it ends the list.
    private func continueList(in view: UITextView, at range: NSRange) -> Bool {
        let text = view.textStorage.string as NSString
        let line = text.lineRange(for: NSRange(location: range.location, length: 0))
        let current = text.substring(with: NSRange(location: line.location, length: range.location - line.location))
        let rest = text.substring(with: NSRange(location: range.location, length: NSMaxRange(line) - range.location))
        let atEnd = rest.trimmingCharacters(in: .newlines).isEmpty
        let protected = BlockModel.protectedRanges(text)
        // Code and the properties take a plain newline: no list goes on there.
        if protected.fences.contains(where: { NSLocationInRange(line.location, $0) && $0.location != line.location })
            || protected.frontmatter.map({ NSLocationInRange(line.location, $0) }) == true {
            return false
        }
        // A table row stays whole: Return leaves the table below it.
        if let table = EditorSyntax.table(text, line) {
            let end = NSMaxRange(table.block)
            let lastLine = text.substring(with: table.rows.last!)
            let close = lastLine.hasSuffix("\n") ? end - 1 : end
            if end >= text.length, !lastLine.hasSuffix("\n") {
                view.edit(NSRange(location: end, length: 0), "\n")
                view.selectedRange = NSRange(location: end + 1, length: 0)
            } else {
                view.selectedRange = NSRange(location: min(close + 1, view.textStorage.length), length: 0)
            }
            textViewDidChange(view)
            revealCaret(in: view)
            return true
        }
        // An empty heading: Return makes it a paragraph.
        if range.length == 0, atEnd, current.range(of: #"^#{1,6} $"#, options: .regularExpression) != nil {
            apply(BlockGaps.emptying(NSRange(location: line.location, length: (current as NSString).length), marker: true, in: text), in: view)
            textViewDidChange(view)
            return true
        }
        // Return at the end of a heading starts a bullet (Bullet after a heading).
        if EditorPrefs.bulletAfterHeading, range.length == 0, atEnd,
           current.range(of: #"^#{1,6} \S"#, options: .regularExpression) != nil {
            view.edit(range, "\n- ")
            view.selectedRange = NSRange(location: range.location + 3, length: 0)
            textViewDidChange(view)
            revealCaret(in: view)
            return true
        }
        let patterns = [#"^(\s*)([-*+]) "# + NoteMarks.box + #" "#, #"^(\s*)([-*+]) "#, #"^(\s*)(\d+)\. "#, #"^(\s*)> ?"#]
        for (kind, pattern) in patterns.enumerated() where !EditorSyntax.isRule(current) {
            guard let m = current.range(of: pattern, options: .regularExpression) else { continue }
            let marker = String(current[m])
            // An item with nothing in it (before or after the caret) ends the list.
            let empty = current.count == marker.count && atEnd
            if empty, kind < 3, marker.first == " " || marker.first == "\t" {
                // Empty nested item: up a level, as Tauri's lists do.
                shiftIndent(by: -1, in: view)
            } else if empty {
                // Empty top-level item or quote line: drop the marker, keep the line.
                apply(BlockGaps.emptying(NSRange(location: line.location, length: (marker as NSString).length), marker: true, in: text), in: view)
            } else {
                let indent = String(marker.prefix { $0 == " " || $0 == "\t" })
                if range.length == 0, let new = BlockModel.returnAfterFoldedBullet(range.location, in: text) {
                    view.edit(NSRange(location: new.at, length: 0), new.insert)
                    view.selectedRange = NSRange(location: new.caret, length: 0)
                    textViewDidChange(view)
                    revealCaret(in: view)
                    return true
                }
                let next: String
                switch kind {
                // The same bullet: a recurring `+ [ ]` task continues as one.
                case 0: next = indent + (marker.contains("+") ? "+" : "-") + " [ ] "
                // A folded bullet split in its words: the second half has the
                // lines under it, and opens. A plain `+ ` list keeps its marker.
                case 1: next = BlockModel.bulletFoldEdit(line, in: text, open: true) != nil ? indent + "- " : marker
                case 2:
                    let n = Int(marker.filter(\.isNumber)) ?? 0
                    next = indent + "\(n + 1). "
                default: next = indent + "> "
                }
                view.edit(range, "\n" + next)
                view.selectedRange = NSRange(location: range.location + 1 + (next as NSString).length, length: 0)
            }
            renumber(around: view.selectedRange.location, in: view)
            textViewDidChange(view)
            revealCaret(in: view)
            return true
        }
        return false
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

    /// Tab and Shift-Tab from a hardware keyboard, as on Tauri: a list
    /// item sinks under the one above or lifts a level (with its
    /// children, and every item in a selection), a code line takes or
    /// gives a tab, a table moves cell to cell; elsewhere nothing, never
    /// a stray tab in prose.
    func handleTab(shift: Bool, in view: UITextView) {
        let text = view.textStorage.string as NSString
        let selection = view.selectedRange
        let line = caretLine(text, selection.location)
        let lineText = line.length > 0 ? text.substring(with: line) : ""
        let protected = BlockModel.protectedRanges(text)
        if protected.fences.contains(where: { NSLocationInRange(line.location, $0) && $0.location != line.location }) {
            if shift {
                let lead = lineText.hasPrefix("\t") ? 1 : min(4, lineText.prefix { $0 == " " }.count)
                guard lead > 0 else { return }
                view.edit(NSRange(location: line.location, length: lead), "")
                view.selectedRange = NSRange(location: max(line.location, selection.location - lead), length: 0)
            } else {
                view.edit(selection, "\t")
                view.selectedRange = NSRange(location: selection.location + 1, length: 0)
            }
            textViewDidChange(view)
            return
        }
        if let table = EditorSyntax.table(text, line) {
            // The next (or previous) cell's text, row after row.
            let starts = table.rows.flatMap { row -> [Int] in
                let rowText = text.substring(with: row)
                let pipes = EditorSyntax.tableCells(rowText).pipes
                guard text.substring(with: row).range(of: #"^\s*\|[\s:|-]+\|?\s*$"#, options: .regularExpression) == nil else { return [] }
                return pipes.dropLast().map { pipe in
                    var at = row.location + pipe + 1
                    if at < text.length, text.character(at: at) == 32 { at += 1 }
                    return at
                }
            }
            let target = shift ? starts.last { $0 < selection.location - 1 } : starts.first { $0 > selection.location }
            if let target { view.selectedRange = NSRange(location: target, length: 0); textViewDidChangeSelection(view) }
            return
        }
        if selection.length > 0, text.substring(with: selection).contains("\n") {
            let lines = text.lineRange(for: selection)
            var out: [String] = []
            let unit = indentUnit(text)
            for l in text.substring(with: lines).components(separatedBy: "\n") {
                guard l.range(of: BlockModel.listPattern, options: .regularExpression) != nil else { out.append(l); continue }
                if !shift { out.append(unit + l) }
                else if l.hasPrefix("\t") { out.append(String(l.dropFirst())) }
                else { out.append(String(l.dropFirst(min(unit == "\t" ? 2 : unit.count, l.prefix { $0 == " " }.count)))) }
            }
            let joined = out.joined(separator: "\n")
            view.edit(lines, joined)
            let trailing = joined.hasSuffix("\n") ? 1 : 0
            view.selectedRange = NSRange(location: lines.location, length: (joined as NSString).length - trailing)
            renumber(around: lines.location, in: view)
            view.selectedRange = NSRange(location: lines.location, length: min(view.textStorage.length - lines.location, (joined as NSString).length - trailing))
            textViewDidChange(view)
            return
        }
        guard lineText.range(of: BlockModel.listPattern, options: .regularExpression) != nil else { return }
        if shift {
            guard lineText.first == " " || lineText.first == "\t" else { return }
            shiftIndent(by: -1, in: view)
        } else {
            guard BlockModel.canIndent(line, in: text) else { return }
            shiftIndent(by: 1, in: view)
        }
        renumber(around: view.selectedRange.location, in: view)
        textViewDidChange(view)
        updateCapabilities(in: view)
    }

    /// The bullets, numbers or checklist command over a selection of
    /// lines: every line that has text takes the marker (numbered by
    /// position), or every line loses it when all had it already.
    func prefixLines(_ kind: NoteTextView.Command, in view: UITextView) -> Bool {
        let text = view.textStorage.string as NSString
        let selection = view.selectedRange
        guard selection.length > 0, text.substring(with: selection).contains("\n") else { return false }
        let lines = text.lineRange(for: selection)
        let rows = text.substring(with: lines).components(separatedBy: "\n")
        let marker = #"^(\s*)([-*+] "# + NoteMarks.box + #" |[-*+] |\d+\. )?"#
        let has: (String) -> Bool = { l in
            switch kind {
            case .numbers: return l.range(of: #"^\s*\d+\. "#, options: .regularExpression) != nil
            case .checklist: return l.range(of: #"^\s*[-*+] "# + NoteMarks.box + #" "#, options: .regularExpression) != nil
            default: return l.range(of: #"^\s*[-*+] (?!"# + NoteMarks.box + #" )"#, options: .regularExpression) != nil
            }
        }
        let filled = rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let off = !filled.isEmpty && filled.allSatisfy(has)
        var n = 0
        let out = rows.map { l -> String in
            guard !l.trimmingCharacters(in: .whitespaces).isEmpty, let m = l.range(of: marker, options: .regularExpression) else { return l }
            let indent = String(l.prefix { $0 == " " || $0 == "\t" })
            let body = String(l[m.upperBound...])
            if off { return indent + body }
            n += 1
            switch kind {
            case .numbers: return indent + "\(n). " + body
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
