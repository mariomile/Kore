import SwiftUI
import UIKit

/// The format bar: inline styles, links, lists, indent, and moving or folding the line.
extension NoteEditor.Coordinator {
    /// Cmd-Option-Return: folds the heading or bullet the caret is on or under.
    private func foldHeadingAtCaret(in view: UITextView) {
        let caret = view.selectedRange.location
        let text = view.textStorage.string as NSString
        if let title = styler.titleLineRange(in: text), NSLocationInRange(caret, title), styler.titleFold != nil { toggleFold(HeadingFolds.properties, in: view); return }
        let sections = styler.foldableSections(text)
            .filter { NSLocationInRange(caret, $0.line) || NSLocationInRange(caret, $0.body) || caret == NSMaxRange($0.body) && caret == view.textStorage.length }
        guard let inner = sections.max(by: { $0.line.location < $1.line.location }) else { Haptics.notify(.warning); return }
        toggleFold(inner.key, in: view)
    }

    /// Cmd-Shift-M: the branch at the caret (a heading with its section, a
    /// list item with its children, else the block) to another note.
    private func moveBranchOfCaret(in view: UITextView) {
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return }
        let location = min(view.selectedRange.location, text.length - 1)
        let head = text.substring(with: text.lineRange(for: NSRange(location: location, length: 0)))
        let range = head.range(of: #"^#{1,6} "#, options: .regularExpression) != nil
            ? BlockZoomPath.zoomRange(in: text, at: location)
            : blockRange(at: location)
        guard let range, range.length > 0 else { return }
        view.endEditing(true)
        let sheet = MoveBlockSheet(notes: { [weak self] in self?.notes(matching: $0) ?? [] }, pick: { [weak self] note in self?.moveBranch(range, to: note) })
        let host = UIHostingController(rootView: sheet)
        host.modalPresentationStyle = .pageSheet
        var top = view.window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(host, animated: true)
    }

    /// Folds or unfolds a heading's section, remembered for this note,
    /// or a bullet, written in the file as Tauri and the Mac write it.
    func toggleFold(_ key: String, in view: UITextView) {
        if key == HeadingFolds.properties {
            chrome.toggleProperties()
            return
        }
        if key.hasPrefix(HeadingFolds.listKey) {
            let text = view.textStorage.string as NSString
            guard let section = styler.sections(text).first(where: { $0.key == key }),
                  let edit = BlockModel.bulletFoldEdit(section.line, in: text) else { return }
            let selection = view.selectedRange
            view.edit(edit.range, edit.marker)
            // Folding with the caret inside: it waits at the bullet's end.
            if edit.marker == "+", NSLocationInRange(selection.location, section.body) || selection.location == NSMaxRange(section.body) && selection.location > NSMaxRange(section.line) {
                view.selectedRange = NSRange(location: NSMaxRange(section.line) - 1, length: 0)
            } else {
                view.selectedRange = selection
            }
            // Every line under it shows or hides: a keystroke's restyle stops at the next line.
            view.textStorage.beginEditing()
            styler.restyleAll(view.textStorage)
            view.textStorage.endEditing()
            Haptics.selection()
            textViewDidChange(view)
            return
        }
        if styler.folded.contains(key) { styler.folded.remove(key) } else { styler.folded.insert(key) }
        FoldMemory.write(styler.folded, for: path)
        Haptics.selection()
        view.textStorage.beginEditing()
        styler.restyleAll(view.textStorage)
        view.textStorage.endEditing()
        inkMarks?.shownChanged()
    }

    func apply(_ action: FormatBar.Action) {
        guard let view = textView, !applyToPost(action, in: view) else { return }
        switch action {
        case .slash: insertTrigger("/", in: view)
        case .list: cycleList(in: view)
        case .task: cycleTask(in: view)
        case .link: insertTrigger("[[", in: view)
        case .tag:
            if let onTag { onTag(); return }
            insertTrigger("#", in: view)
        case .outdent: indentSelection(by: -1, in: view); return
        case .indent: indentSelection(by: 1, in: view); return
        case .moveUp: moveBlock(up: true, in: view)
        case .moveDown: moveBlock(up: false, in: view)
        case .image:
            imageInsertAt = view.selectedRange.location
            pickImage(from: view)
            return
        case .bold: format(.bold, in: view); return
        case .italic: format(.italic, in: view); return
        case .strike: format(.strike, in: view); return
        case .code: format(.code, in: view); return
        case .highlight: format(.highlight, in: view); return
        case .webLink: linkSelection(in: view); return
        case .dismiss: view.resignFirstResponder(); return
        }
        textViewDidChange(view)
        updateCapabilities(in: view)
    }

