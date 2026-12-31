import UIKit

// What a hardware keyboard asks of the note.

extension NoteTextView {
    /// What a hardware shortcut asks of the editor; the coordinator does it
    /// with the same code as the format bar.
    enum Command: Equatable {
        case format(InlineFormat), link, heading(Int), bullets, numbers, checklist, toggleDone, circleTask, wikiLink, indent, outdent, moveUp, moveDown
        /// Tab, Shift-Tab and Shift-Return, which act as `NoteKeys` says.
        case key(NoteKeys.Key)
        /// The iPad keyboard's block commands (Tauri keymap.ts): Ask AI on the
        /// selection, zoom in and out, move the branch, fold the heading,
        /// turn the block into a page.
        case askAI, zoomIn, zoomOut, moveBranch, foldHeading, makePage
    }

    /// The shortcuts, each titled so holding ⌘ on iPad lists them. UIKit's
    /// own ⌘B and ⌘I only exist with attributed editing, so they are here
    /// too; its Bold and Italic menu items write Markdown below. ⌘F is the
    /// find navigator.
    static let shortcuts: [(String, UIKeyModifierFlags, String, Command)] = [
        ("b", .command, "Bold", .format(.bold)),
        ("i", .command, "Italic", .format(.italic)),
        ("x", [.command, .shift], "Strikethrough", .format(.strike)),
        ("e", .command, "Code", .format(.code)),
        ("h", [.command, .shift], "Highlight", .format(.highlight)),
        ("k", .command, "Add Link", .link),
        // Tauri's keymap (Meowdown EDITOR_KEY_BINDINGS): Mod-1…6 headings,
        // Mod-Shift-7/8/9 ordered, bulleted and checkbox lists, Alt-Shift-arrows move.
        ("1", .command, "Heading 1", .heading(1)),
        ("2", .command, "Heading 2", .heading(2)),
        ("3", .command, "Heading 3", .heading(3)),
        ("4", .command, "Heading 4", .heading(4)),
        ("5", .command, "Heading 5", .heading(5)),
        ("6", .command, "Heading 6", .heading(6)),
        ("0", .command, "Body Text", .heading(0)),
        ("7", [.command, .shift], "Numbered List", .numbers),
        ("8", [.command, .shift], "Bulleted List", .bullets),
        ("9", [.command, .shift], "Checklist", .checklist),
        ("\r", .command, "Mark as Done", .toggleDone),
        ("\r", [.command, .shift], "Circle Task", .circleTask),
        ("k", [.command, .shift], "Link to Note", .wikiLink),
        ("]", .command, "Indent", .indent),
        ("[", .command, "Outdent", .outdent),
        ("\r", .shift, "Line Break", .key(.lineBreak)),
        ("\t", [], "Indent", .key(.tab)),
        ("\t", .shift, "Outdent", .key(.backtab)),
        (UIKeyCommand.inputUpArrow, [.alternate, .shift], "Move Up", .moveUp),
        (UIKeyCommand.inputDownArrow, [.alternate, .shift], "Move Down", .moveDown),
        ("j", [.command, .shift], "Ask AI", .askAI),
        (".", [.command, .shift], "Zoom In", .zoomIn),
        (",", [.command, .shift], "Zoom Out", .zoomOut),
        ("m", [.command, .shift], "Move to Note", .moveBranch),
        ("\r", [.command, .alternate], "Fold", .foldHeading),
        ("p", [.command, .alternate], "Turn into Page", .makePage),
    ]

    /// Esc closes an open card first; with nothing open it collapses the
    /// selection to its end, as Tauri's editor does.
    @objc func escapePressed() {
        if overlay != nil, onEscape?() == true { return }
        let selection = selectedRange
        // Off a post that ends the note, the caret goes above it.
        for edge in [NSMaxRange(selection), selection.location] where selectedRange.length > 0 {
            selectedRange = NSRange(location: edge, length: 0)
        }
    }

    @objc func rowPressed(_ sender: UIKeyCommand) {
        scroll.pressed()
        (delegate as? NoteEditor.Coordinator)?.goToRow(isDown: sender.input == UIKeyCommand.inputDownArrow, in: self)
    }

    /// ⌘A: the words of the block, then the whole note. The menu's Select All takes the note at once.
    @objc func allPressed() {
        let text = textStorage.string as NSString, words = { NoteLine($0, in: text) }
        let fences = (delegate as? NoteEditor.Coordinator)?.fences ?? BlockModel.fences(in: text)
        guard PostBlock.at(selectedRange.location, in: text) == nil,
              let block = BlockWords.around(selectedRange, in: text, fences: fences, start: { words($0).words }, end: { words($0).wordsEnd }) else { return selectAll(nil) }
        selectedRange = block
    }

    @objc func shortcutPressed(_ sender: UIKeyCommand) {
        guard let index = sender.propertyList as? Int, Self.shortcuts.indices.contains(index) else { return }
        onCommand?(Self.shortcuts[index].3)
    }
}
