import UIKit

/// Ask AI and Writing Tools, and the table's own menu beside them.
extension NoteEditor.Coordinator {
    /// Cmd-Shift-J: Ask AI about the selected words.
    func askAIOnSelection(in view: UITextView) {
        let text = view.textStorage.string as NSString
        let range = view.selectedRange
        guard range.length > 0, NSMaxRange(range) <= text.length, AskAI.available(text: text as String) else { Haptics.notify(.warning); return }
        askAI(text.substring(with: range), range: range, in: view)
    }

    /// The selection menu's Ask AI entry (never in a private note).
    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        let text = textView.textStorage.string as NSString
        // Who wrote the line, and in a table its rows and columns, come
        // first, caret or selection.
        let table = tableMenu(at: range.location, in: textView)
        let writer = inkMarks?.menu(at: range.location, in: text)
        let before: [UIMenuElement] = [writer, table].compactMap { $0 }
        if range.length == 0, !before.isEmpty { return UIMenu(children: before + suggestedActions) }
        guard range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        // Format writes Markdown; the system's own Format panel edits
        // attributes the file never sees, so it gives way.
        let kept = suggestedActions.filter { ($0 as? UIMenu)?.identifier != .format && ($0 as? UIMenu)?.identifier != .textStyle }
        let formats = UIMenu(title: "Format", image: UIImage.kore("Bold", size: 20), children:
            InlineFormat.allCases.map { kind in
                UIAction(title: kind.title, image: UIImage.kore(kind.icon, size: 20)) { [weak self, weak textView] _ in
                    guard let self, let textView else { return }
                    textView.selectedRange = range
                    self.format(kind, in: textView)
                }
            } + [UIAction(title: "Link", image: UIImage.kore("Link", size: 20)) { [weak self, weak textView] _ in
                guard let self, let textView else { return }
                textView.selectedRange = range
                self.linkSelection(in: textView)
            }])
        guard AskAI.available(text: text as String) else { return UIMenu(children: before + [formats] + kept) }
        let selected = text.substring(with: range)
        let ask = UIAction(title: "Ask AI", image: UIImage.kore("Sparkles", size: 20)) { [weak self, weak textView] _ in
            guard let self, let textView else { return }
            self.askAI(selected, range: range, in: textView)
        }
        return UIMenu(children: before + [ask, formats] + kept)
    }

    /// The Table submenu for a caret inside a table, or nil.
    private func tableMenu(at location: Int, in view: UITextView) -> UIMenu? {
        let text = view.textStorage.string as NSString
        guard location <= text.length, let found = EditorSyntax.table(text, BlockModel.line(at: location, in: text)),
              let table = TableText(at: location, in: text) else { return nil }
        let column = EditorSyntax.column(at: location, in: text)
        let actions = { (commands: [TableEdit]) in
            commands.map { command in
                UIAction(title: command.title, image: command.icon.flatMap { UIImage.kore($0, size: 20) }, attributes: command.isDelete ? .destructive : []) { [weak self, weak view] _ in
                    guard let self, let view else { return }
                    self.edit(command, row: found.row, column: column, ofTableAt: found.block.location, in: view)
                }
            }
        }
        let commands = TableEdit.forColumn(column, of: table)
        let sides = UIMenu(title: "Align column", children: actions(commands.filter(\.isAlign)))
        return UIMenu(title: "Table", image: UIImage.kore("TableView", size: 20), children: [
            UIMenu(options: .displayInline, children: actions(TableEdit.forRow(found.row, of: table))),
            UIMenu(options: .displayInline, children: actions(commands.filter { !$0.isAlign && !$0.isDelete }) + [sides] + actions(commands.filter(\.isDelete))),
        ])
    }

    /// One table command as one undoable edit, the caret in its cell.
    func edit(_ command: TableEdit, row: Int, column: Int, ofTableAt place: Int, in view: UITextView) {
        guard let table = TableText(at: place, in: view.textStorage.string as NSString),
              let edit = command.apply(to: table, row: row, column: column) else { return }
        view.edit(edit.range, edit.text)
        view.selectedRange = NSRange(location: edit.caret, length: 0)
        styler.needsFullRestyle = true
        Haptics.selection()
        textViewDidChange(view)
    }

    func askAI(_ selected: String, range: NSRange, in view: UITextView) {
        let vault = self.vault, path = self.path
        AskAI.present(from: view, selection: selected, isPrivate: { [weak view] in
            // The live flag, failing closed: the text on screen, and the file when it can be read.
            if NoteText.isPrivate(view?.textStorage.string ?? "") { return true }
            return (try? vault.read(path)).map(NoteText.isPrivate) ?? false
        }, apply: { [weak self, weak view] result, mode in
            guard let self, let view else { return false }
            return self.applyAskAI(selected, near: range, result: result, mode: mode, in: view)
        }, dismissed: {})
    }

    /// Puts an accepted answer in the note as one undoable edit.
    private func applyAskAI(_ selected: String, near range: NSRange, result: String, mode: AIPrompt.Mode, in view: UITextView) -> Bool {
        let text = view.textStorage.string
        guard let located = SelectionEdit.locate(selected, near: range, in: text) else { return false }
        let edit = SelectionEdit.edit(in: text, range: located, result: result, mode: mode)
        guard let start = view.position(from: view.beginningOfDocument, offset: edit.range.location),
              let end = view.position(from: start, offset: edit.range.length),
              let span = view.textRange(from: start, to: end) else { return false }
        view.replace(span, withText: edit.replacement)
        view.selectedRange = NSRange(location: edit.range.location + (edit.replacement as NSString).length, length: 0)
        view.becomeFirstResponder()
        return true
    }

    /// Writing Tools rewrite prose in place, as plain text so lists come
    /// back as Markdown; never in a private note, as Ask AI refuses those.
    func guardWritingTools(_ text: String, in view: UITextView) {
        let wanted: UIWritingToolsBehavior = NoteText.isPrivate(text) ? .none : .complete
        if view.writingToolsBehavior != wanted { view.writingToolsBehavior = wanted }
        view.allowedWritingToolsResultOptions = [.plainText]
    }

    func textViewWritingToolsWillBegin(_ textView: UITextView) {
        rewriting = true
        pendingSave?.cancel()
    }

    func textViewWritingToolsDidEnd(_ textView: UITextView) {
        rewriting = false
        styler.needsFullRestyle = true
        textViewDidChange(textView)
    }

    func textView(_ textView: UITextView, writingToolsIgnoredRangesInEnclosingRange enclosingRange: NSRange) -> [NSValue] {
        WritingToolsGuard.ignored(in: textView.textStorage.string as NSString, within: enclosingRange).map { NSValue(range: $0) }
    }
}
