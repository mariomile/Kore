import AppKit

/// The verbs of the grip's menu, in the iPhone's order:
/// Turn into, Move to note, Date, Ask AI, Zoom; position; Duplicate, Copy,
/// Copy link; Delete. They act on the gripped block, or on all the selected
/// blocks when it is one of them, which then stay selected.
extension EditorSession {
    /// The blocks a verb asked for at `location` acts on.
    func blocks(at location: Int) -> [NSRange] {
        guard let view = textView else { return [] }
        let picked = selectedBlocks()
        if picked.count > 1, picked.contains(where: { NSLocationInRange(location, $0) }) { return picked }
        let text = view.string as NSString
        return styler.gripBlock(at: BlockModel.line(at: location, in: text), in: text).map { [$0] } ?? []
    }

    /// The menu under `grip`.
    func showBlockMenu(from grip: BlockGrip) {
        guard let view = textView, let (menu, blocks) = blockMenu(at: grip.line.location) else { return }
        // The block reads as selected while its menu is open; the caret stays
        // where it was. A post wears its own ring instead of a card.
        if blocks.count == 1, !view.selectPost(at: blocks[0].location) { view.blockWashes = blocks.compactMap(view.blockWashFrame) }
        view.displayIfNeeded()
        menu.popUp(positioning: nil, at: NSPoint(x: grip.frame.minX, y: grip.frame.maxY + MacTokens.space1), in: view)
        view.placeBlockCards()
    }

    /// The verbs at `location`, and the blocks they are for; nil on none.
    func blockMenu(at location: Int) -> (menu: NSMenu, blocks: [NSRange])? {
        guard let view = textView else { return nil }
        let text = view.string as NSString, line = BlockModel.line(at: location, in: text), blocks = blocks(at: location)
        guard let first = blocks.first else { return nil }
        let isOne = blocks.count == 1
        let atom = isOne && BlockModel.atom(at: line, in: text, fences: styler.fences) != nil
        let menu = NSMenu()

        // A code block, table or X card alone is one block: no Turn into, no
        // Date, no link. A callout has no line of its own for a Date.
        if !atom { menu.addItem(turnItem(for: blocks, at: line, in: text)) }
        menu.addItem(BlockMenuItem("Move to note…", icon: "FolderMove") { [weak self] in
            guard let self, let grip = self.textView?.grip else { return }
            self.pickNoteToMove(line, at: grip.frame)
        })
        if !dated(blocks, on: .now, in: text).isEmpty { menu.addItem(dateItem(at: line)) }
        let whole = blocks.reduce(first, NSUnionRange)
        if !NoteText.isPrivate(view.string), !BlockModel.isBlank(text.substring(with: whole)) {
            menu.addItem(BlockMenuItem("Ask AI", icon: "Sparkles") { [weak self] in
                guard let self, let view = self.textView else { return }
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(whole)
                view.onAIMenu?()
            })
        }
        if isOne, BlockZoomPath.zoomRange(in: text, at: line.location).map({ $0 != styler.zoom }) == true {
            let isPage = PageBlocks.isTitle(line, in: text)
            menu.addItem(BlockMenuItem(isPage ? "Open page" : "Zoom in", icon: "Locate") { [weak self] in
                guard let self, let range = BlockZoomPath.zoomRange(in: (self.textView?.string ?? "") as NSString, at: line.location) else { return }
                isPage ? self.openPage(at: line.location) : self.zoom(into: range)
            })
        }

        menu.addItem(.separator())
        for item in isOne ? places(of: first, at: line, in: text) : placesOfSelected(blocks, in: text) { menu.addItem(item) }

        menu.addItem(.separator())
        menu.addItem(BlockMenuItem("Duplicate", icon: "Layers") { [weak self] in
            isOne ? self?.duplicateBlock(at: line) : self?.onSelected { $0.duplicateSelectedBlocks() }
        })
        menu.addItem(BlockMenuItem("Copy", icon: "Copy") { [weak self] in
            guard let self, let view = self.textView else { return }
            let text = view.string as NSString
            // Without its line ids, a page with one of its own.
            let markdown = PageBlocks.copied(BlockOps.markdown(of: self.blocks(at: line.location), in: text), in: text)
            // Menu actions run on the main thread.
            MainActor.assumeIsolated { RichText.copy(markdown, to: view.clipboard) }
        })
        if isOne, let post = PostBlock.at(line.location, in: text), !PostBlock.words(of: post, in: text).isEmpty {
            menu.addItem(BlockMenuItem("Copy text", icon: "Sym-document-text") { [weak self] in
                MainActor.assumeIsolated { self?.textView?.copyWords(ofPostAt: line.location) }
            })
            if view.isEditable {
                menu.addItem(BlockMenuItem("Edit text", icon: "Pencil") { [weak self] in
                    MainActor.assumeIsolated { self?.textView?.editWords(ofPostAt: line.location) }
                })
            }
        }
        if isOne, !atom {
            menu.addItem(BlockMenuItem("Copy link", icon: "Link") { [weak self] in
                self?.textView?.hideGrip()
                self?.copyLinkToLine(line)
            })
        }
        menu.addItem(.separator())
        menu.addItem(BlockMenuItem("Delete", icon: "Trash", destructive: true) { [weak self] in
            guard let self else { return }
            let blocks = self.blocks(at: line.location)
            self.onBlock(line, removes: true) { _, text in self.remove(blocks, in: text) }
        })
        return (menu, blocks)
    }

