import UIKit

/// The slash menu and what its commands put in the note.
extension NoteEditor.Coordinator {
    /// The `/query` before the caret: a slash at the start of the line or
    /// after a space, then up to two words of letters and digits.
    private func slashQuery(in view: UITextView) -> (range: NSRange, query: String)? {
        let caret = view.selectedRange
        guard caret.length == 0 else { return nil }
        return SlashCommand.query(in: view.textStorage.string as NSString, caret: caret.location)
    }

    func updateSlash(in view: UITextView) {
        let found = view.isFirstResponder ? slashQuery(in: view) : nil
        if let closed = slashClosed, found?.range.location != closed { slashClosed = nil }
        guard let found, found.range.location != slashClosed else { hideSlash(); return }
        if slashTemplates == nil { readTemplates(now: !found.query.isEmpty) }
        let types = chrome.store?.types ?? []
        let offered = (SlashMenu.Command.allCases + SlashCommand.types(types) + (slashTemplates ?? []).map { .template($0.path, $0.title) })
            .filter { outside == nil || ![.image, .file].contains($0) }
        let commands = SlashMenu.Command.found(offered, by: found.query, at: view.selectedRange.location, in: view.textStorage.string as NSString)
        guard !commands.isEmpty else { hideSlash(); return }
        slash = found
        let menu: SlashMenu
        let appearing = slashMenu == nil
        if let slashMenu { menu = slashMenu } else {
            guard let window = view.window else { return }
            menu = SlashMenu { [weak self] command in self?.run(command) }
            // On the window, so it floats over the page's own chrome too.
            window.addSubview(menu)
            slashMenu = menu
            (view as? NoteTextView)?.overlay = menu
        }
        menu.show(commands, of: types)
        readGlances(for: menu, of: types)
        place(menu, in: view)
        guard appearing else { return }
        menu.alpha = 0
        menu.transform = ReduceMotion.isOn ? .identity : CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.koreAnimate(springDuration: 0.32, bounce: 0.18) {
            menu.alpha = 1
            menu.transform = .identity
        }
    }

    /// The vault's templates: a bare `/` shows at once and they join it.
    private func readTemplates(now: Bool) {
        let tools = self.tools
        if now { slashTemplates = NoteTemplates.list(in: tools); return }
        slashTemplates = []
        Task { [weak self] in
            let listed = await Task.detached(priority: .userInitiated) { NoteTemplates.list(in: tools) }.value
            guard let self, self.slash != nil, !listed.isEmpty, let view = self.textView else { return }
            self.slashTemplates = listed
            self.updateSlash(in: view)
        }
    }

    /// Reads what the cards on show draw, a type once while the menu is open.
    private func readGlances(for menu: SlashMenu, of types: [NoteType]) {
        guard let store = chrome.store else { return }
        for section in SlashCommand.sections(menu.commands) {
            guard case .views(let slashed) = section.group, menu.glances.byType[slashed.tag] == nil,
                  let type = types.first(where: { $0.tag == slashed.tag }) else { continue }
            menu.glances.byType[slashed.tag] = [:]
            Task { [glances = menu.glances] in glances.byType[slashed.tag] = await store.glances(of: type) }
        }
    }

    /// Above the caret, on screen and clear of the keyboard; below it when
    /// there is more room there. A card taller than the room scrolls.
    func place(_ menu: SlashMenu, in view: UITextView) {
        guard let slash, let window = view.window,
              let start = view.position(from: view.beginningOfDocument, offset: slash.range.location) else { return }
        let caret = view.convert(view.caretRect(for: start), to: window)
        let page = view.convert(view.bounds, to: window)
        let top = window.safeAreaInsets.top + Tokens.space2
        var bottom = page.maxY - Tokens.space2
        if !keyboard.isNull { bottom = min(bottom, window.convert(keyboard, from: nil).minY - Tokens.space2) }
        let above = caret.minY - Tokens.space2 - top
        let below = bottom - caret.maxY - Tokens.space2
        let preferred = menu.preferredHeight
        let height: CGFloat
        let y: CGFloat
        if above >= preferred || above >= below {
            height = max(min(preferred, above), 44 + 2 * (Tokens.space1 + 2))
            y = caret.minY - Tokens.space2 - height
        } else {
            height = max(min(preferred, below), 44 + 2 * (Tokens.space1 + 2))
            y = caret.maxY + Tokens.space2
        }
        let width = menu.width(in: page.width)
        let x = min(max(caret.minX - Tokens.space4, page.minX + Tokens.space3), page.maxX - width - Tokens.space3)
        let frame = CGRect(x: x, y: y, width: width, height: height)
        // Resize without the open spring scaling it.
        let transform = menu.transform
        menu.transform = .identity
        menu.frame = frame
        menu.transform = transform
    }

    func hideSlash() {
        slash = nil
        slashTemplates = nil
        guard let menu = slashMenu else { return }
        slashMenu = nil
        (textView as? NoteTextView)?.overlay = nil
        UIView.animate(withDuration: 0.12, animations: { menu.alpha = 0 }, completion: { _ in menu.removeFromSuperview() })
    }

    /// Esc: the menu closes and this slash stays plain text.
    func closeSlash() -> Bool {
        guard let slash, slashMenu != nil else { return false }
        slashClosed = slash.range.location
        hideSlash()
        return true
    }