    /// A hardware shortcut, through the bar's own code.
    func run(_ command: NoteTextView.Command) {
        guard let view = textView, !runOnPost(command, in: view) else { return }
        switch command {
        case .bullets, .numbers, .checklist:
            if prefixLines(command, in: view) { Haptics.selection(); textViewDidChange(view); return }
        default: break
        }
        switch command {
        case .key(let key):
            guard view.isEditable else { return }
            press(key, in: view)
            updateCapabilities(in: view)
            return
        case .askAI: askAIOnSelection(in: view); return
        case .zoomIn: zoomBlock(at: view.selectedRange.location); return
        case .zoomOut: zoomUp(); return
        case .moveBranch: moveBranchOfCaret(in: view); return
        case .foldHeading: foldHeadingAtCaret(in: view); return
        case .makePage: makePage(at: view.selectedRange.location); return
        case .format(let kind): format(kind, in: view); return
        case .link: linkSelection(in: view); return
        case .wikiLink: insertWikiLink(in: view); return
        case .heading(let level): setBlockPrefix(level == 0 ? "" : String(repeating: "#", count: level) + " ", in: view)
        case .bullets: setBlockPrefix(lineParts(view).marker.hasPrefix("- ") && !lineParts(view).marker.contains("[") ? "" : "- ", in: view)
        case .numbers: setBlockPrefix(lineParts(view).marker.range(of: #"^\d+\. $"#, options: .regularExpression) != nil ? "" : "\(nextNumber(in: view)). ", in: view)
        case .checklist: cycleTask(in: view)
        case .toggleDone:
            let parts = lineParts(view)
            guard parts.marker.contains("[") else { cycleTask(in: view); break }
            let before = view.textStorage.string
            setBlockPrefix(!TaskMarks.closed(in: parts.marker) ? "- [x] " : "- [ ] ", in: view)
            addOccurrences(since: before, in: view)
        case .circleTask:
            guard !isProtected(view.selectedRange.location, in: view) else { Haptics.notify(.warning); return }
            let before = view.textStorage.string
            setBlockPrefix(TypingRules.circled(lineParts(view).marker), in: view)
            addOccurrences(since: before, in: view)
        case .indent: Haptics.selection(); indentSelection(by: 1, in: view); return
        case .outdent: Haptics.selection(); indentSelection(by: -1, in: view); return
        case .moveUp: moveBlock(up: true, in: view)
        case .moveDown: moveBlock(up: false, in: view)
        }
        Haptics.selection()
        textViewDidChange(view)
        updateCapabilities(in: view)
    }

    /// Wraps or unwraps the selection's Markdown, as one undoable edit.
    func format(_ kind: InlineFormat, in view: UITextView) {
        commit(kind.toggle(in: view.textStorage.string as NSString, selection: view.selectedRange), in: view)
    }

    /// `[words](url)`: the copied address when there is one, else the
    /// caret waits where the address goes.
    func linkSelection(in view: UITextView) {
        // The caret is inside a link already: no link in a link. Its
        // words are selected (Tauri edits the link here; Kore Native
        // has no link editor yet).
        if view.selectedRange.length == 0, let label = linkLabel(around: view.selectedRange.location, in: view) {
            view.selectedRange = label
            Haptics.selection()
            return
        }
        if let range = selectionLinkRange(in: view) {
            presentLinkSheet(range, in: view)
            return
        }
        let copied = UIPasteboard.general.hasURLs ? UIPasteboard.general.url?.absoluteString : nil
        let address = copied.flatMap { $0.hasPrefix("http") ? $0 : nil }
        commit(InlineFormat.link(in: view.textStorage.string as NSString, selection: view.selectedRange, address: address), in: view)
    }

    /// In code or in the properties, where Markdown's own rules do not run.
    func isProtected(_ location: Int, in view: UITextView) -> Bool {
        let protected = BlockModel.protectedRanges(view.textStorage.string as NSString)
        return protected.fences.contains { NSLocationInRange(location, $0) }
            || protected.frontmatter.map { NSLocationInRange(location, $0) } == true
    }

    /// Cmd-Shift-K: `[[` before the selected words, the note suggestions
    /// open on them. Never in code or in the properties.
    private func insertWikiLink(in view: UITextView) {
        let text = view.textStorage.string as NSString
        var selection = view.selectedRange
        let isSpace = { (i: Int) in text.character(at: i) == 0x20 }
        // The spaces around the words stay outside the link.
        while selection.length > 0, isSpace(selection.location) { selection = NSRange(location: selection.location + 1, length: selection.length - 1) }
        while selection.length > 0, isSpace(NSMaxRange(selection) - 1) { selection.length -= 1 }
        let raw = text.substring(with: selection)
        guard !isProtected(selection.location, in: view), !raw.contains("\n"), let link = TypingRules.wikilink(over: EmbedSyntax.plain(raw)) else { Haptics.notify(.warning); return }
        commit(InlineFormat.Edit(range: selection, text: link, selection: NSRange(location: selection.location + (link as NSString).length, length: 0)), in: view)
    }

    /// The words of the `[label](url)` or `[[target|label]]` holding `offset`, if any.
    private func linkLabel(around offset: Int, in view: UITextView) -> NSRange? {
        let text = view.textStorage.string as NSString
        let line = text.lineRange(for: NSRange(location: min(offset, text.length), length: 0))
        let lineText = text.substring(with: line)
        let patterns = [#"(?<!!)\[([^\]\n]*)\]\((?:[^()\n]|\([^()\n]*\))*\)"#, #"\[\[(?:[^\]|\n]*\|)?([^\]\n]*)\]\]"#]
        for pattern in patterns {
            let re = try! NSRegularExpression(pattern: pattern)
            for m in re.matches(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) {
                let whole = NSRange(location: line.location + m.range.location, length: m.range.length)
                guard offset > whole.location, offset < NSMaxRange(whole) else { continue }
                return NSRange(location: line.location + m.range(at: 1).location, length: m.range(at: 1).length)
            }
        }
        return nil
    }

    /// The selected words a link would wrap: inside one line, not code,
    /// not already a link, trimmed of spaces (Tauri's `selectionLinkRange`).
    private func selectionLinkRange(in view: UITextView) -> (range: NSRange, text: String)? {
        let text = view.textStorage.string as NSString
        let selection = view.selectedRange
        guard selection.length > 0, NSMaxRange(selection) <= text.length else { return nil }
        let raw = text.substring(with: selection)
        guard !raw.contains("\n") else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let lead = (raw as NSString).range(of: trimmed).location
        let range = NSRange(location: selection.location + lead, length: (trimmed as NSString).length)
        if view.textStorage.attribute(.koreURL, at: range.location, effectiveRange: nil) != nil
            || view.textStorage.attribute(.koreLink, at: range.location, effectiveRange: nil) != nil { return nil }
        if InlineFormat.code.isApplied(in: text, selection: range) { return nil }
        return (range, trimmed)
    }

    /// Words a hold may link: plain prose, not a link, tag, code,
    /// frontmatter or code fence, and not a link to this note's own name.
    func linkable(_ range: NSRange, in view: UITextView) -> Bool {
        let text = view.textStorage.string as NSString
        guard NSMaxRange(range) <= text.length, PostBlock.at(range.location, in: text) == nil else { return false }
        let protected = BlockModel.protectedRanges(text)
        if let frontmatter = protected.frontmatter, NSIntersectionRange(frontmatter, range).length > 0 { return false }
        if protected.fences.contains(where: { NSIntersectionRange($0, range).length > 0 }) { return false }
        // A footnote's number, where it is referred to and where it is defined.
        let line = text.lineRange(for: NSRange(location: range.location, length: 0))
        if let note = NoteMarks.definition(text.substring(with: line)), range.location < line.location + note.words { return false }
        for key in [NSAttributedString.Key.koreLink, .koreURL, .koreTag, .koreFootnote] {
            var hit = false
            view.textStorage.enumerateAttribute(key, in: range) { value, _, stop in if value != nil { hit = true; stop.pointee = true } }
            if hit { return false }
        }
        return !InlineFormat.code.isApplied(in: text, selection: range)
    }

    /// The notes a held word could mean, with their types.
    func linkCandidates(_ words: String) -> [HoldLink.Candidate] {
        suggest(words.trimmingCharacters(in: .whitespaces)).filter { $0.path != path }.prefix(3).map { .init(note: $0, type: typeOf($0.path)) }
    }

    /// Makes the held words a link to `note`, or to a new note named by
    /// them (made where Tauri makes linked notes), while the words still
    /// read the same.
    func link(_ range: NSRange, words: String, to note: NoteSummary?, in view: UITextView) {
        let text = view.textStorage.string as NSString
        guard NSMaxRange(range) <= text.length, text.substring(with: range) == words else { return }
        let markdown: String
        if let note {
            let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
            markdown = NotePickerRows.wikiLink(stem: stem, title: note.title, text: words)
        } else {
            guard let created = try? tools.createLinkedNote(titled: words) else { return Haptics.notify(.error) }
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: created)
            let stem = ((created as NSString).lastPathComponent as NSString).deletingPathExtension
            let free = stem == Vault.slug(words) || stem == Vault.titleStem(words)
            markdown = free ? "[[\(words)]]" : "[[\(stem)|\(words)]]"
        }
        view.edit(range, markdown)
        textViewDidChange(view)
    }

    /// The Link sheet over the selected words; a pick writes the link only
    /// while the range still holds those words.
    private func presentLinkSheet(_ target: (range: NSRange, text: String), in view: UITextView) {
        let write: (String) -> Void = { [weak self, weak view] markdown in
            guard let self, let view else { return }
            let text = view.textStorage.string as NSString
            guard NSMaxRange(target.range) <= text.length, text.substring(with: target.range) == target.text else { return }
            Haptics.selection()
            view.edit(target.range, markdown)
            view.selectedRange = NSRange(location: target.range.location + (markdown as NSString).length, length: 0)
            self.textViewDidChange(view)
            self.textViewDidChangeSelection(view)
        }
        let current = path
        let sheet = LinkSelectionSheet(selection: target.text,
            search: { [weak self] q in (self?.suggest(q) ?? []).filter { $0.path != current } },
            typeOf: { [weak self] in self?.typeOf($0) },
            pickNote: { note in
                let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
                write(NotePickerRows.wikiLink(stem: stem, title: note.title, text: target.text))
            },
            pickURL: { url in write(NotePickerRows.webLink(url: url, text: target.text)) })
        let host = UIHostingController(rootView: sheet.repaintsWithAppearance())
        host.modalPresentationStyle = .pageSheet
        var top = view.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(host, animated: true)
    }

    func commit(_ edit: InlineFormat.Edit, in view: UITextView) {
        Haptics.selection()
        write(edit.text, over: edit.range,
              selecting: NSRange(location: edit.selection.location - edit.range.location, length: edit.selection.length), in: view)
        textViewDidChange(view)
        textViewDidChangeSelection(view)
    }

    /// Types a trigger at the caret, with a space before it when it would
    /// otherwise stick to a word (the slash menu and tags need one).
    private func insertTrigger(_ trigger: String, in view: UITextView) {
        let text = view.textStorage.string as NSString
        let at = view.selectedRange.location
        let before = at > 0 ? text.substring(with: NSRange(location: at - 1, length: 1)) : "\n"
        let needsSpace = trigger != "[[" && !(before == " " || before == "\n" || before == "\t")
        insert((needsSpace ? " " : "") + trigger + (trigger == "[[" ? "]]" : ""), caretAfter: (needsSpace ? 1 : 0) + (trigger as NSString).length, in: view)
    }

    /// The caret line's indent, its block marker and the rest of its text.
    private func lineParts(_ view: UITextView) -> (line: NSRange, indent: String, marker: String, body: String) {
        let text = view.textStorage.string as NSString
        let line = caretLine(text, view.selectedRange.location)
        var lineText = line.length > 0 ? text.substring(with: line) : ""
        if lineText.hasSuffix("\n") { lineText.removeLast() }
        let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
        let rest = String(lineText.dropFirst(indent.count))
        var marker = ""
        if let m = rest.range(of: #"^(#{1,6} |[-*+] \#(TaskMarks.box) |[-*+] |\d+\. |> ?)"#, options: .regularExpression) {
            marker = String(rest[m])
        }
        return (line, indent, marker, String(rest.dropFirst(marker.count)))
    }

    /// Plain, then bullet, then numbered, then plain again.
    private func cycleList(in view: UITextView) {
        let marker = lineParts(view).marker
        if marker.range(of: #"^[-*+] $"#, options: .regularExpression) != nil {
            setBlockPrefix("\(nextNumber(in: view)). ", in: view)
        } else if marker.range(of: #"^\d+\. $"#, options: .regularExpression) != nil {
            setBlockPrefix("", in: view)
        } else {
            setBlockPrefix("- ", in: view)
        }
    }

    /// A to-do, and back to the text it was.
    private func cycleTask(in view: UITextView) {
        let marker = lineParts(view).marker
        setBlockPrefix(marker.contains("[") ? "" : "- [ ] ", in: view)
    }

    /// Indent and Outdent: the caret's block, or over several lines what Tab
    /// and Shift-Tab do.
    private func indentSelection(by step: Int, in view: UITextView) {
        if FormatBar.Target(view.selectedRange, in: view.textStorage.string as NSString) == .lines {
            press(step > 0 ? .tab : .backtab, in: view)
        } else {
            shiftIndent(by: step, in: view)
            textViewDidChange(view)
        }
        updateCapabilities(in: view)
    }

    /// Indents or outdents the caret's block, children included
    /// (BlockOps.indent); its list counts again.
    func shiftIndent(by step: Int, in view: UITextView) {
        let text = view.textStorage.string as NSString
        let caret = view.selectedRange.location
        let line = caretLine(text, caret)
        guard line.length > 0 else {
            if step > 0 { insert(BlockModel.indentUnit(text), caretAfter: nil, in: view) }
            return
        }
        let block = BlockModel.block(at: line, in: text, fences: styler.fences(in: text))
        let edit = BlockOps.indent(block, by: step, unit: BlockModel.indentUnit(text), caret: caret, in: text)
        view.edit(edit.range, edit.replacement)
        view.selectedRange = NSRange(location: edit.caret, length: 0)
        renumber(around: edit.caret, in: view)
    }

    /// Swaps the caret's block with the sibling block above or below (BlockOps.move).
    func moveBlock(up: Bool, in view: UITextView) {
        let text = view.textStorage.string as NSString
        guard let move = BlockOps.move(at: view.selectedRange.location, up: up, in: text, fences: styler.fences(in: text)) else { return }
        view.edit(move.range, move.replacement)
        view.selectedRange = NSRange(location: move.caret, length: 0)
        if move.firstNumber != nil { renumber(around: move.range.location, in: view, start: move.firstNumber) }
        view.scrollRangeToVisible(view.selectedRange)
        styler.needsFullRestyle = true
    }

    func updateCapabilities(in view: UITextView) {
        guard let bar else { return }
        let text = view.textStorage.string as NSString
        if FormatBar.Target(view.selectedRange, in: text) == .lines {
            let lines = text.lineRange(for: view.selectedRange), fences = self.fences
            bar.update(.init(outdent: BlockOps.canShift(lines, by: -1, in: text, fences: fences),
                             indent: BlockOps.canShift(lines, by: 1, in: text, fences: fences), moveUp: false, moveDown: false))
            return
        }
        let line = caretLine(text, view.selectedRange.location)
        guard line.length > 0 else { bar.update(.init(outdent: false, indent: false, moveUp: false, moveDown: false)); return }
        let lineText = text.substring(with: line)
        let lead = lineText.prefix { $0 == " " || $0 == "\t" }
        bar.update(.init(outdent: !lead.isEmpty, indent: BlockModel.canIndent(line, in: text),
                         moveUp: BlockModel.sibling(of: line, up: true, in: text, fences: styler.fences(in: text)) != nil,
                         moveDown: BlockModel.sibling(of: line, up: false, in: text, fences: styler.fences(in: text)) != nil))
    }
}