    // MARK: Turn into, Date

    private func turnItem(for blocks: [NSRange], at line: NSRange, in text: NSString) -> NSMenuItem {
        let turn = NSMenuItem(title: "Turn into", action: nil, keyEquivalent: "")
        turn.showIcon(NSImage.kore("Replace", size: 16, color: MacTokens.ns(.textSecondary)))
        let kinds = NSMenu()
        let choices: [(String, BlockKind)] = [
            ("Text", .text), ("Heading 1", .heading(1)), ("Heading 2", .heading(2)), ("Heading 3", .heading(3)),
            ("Bullet list", .bullet), ("Ordered list", .numbered), ("To-do", .task), ("Quote", .quote), ("Callout", .callout), ("Code", .code),
        ]
        for (title, kind) in choices {
            // None of the blocks can be that: a page a callout, a table a heading.
            if BlockOps.turned(blocks, into: kind, in: text, fences: styler.fences).isEmpty { continue }
            kinds.addItem(BlockMenuItem(title) { [weak self] in
                guard let self else { return }
                // After a callout's words: on its head the caret would show `[!NOTE]`.
                self.rewrite(at: line, caretAtEnd: kind == .callout) { BlockOps.turned($0, into: kind, in: $1, fences: self.styler.fences) }
            })
        }
        // Several selected blocks go into one together.
        if blocks.count > 1 || !PageBlocks.isTitle(line, in: text) {
            kinds.addItem(BlockMenuItem("Page") { [weak self] in
                guard let self, let view = self.textView else { return }
                view.window?.makeFirstResponder(view)
                self.togglePage(at: line.location)
                view.hideGrip()
            })
        }
        turn.submenu = kinds
        return turn
    }

    private func dateItem(at line: NSRange) -> NSMenuItem {
        let date = NSMenuItem(title: "Date", action: nil, keyEquivalent: "")
        date.showIcon(NSImage.kore("CalendarClock", size: 16, color: MacTokens.ns(.textSecondary)))
        let days = NSMenu()
        for (title, offset) in [("Today", 0), ("Tomorrow", 1), ("In a week", 7)] {
            days.addItem(BlockMenuItem(title) { [weak self] in
                guard let self else { return }
                let day = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
                self.rewrite(at: line) { self.dated($0, on: day, in: $1) }
            })
        }
        date.submenu = days
        return date
    }

    /// The edits that make `blocks` to-dos due on `day`: not a block of several
    /// lines, which has no line of its own for it.
    private func dated(_ blocks: [NSRange], on day: Date, in text: NSString) -> [BlockOps.Edit] {
        blocks.map { BlockModel.line(at: $0.location, in: text) }
            .filter { BlockModel.whole(at: $0, in: text, fences: styler.fences) == nil }
            .map { BlockOps.dated($0, day: CivilDay(day).stored, in: text) }
    }

