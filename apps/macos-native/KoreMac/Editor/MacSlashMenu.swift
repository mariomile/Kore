import AppKit

/// The editor's slash menu on the Mac (Tauri's slash menu): typing `/` at a
/// line's start or after a space opens a card under the caret with the
/// blocks a note can hold in groups, the vault's types and templates, and
/// what the lit one makes beside them. Typing narrows it, ↑ ↓ move, with ⌥
/// from group to group, Return or Tab picks, Esc leaves the slash as text.
/// The commands are the iPhone's (`SlashCommand`); this is the AppKit host.
@MainActor
final class MacSlashController {
    weak var textView: MacNoteTextView?
    let vault: Vault
    /// A note that can keep a picture beside it: `/image` is offered.
    let keepsPictures: Bool
    /// The types whose views a block can show, from the page.
    var types: [NoteType] {
        get { model.types }
        set { model.types = newValue }
    }
    /// The note's title, for a template's `{{title}}`.
    var title: () -> String = { "" }

    private var current: (range: NSRange, query: String)?
    private var closedAt: Int?
    private var templates: [NoteTemplates.Entry]?
    private let card = TypedCard()
    let model = SlashModel()
    private var running = false

    nonisolated init(vault: Vault, keepsPictures: Bool = true) {
        self.vault = vault
        self.keepsPictures = keepsPictures
    }

    // MARK: Following the caret

    /// Only what is `typed` opens it, never a caret that comes by a `/word`.
    func update(typed: Bool = true) {
        guard !running, let view = textView else { return }
        let range = view.selectedRange()
        let found = range.length == 0 && view.window?.firstResponder === view
            ? SlashCommand.query(in: view.string as NSString, caret: range.location) : nil
        if let closedAt, found?.range.location != closedAt { self.closedAt = nil }
        guard let found, found.range.location != closedAt, typed || current?.range.location == found.range.location else { hide(); return }
        if templates == nil { readTemplates(now: !found.query.isEmpty) }
        let all = (SlashCommand.allCases + SlashCommand.types(types) + (templates ?? []).map { .template($0.path, $0.title) }).filter { keepsPictures || $0 != .image }
        let commands = SlashCommand.found(all, by: found.query, at: range.location, in: view.string as NSString)
        guard !commands.isEmpty else { hide(); return }
        // What joins the list later moves no light.
        let lit = current?.query == found.query ? model.litCommand.flatMap(commands.firstIndex(of:)) : nil
        current = found
        model.commands = commands
        model.lit.light(lit ?? 0)
        readLit()
        show(from: found.range.location, in: view)
    }

    /// The vault's templates: a bare `/` shows at once and they join it.
    private func readTemplates(now: Bool) {
        if now { templates = NoteTemplates.list(in: vault); return }
        templates = []
        Task { [weak self, vault] in
            let listed = await Task.detached(priority: .userInitiated) { NoteTemplates.list(in: vault) }.value
            guard let self, self.current != nil, !listed.isEmpty else { return }
            self.templates = listed
            self.update(typed: false)
        }
    }

    func hide() {
        current = nil
        templates = nil
        model.glances = [:]
        model.templates = [:]
        card.hide()
    }

