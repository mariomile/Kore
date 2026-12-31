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
        return BlockModel.reader(of: text, fences: styler.fences)(BlockModel.line(at: location, in: text)).map { [$0] } ?? []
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
        for item in places(of: blocks, at: line, in: text) { menu.addItem(item) }

        menu.addItem(.separator())
        menu.addItem(BlockMenuItem("Duplicate", icon: "Layers") { [weak self] in
            guard let self else { return }
            self.fromMenu { self.duplicate(self.blocks(at: line.location), follows: !isOne) }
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
            self.fromMenu { self.takeOut(self.blocks(at: line.location), keepingWords: true) }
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
                self.rewrite(at: line) { BlockOps.turned($0, into: kind, in: $1, fences: self.styler.fences) }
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
    private func rewrite(at line: NSRange, _ edits: ([NSRange], NSString) -> [BlockOps.Edit]) {
        fromMenu {
            let blocks = blocks(at: line.location)
            guard let view = textView, let first = blocks.first else { return }
            let edits = edits(blocks, view.string as NSString), picked = blocks.reduce(first, NSUnionRange)
            leavePage(changedBy: edits)
            write(edits, around: edits.map(\.range.location), after: .moved, keeping: blockMode && blocks.count > 1 ? picked : view.selectedRange())
        }
    }

    // MARK: Position

    /// Move up and down, Outdent and Indent for `blocks`, those that do something.
    private func places(of blocks: [NSRange], at line: NSRange, in text: NSString) -> [NSMenuItem] {
        Place.all.compactMap { place in
            switch place.move {
            case .past(let up):
                guard canMove(blocks, up: up, in: text) else { return nil }
                return verb(place, at: line) { $0.move($1, up: up) }
            case .step(let step):
                guard canNest(blocks, by: step, in: text) else { return nil }
                return verb(place, at: line) { $0.nest($1, by: step) }
            }
        }
    }

    private func verb(_ place: Place, at line: NSRange, _ run: @escaping (EditorSession, [NSRange]) -> Void) -> NSMenuItem {
        BlockMenuItem(place.name, icon: place.icon) { [weak self] in
            guard let self else { return }
            self.fromMenu { run(self, self.blocks(at: line.location)) }
        }
    }

    /// A move of a block in its note, as the menu names it.
    private struct Place {
        enum Move { case past(up: Bool), step(Int) }
        let name: String, icon: String, move: Move
        static let all = [Place(name: "Move up", icon: "ArrowUp", move: .past(up: true)), Place(name: "Move down", icon: "ArrowDown", move: .past(up: false)),
                          Place(name: "Outdent", icon: "IndentDecrease", move: .step(-1)), Place(name: "Indent", icon: "IndentIncrease", move: .step(1))]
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