    func run(_ command: SlashMenu.Command) {
        guard let view = textView, let slash else { return }
        if case .type(let type) = command {
            // Its views, as if its name had been typed.
            view.edit(slash.range, "/" + type.query)
            view.selectedRange = NSRange(location: slash.range.location + 1 + (type.query as NSString).length, length: 0)
            textViewDidChange(view)
            updateSlash(in: view)
            return
        }
        hideSlash()
        if case .newView(let type) = command {
            addView(of: type, over: slash.range, in: view)
            return
        }
        let today = ((tools.todayPath() as NSString).lastPathComponent as NSString).deletingPathExtension
        if let pick = command.pick(today: today, now: DatePrefs.time(Date())) {
            if case .block(let block) = pick, block.text.hasPrefix("```") { styler.needsFullRestyle = true }
            press(.pick(pick, over: slash.range), in: view)
            return
        }
        view.edit(slash.range, "")
        view.selectedRange = NSRange(location: slash.range.location, length: 0)
        switch command {
        case .image:
            imageInsertAt = slash.range.location
            pickImage(from: view)
        case .file: pickFiles(from: view)
        case .page: togglePage(in: view)
        case .template(let path, _): insertTemplate(path, in: view)
        default: break
        }
        textViewDidChange(view)
    }

    /// "New view of Project": a table of its notes, saved in the type and shown
    /// here, its options open on its name.
    private func addView(of slashed: SlashType, over range: NSRange, in view: UITextView) {
        guard let store = chrome.store, let type = store.types.first(where: { $0.tag == slashed.tag }) else { return }
        do {
            let added = try store.addView(SavedView(id: "", name: SavedView.newName, view: .table), to: type)
            IntentInbox.shared.namingView = added.view.id
            styler.needsFullRestyle = true
            press(.pick(SlashCommand.block(of: added.fence), over: range), in: view)
        } catch {
            Haptics.notify(.error)
            IntentInbox.shared.tell("Couldn’t add the view")
        }
    }

    /// `/template`: the template's body at the caret with its placeholders
    /// expanded, its properties merged into the note's.
    private func insertTemplate(_ path: String, in view: UITextView) {
        guard let source = try? tools.read(path) else { Haptics.notify(.error); return }
        let values = NoteTemplates.values(title: chrome.title, root: tools.root)
        let result = NoteTemplates.inserting(source, into: view.textStorage.string, at: view.selectedRange.location, values: values)
        styler.needsFullRestyle = true
        view.editWhole(result.text)
        view.selectedRange = NSRange(location: min(result.caret, view.textStorage.length), length: 0)
        placeTitleLine()
        revealCaret(in: view)
    }

    /// Makes the caret's line a heading, list item or quote, in place of
    /// whatever block marker it had, keeping its indent and its text. A page
    /// keeps its kind here, as on the Mac: Turn into changes it.
    func setBlockPrefix(_ prefix: String, in view: UITextView) {
        let text = view.textStorage.string as NSString, line = caretLine(text, view.selectedRange.location)
        if PageBlocks.isTitle(line, in: text) { return }
        if let edit = PageBlocks.unpaged(line, into: prefix, in: text) {
            view.edit(edit.range, edit.replacement)
            view.selectedRange = NSRange(location: PageBlocks.caret(after: edit), length: 0)
            return
        }
        writeMarker(BlockOps.retyped(line, prefix: prefix, in: text), in: view)
    }

    /// Gives the item on the caret's line the mark `item`, its title kept. A
    /// page always has one.
    func setItemMark(_ item: String, in view: UITextView) {
        let text = view.textStorage.string as NSString, line = caretLine(text, view.selectedRange.location)
        if item.isEmpty, PageBlocks.isTitle(line, in: text) { return }
        writeMarker(BlockOps.remarked(line, item: item, in: text), in: view)
    }

    private func writeMarker(_ marker: BlockOps.Edit, in view: UITextView) {
        let caret = view.selectedRange.location
        let edit = BlockGaps.marking(marker.range, with: marker.replacement, in: view.textStorage.string as NSString)
        view.edit(edit.range, edit.text)
        view.selectedRange = NSRange(location: max(edit.caret, caret + (edit.text as NSString).length - edit.range.length), length: 0)
    }

    /// The line holding `caret`; an empty range at the end on the empty
    /// last line after a final newline (lineRange would give the line above).
    func caretLine(_ text: NSString, _ caret: Int) -> NSRange {
        // The last character read alone: `hasSuffix` copied a long note's text on every key.
        if caret >= text.length, text.length == 0 || text.character(at: text.length - 1) == 10 { return NSRange(location: text.length, length: 0) }
        return text.lineRange(for: NSRange(location: min(caret, max(0, text.length - 1)), length: 0))
    }

    func insert(_ string: String, caretAfter: Int?, in view: UITextView) {
        write(string, over: NSRange(location: view.selectedRange.location, length: 0),
              selecting: NSRange(location: caretAfter ?? (string as NSString).length, length: 0), in: view)
        revealCaret(in: view)
    }

    /// Writes `string` over `range`, then selects `selection`, counted from its
    /// start. On an empty line it goes in as its first letter would, so the
    /// blocks around stay apart from it (BlockGaps).
    func write(_ string: String, over range: NSRange, selecting selection: NSRange, in view: UITextView) {
        let edit = range.length > 0 ? nil : BlockGaps.change(range, typing: string, selection: range, in: view.textStorage.string as NSString)
        let start = edit.map { $0.caret - (string as NSString).length } ?? range.location
        view.edit(edit?.range ?? range, edit?.text ?? string)
        view.selectedRange = NSRange(location: start + selection.location, length: selection.length)
    }

    /// Keeps the caret's line in view now and once UIKit has finished its
    /// own adjustments for this edit.
    func revealCaret(in view: UITextView) {
        guard let view = view as? NoteTextView else { return }
        view.revealCaret()
        DispatchQueue.main.async { [weak view] in view?.revealCaret() }
    }
}