    /// Writes what `edits` makes of the blocks at `line`, one undo step.
    /// The blocks are read again: a sync may have changed the note under the
    /// open menu.
    private func rewrite(at line: NSRange, caretAtEnd: Bool = false, _ edits: ([NSRange], NSString) -> [BlockOps.Edit]) {
        let blocks = blocks(at: line.location)
        guard let view = textView, let first = blocks.first else { return }
        let selection = view.selectedRange()
        onBlock(line) { view, text in
            let edits = edits(blocks, text)
            leavePage(changedBy: edits)
            let written = write(edits, around: edits.map(\.range.location), after: .moved, keeping: blocks.reduce(first, NSUnionRange))
            if blocks.count > 1 { return view.setSelectedRange(written ?? selection) }
            guard caretAtEnd, let written else { return }
            let words = (view.string as NSString).substring(with: written).replacingOccurrences(of: #"\n+$"#, with: "", options: .regularExpression)
            view.setSelectedRange(NSRange(location: written.location + (words as NSString).length, length: 0))
        }
        if blocks.count > 1 { selectAsBlocks() }
    }

    // MARK: Position

    /// Move up and down, Outdent and Indent for one block, those that do something.
    private func places(of block: NSRange, at line: NSRange, in text: NSString) -> [NSMenuItem] {
        // Under an open page the depth counts from the page.
        let lead = styler.zoomedItem(in: text)?.lead(of: line, in: text) ?? 0
        let item = NoteLine.onPage(NSRange(location: line.location + lead, length: line.length - lead), in: text).listItem
        return Place.all.compactMap { place in
            switch place.move {
            case .past(let up):
                guard BlockOps.canMove(at: line.location, up: up, in: text, fences: styler.fences) else { return nil }
                return BlockMenuItem(place.name, icon: place.icon) { [weak self] in self?.onBlock(line) { _, _ in _ = self?.moveBlock(up: up) } }
            case .step(let step):
                if step < 0 ? item.map({ ListColumns.depth($0.indent, in: text) > 0 }) == true : BlockModel.canIndent(line, in: text) {
                    return BlockMenuItem(place.name, icon: place.icon) { [weak self] in self?.indent(block, by: step) }
                }
                guard item == nil, BlockOps.canStep([line], by: step, in: text, fences: styler.fences) else { return nil }
                return BlockMenuItem(place.name, icon: place.icon) { [weak self] in
                    self?.onBlock(line) { _, _ in _ = self?.textView?.press(step < 0 ? .backtab : .tab) }
                }
            }
        }
    }

    /// The same for the selected `blocks`, which move together.
    private func placesOfSelected(_ blocks: [NSRange], in text: NSString) -> [NSMenuItem] {
        let zoomed = styler.zoomedItem(in: text)
        return Place.all.compactMap { place in
            switch place.move {
            case .past(let up):
                guard placeForSelected(up: up, in: text) != nil else { return nil }
                return BlockMenuItem(place.name, icon: place.icon) { [weak self] in self?.onSelected { $0.moveSelectedBlocks(up: up) } }
            case .step(let step):
                guard BlockOps.canStep(blocks, by: step, in: text, fences: styler.fences, lead: { zoomed?.lead(of: $0, in: text) ?? 0 }) else { return nil }
                return BlockMenuItem(place.name, icon: place.icon) { [weak self] in self?.onSelected { $0.nestSelectedBlocks(by: step) } }
            }
        }
    }

    /// Runs `change` on the selected blocks as its key would, with the
    /// keyboard in the note.
    private func onSelected(_ change: (EditorSession) -> Void) {
        guard let view = textView else { return }
        view.window?.makeFirstResponder(view)
        change(self)
        view.hideGrip()
    }

    /// A move of a block in its note, as the menu names it.
    private struct Place {
        enum Move { case past(up: Bool), step(Int) }
        let name: String, icon: String, move: Move
        static let all = [Place(name: "Move up", icon: "ArrowUp", move: .past(up: true)), Place(name: "Move down", icon: "ArrowDown", move: .past(up: false)),
                          Place(name: "Outdent", icon: "IndentDecrease", move: .step(-1)), Place(name: "Indent", icon: "IndentIncrease", move: .step(1))]
    }

    // MARK: One block

    /// Runs `change` as one undo step with the caret on `line`, a card's
    /// too; the caret then stands where the page shows it.
    func onBlock(_ line: NSRange, removes: Bool = false, _ change: (NSTextView, NSString) -> Void) {
        guard let view = textView else { return }
        view.window?.makeFirstResponder(view)
        view.undoManager?.beginUndoGrouping()
        withoutCaretRules {
            view.setSelectedRange(NSRange(location: line.location, length: 0))
            change(view, view.string as NSString)
        }
        keepInPage()
        // With its block gone the caret never selects the post that follows.
        let caret = view.selectedRange()
        if caret.length == 0 { if removes { placeCaret(caret.location) } else { rest(at: caret.location) } }
        view.undoManager?.endUndoGrouping()
        view.hideGrip()
    }

    /// What `onBlock` left selected, as the whole blocks they are.
    func selectAsBlocks() {
        guard let view = textView else { return }
        let kept = view.selectedRange()
        blockMode = true
        view.setSelectedRange(kept)
    }

    /// Duplicate (⌘⇧D, the menu): the block at `line` again under itself,
    /// the caret on the copy.
    func duplicateBlock(at line: NSRange) {
        guard let view = textView else { return }
        let text = view.string as NSString
        guard let block = styler.gripBlock(at: line, in: text) else { return }
        onBlock(line) { view, text in
            let copy = BlockOps.duplicate(block, in: text)
            guard self.replace(NSRange(location: copy.at, length: 0), with: copy.text) else { return }
            let lead = copy.text.hasPrefix("\n") ? 1 : 0
            view.setSelectedRange(NSRange(location: copy.at + lead, length: 0))
            self.renumber(around: copy.at + lead)
        }
    }

    /// Nests every line of `block` one step deeper (1) or shallower (-1).
    func indent(_ block: NSRange, by step: Int) {
        let first = (textView?.string as NSString?)?.lineRange(for: NSRange(location: block.location, length: 0)) ?? block
        onBlock(first) { view, _ in
            if let kept = nest([block], by: step, keeping: view.selectedRange()) { view.setSelectedRange(kept) }
        }
    }

    // MARK: Written into the note

    /// One step deeper or shallower for `blocks` (`BlockOps.steps`), written as
    /// one edit, and their numbered lists counted again. Where `selection` is
    /// then; nil when nothing moved. Selected blocks (`isWhole`) keep selected
    /// all that came out with them: a step in puts everything back.
    func nest(_ blocks: [NSRange], by step: Int, keeping selection: NSRange, isWhole: Bool = false) -> NSRange? {
        guard let view = textView else { return nil }
        let text = view.string as NSString
        let zoomed = styler.zoomedItem(in: text)
        let unit = zoomed?.hang.hasSuffix("\t") == true ? "\t" : BlockModel.indentUnit(text)
        // A step starts after what an open page hides, and never moves its title.
        let moving = BlockOps.steps(of: blocks, by: step, unit: unit, in: text, fences: styler.fences, shut: styler.shut(in: text)) { zoomed?.lead(of: $0, in: text) ?? 0 }
        let moves = moving.edits.filter { edit in zoomed.map { !NSLocationInRange(edit.range.location, $0.root) } ?? true }
        let end = max(NSMaxRange(selection), isWhole ? moving.end : 0)
        return write(moves, around: moving.blocks.map(\.location), after: .shifted, keeping: NSRange(location: selection.location, length: end - selection.location))
    }

    /// Writes `edits` as one and counts the numbered lists of the blocks
    /// starting at `starts` again, after a `change` to them. Where `selection`
    /// is then; nil when nothing changed.
    private func write(_ edits: [BlockOps.Edit], around starts: [Int], after change: BlockOps.ListChange, keeping selection: NSRange) -> NSRange? {
        guard let view = textView, let whole = BlockOps.merged(edits, in: view.string as NSString),
              whole.replacement != (view.string as NSString).substring(with: whole.range) else { return nil }
        if blockMode { view.keepBlocksOnUndo() }
        guard replace(whole.range, with: whole.replacement) else { return nil }
        return recount(around: BlockOps.moved(starts, by: edits), after: change, keeping: BlockOps.moved(selection, by: edits))
    }

    /// Counts the numbered lists at `places` (in text order) again, after a
    /// `change` to them, and returns where `selection` is then.
    func recount(around places: [Int], after change: BlockOps.ListChange, keeping selection: NSRange) -> NSRange {
        guard let view = textView else { return selection }
        let numbers: [BlockOps.Edit] = BlockOps.renumbered(around: places, after: change, in: view.string as NSString).map { ($0.range, $0.number) }
        if let counted = BlockOps.merged(numbers, in: view.string as NSString) { replace(counted.range, with: counted.replacement) }
        return BlockOps.moved(selection, by: numbers)
    }
}

/// A menu item that runs a closure, with a Kore icon.
final class BlockMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, icon: String? = nil, destructive: Bool = false, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        let ink = destructive ? NSColor(MacTokens.destructive) : MacTokens.ns(.textSecondary)
        if let icon { showIcon(NSImage.kore(icon, size: 16, color: ink)) }
        if destructive {
            attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor(MacTokens.destructive), .font: NSFont.menuFont(ofSize: 0)])
        }
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { run() }
}
