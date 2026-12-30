import AppKit

/// What is done to a table on the Mac, asked by its handles (TableHandles), a
/// key, the note's menu or Format > Table. What changes is `TableEdit`'s and
/// `TableText`'s; here it is one undo step, with the caret in its own words.
extension EditorSession {
    /// The cell a caret at `place` is in; nil outside a table.
    func tableCell(at place: Int) -> (table: TableText, row: Int, column: Int)? {
        guard let view = textView, view.isEditable, case let text = view.string as NSString, place <= text.length,
              let found = EditorSyntax.table(text, BlockModel.line(at: place, in: text)), !NoteLine(at: place, in: text).isLiteral,
              editStaysInZoom(found.block), let table = TableText(at: place, in: text) else { return nil }
        return (table, found.row, EditorSyntax.column(at: place, in: text))
    }

    /// Carries `command` out on the cell at `place`, or on the one at `row`,
    /// `column` of the table there: false where it does not apply.
    @discardableResult
    func edit(_ command: TableEdit, at place: Int, row: Int? = nil, column: Int? = nil) -> Bool {
        guard let cell = tableCell(at: place) else { return false }
        return changeTable(at: place, goes: command.isAdd) { command.change(&$0, row: row ?? cell.row, column: column ?? cell.column) }
    }

    /// Writes the table at `place` as `change` leaves it. The caret stays in
    /// the words it was in, wherever they are now, or in the text around the
    /// table; it `goes` to the cell `change` names when that is one to write
    /// in, and when its own is gone.
    @discardableResult
    func changeTable(at place: Int, goes: Bool = false, _ change: (inout TableText) -> (row: Int, column: Int)?) -> Bool {
        guard let view = textView, var table = tableCell(at: place)?.table, let named = change(&table),
              let edit = table.edit(caretIn: named.row, named.column) else { return false }
        let text = view.string as NSString, selection = view.selectedRange()
        var landed = NSRange(location: edit.caret, length: 0)
        if !goes {
            if EditorSyntax.table(text, BlockModel.line(at: selection.location, in: text))?.block == EditorSyntax.table(text, BlockModel.line(at: place, in: text))?.block {
                if let kept = kept(selection, of: table, in: text) { landed = kept }
            } else {
                landed = BlockOps.moved(selection, by: [(edit.range, edit.text)])
            }
        }
        return changingBlocks { replace(edit.range, with: edit.text) ? landed : nil }
    }

    /// Where a `selection` in the table goes, now that it is `table`: the same
    /// letters of the same cell; nil when that is gone.
    private func kept(_ selection: NSRange, of table: TableText, in text: NSString) -> NSRange? {
        guard let old = tableCell(at: selection.location), let now = table.place(ofOld: old.row == 1 ? 0 : old.row, old.column) else { return nil }
        let line = BlockModel.line(at: selection.location, in: text), cells = EditorSyntax.cellWords(in: line, of: text)
        guard cells.indices.contains(old.column), case let words = cells[old.column].words else { return nil }
        let into = min(max(0, selection.location - words.location), words.length)
        let isInside = NSMaxRange(selection) <= NSMaxRange(words)
        return NSRange(location: table.caret(in: now.row, now.column) + into, length: isInside ? selection.length : 0)
    }

    /// ⌥⇧↑↓ in a table's body: the caret's row goes past its neighbour. Nil
    /// when `caret` is not in a body row: the block moves.
    func moveTableRow(at caret: Int, up: Bool) -> Bool? {
        guard let cell = tableCell(at: caret), cell.table.bodyRows.contains(cell.row) else { return nil }
        guard cell.table.bodyRows.contains(cell.row + (up ? -1 : 1)) else { return false }
        return edit(up ? .rowUp : .rowDown, at: caret)
    }

    /// ⌥⇧⌘←→: the caret's column goes past its neighbour. Nil outside a table.
    func moveTableColumn(left: Bool) -> Bool? {
        guard let caret = textView?.selectedRange().location, let cell = tableCell(at: caret) else { return nil }
        guard (0..<cell.table.width).contains(cell.column + (left ? -1 : 1)) else { return false }
        return edit(left ? .moveLeft : .moveRight, at: caret)
    }

    // MARK: Menus

    /// Format > Table, on the cell with the caret in the window in front.
    static func editTable(_ command: TableEdit) {
        guard let view = NSApp.keyWindow?.firstResponder as? MacNoteTextView, view.session?.edit(command, at: view.selectedRange().location) == true else { return NSSound.beep() }
    }

    /// All that can be done to the cell at `place`; empty outside a table.
    @MainActor func tableActions(at place: Int) -> [MenuAction] {
        guard let cell = tableCell(at: place) else { return [] }
        return MenuAction.groups(rowActions(cell.row, ofTableAt: place), columnActions(cell.column, ofTableAt: place))
    }

    /// What a row's handle offers.
    @MainActor func rowActions(_ row: Int, ofTableAt place: Int) -> [MenuAction] {
        guard let table = tableCell(at: place)?.table else { return [] }
        return actions(TableEdit.forRow(row, of: table)) { [weak self] in self?.edit($0, at: place, row: row) }
    }

    /// What a column's handle offers.
    @MainActor func columnActions(_ column: Int, ofTableAt place: Int) -> [MenuAction] {
        guard let table = tableCell(at: place)?.table else { return [] }
        return actions(TableEdit.forColumn(column, of: table)) { [weak self] in self?.edit($0, at: place, column: column) }
    }

    /// `commands` as a menu shows them: a column's sides in one of their own, what deletes last.
    @MainActor private func actions(_ commands: [TableEdit], _ run: @escaping (TableEdit) -> Void) -> [MenuAction] {
        let item = { [weak self] (command: TableEdit) in
            MenuAction.button(command.title, icon: command.icon, destructive: command.isDelete) { self?.fromMenu { run(command) } }
        }
        let sides = commands.filter(\.isAlign).map(item)
        return commands.filter { !$0.isAlign && !$0.isDelete }.map(item) + (sides.isEmpty ? [] : [.submenu("Align column", sides)])
            + commands.filter(\.isDelete).map(item)
    }
}