    /// The keys the open menu takes from the text view. AppKit reads ⌥↑ and
    /// ⌥↓ as two moves each: one letter, then to the paragraph's edge.
    func handle(_ selector: Selector, option: Bool = NSApp.currentEvent?.modifierFlags.contains(.option) == true) -> Bool {
        guard current != nil, card.isOpen else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)): step(.down)
        case #selector(NSResponder.moveUp(_:)): step(.up)
        case #selector(NSResponder.moveToEndOfParagraph(_:)) where option: step(.groupDown)
        case #selector(NSResponder.moveToBeginningOfParagraph(_:)) where option: step(.groupUp)
        case #selector(NSResponder.moveForward(_:)) where option, #selector(NSResponder.moveBackward(_:)) where option: break
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if let command = model.litCommand { run(command) }
        case #selector(NSResponder.cancelOperation(_:)):
            closedAt = current?.range.location
            hide()
        default:
            return false
        }
        return true
    }

    private func step(_ step: SlashCommand.Step) {
        model.lit.light(SlashCommand.step(step, from: model.lit.index, in: model.commands))
    }

    // MARK: The card

    /// Reads what the preview of the lit command draws, once while the menu is open.
    private func readLit() {
        switch model.litCommand {
        case .view(let view): readGlances(of: view.type)
        case .newView(let type), .type(let type): readGlances(of: type)
        case .template(let path, _):
            guard model.templates[path] == nil else { return }
            let source = (try? vault.read(path)) ?? ""
            model.templates[path] = NoteTemplates.expand(NoteTemplates.body(source), NoteTemplates.values(title: title(), root: vault.root))
        default: break
        }
    }

    private func readGlances(of slashed: SlashType) {
        guard model.glances[slashed.tag] == nil, let store = MacSession.current?.store,
              let type = types.first(where: { $0.tag == slashed.tag }) else { return }
        model.glances[slashed.tag] = [:]
        Task { [model] in
            let glances = await store.glances(of: type)
            if model.glances[slashed.tag] != nil { model.glances[slashed.tag] = glances }
        }
    }

    private func show(from offset: Int, in view: MacNoteTextView) {
        let sections = SlashCommand.sections(model.commands)
        let whole = SlashList.size(sections, showsPreview: true)
        model.showsPreview = TypedCard.fits(width: whole.width, in: view.window)
        let size = model.showsPreview ? whole : SlashList.size(sections, showsPreview: false)
        card.show(height: size.height, width: size.width, from: offset, in: view) {
            model.pick = { [weak self] command in self?.run(command) }
            model.onLit = { [weak self] in self?.readLit() }
            return SlashList(model: model)
        }
    }

    // MARK: Running a command

    private func run(_ command: SlashCommand) {
        guard let view = textView, let current else { return }
        hide()
        if case .type(let type) = command {
            // Its views, as if its name had been typed.
            running = true
            edit(current.range, "/" + type.query)
            select(current.range.location + 1 + (type.query as NSString).length)
            running = false
            update()
            return
        }
        running = true
        defer { running = false }
        let today = ((vault.todayPath() as NSString).lastPathComponent as NSString).deletingPathExtension
        if let pick = command.pick(today: today, now: Self.clock.string(from: Date())) {
            view.press(.pick(pick, over: current.range))
            return
        }
        if case .newView(let type) = command {
            addView(of: type, over: current.range)
            return
        }
        edit(current.range, "")
        select(current.range.location)
        switch command {
        case .image: pickImage()
        case .page: session?.togglePage()
        case .template(let path, _): insertTemplate(path)
        default: break
        }
        session?.keepInPage()
        view.scrollRangeToVisible(view.selectedRange())
    }

    private var session: EditorSession? { textView?.delegate as? EditorSession }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.timeStyle = .short
        return f
    }()

    private var text: NSString { (textView?.string ?? "") as NSString }
    private var caret: Int { textView?.selectedRange().location ?? 0 }

    /// One undoable typed edit.
    private func edit(_ range: NSRange, _ string: String) {
        guard let view = textView, let storage = view.textStorage,
              view.shouldChangeText(in: range, replacementString: string) else { return }
        storage.replaceCharacters(in: range, with: string)
        view.didChangeText()
    }

    private func select(_ location: Int) { textView?.setSelectedRange(NSRange(location: location, length: 0)) }

    /// "New view of Project": a table of its notes, saved in the type and shown
    /// here, its options open and its name ready to type.
    private func addView(of slashed: SlashType, over range: NSRange) {
        guard let view = textView, let session = MacSession.current, let store = session.store,
              let type = types.first(where: { $0.tag == slashed.tag }) else { return }
        do {
            let added = try store.addView(SavedView(id: "", name: SavedView.newName, view: .table), to: type)
            session.namingView = added.view.id
            _ = view.press(.pick(SlashCommand.block(of: added.fence), over: range))
        } catch {
            session.notify("Couldn’t add the view", failed: true)
        }
    }

    /// `/template`: its body at the caret, placeholders expanded, its
    /// properties merged into the note's.
    private func insertTemplate(_ path: String) {
        guard let source = try? vault.read(path) else { NSSound.beep(); return }
        let values = NoteTemplates.values(title: title(), root: vault.root)
        let result = NoteTemplates.inserting(source, into: text as String, at: caret, values: values)
        edit(NSRange(location: 0, length: text.length), result.text)
        select(min(result.caret, text.length))
    }

    /// `/image`: a picture from disk, copied into `attachments/` and embedded.
    private func pickImage() {
        let at = caret
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        open.allowsMultipleSelection = false
        guard open.runModal() == .OK, let url = open.url, let data = try? Data(contentsOf: url),
              let name = try? vault.saveAttachment(data, named: url.lastPathComponent) else { return }
        let embed = "![[\(name)]]", place = min(at, text.length)
        edit(NSRange(location: place, length: 0), embed)
        select(place + (embed as NSString).length)
    }
}
