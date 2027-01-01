import AppKit
import SwiftUI

/// How many times SwiftUI updated an editor (the bench reads it per key: a
/// keystroke should not rebuild the page that hosts the editor, Astra 12).
@MainActor enum EditorUpdates {
    static var count = 0
}

/// One note's editor: the Markdown file, live-styled in a TextKit 2 text view,
/// saved as you type with Kore's compare-before-write rule (#437). A SwiftUI
/// header (the title and properties) scrolls with the text.
struct MacEditor<Header: View>: NSViewRepresentable {
    @AppStorage(MacAppearance.spellKey) private var spellCheck = true
    @AppStorage(MacSmoothCaret.key) private var smoothCaret = true
    let path: String
    let vault: Vault
    /// The file being edited when it is not one of the vault's notes: read
    /// and saved where it is, while links, templates and Ask AI stay the vault's.
    var outside: OutsideFile? = nil
    /// A locked file is read, never typed in.
    var editable = true
    var focus = false
    /// What an empty note asks, in quiet words where its text will start.
    var placeholder = ""
    let header: Header
    /// Drawn under the text (a note's incoming backlinks).
    var footer: AnyView? = nil
    /// Drawn between a title heading and the body (the note's properties).
    var titleAccessory: AnyView? = nil
    var onLink: (String) -> Void = { _ in }
    var onSaved: (String) -> Void = { _ in }
    var onText: (String) -> Void = { _ in }
    /// The text starts or stops opening with a `# ` title.
    var onTitle: (Bool) -> Void = { _ in }
    /// Lets the page change the text as a typed edit (undoable, saved the usual way).
    var handle: EditorHandle? = nil
    /// The vault's types, for the slash menu's collection views.
    var types: [NoteType] = []
    /// A note the `[[` menu made.
    var onCreated: (String) -> Void = { _ in }
    /// The text took the keys.
    var onFocus: () -> Void = {}
    /// One row of a longer page (the continuous daily stream): the editor is
    /// as tall as its text and the page around it scrolls.
    var embedded = false

    func makeCoordinator() -> EditorSession { EditorSession(path: path, vault: vault, outside: outside) }

    func makeNSView(context: Context) -> NSScrollView {
        let session = context.coordinator
        let text = MacNoteTextView.make()
        session.textView = text
        session.takeFolds(from: text)
        text.onZoom = { [weak session] into in session?.zoom(in: into) }
        text.onBlockKey = { [weak session] key in session?.run(key) ?? false }
        text.onMoveBlock = { [weak session] up in session?.moveBlock(up: up) ?? false }
        text.onDuplicateBlock = { [weak session] in
            guard let session, let view = session.textView else { return }
            if session.blockMode { session.duplicateSelectedBlocks(); return }
            let text = view.string as NSString
            guard text.length > 0 else { return }
            session.duplicateBlock(at: text.lineRange(for: NSRange(location: min(view.selectedRange().location, text.length - 1), length: 0)))
        }
        text.onGripLine = { [weak session] point in session?.gripLine(at: point) }
        text.inFence = { [weak session] at in session?.styler.fences.contains { NSLocationInRange(at, $0) && at > $0.location } ?? false }
        text.saveFile = { [vault, weak session, weak text] data, name, ownName in
            guard let session, session.takesFiles(), let origin = PastedResources.origin(of: session.path, text: text?.string) else { return nil }
            return PastedResources.save(data, named: name, from: origin, in: vault) { data, name in
                ownName ? try vault.keepAsset(data, named: name) : try vault.saveAsset(data, extension: (name as NSString).pathExtension)
            }
        }
        text.onPastedLink = { [vault, weak session, weak text] address in
            guard let session, session.outside == nil, let origin = PastedResources.origin(of: session.path, text: text?.string) else { return }
            PastedResources.collect(link: address, from: origin, in: vault)
        }
        text.onPostCardHead = { [vault, outside, weak text] url, head, near in
            // The card keeps the post's pictures beside the note.
            guard outside == nil else { return }
            Task { @MainActor [weak text] in
                guard let card = await XPostCard.read(url, keepingImagesIn: vault) else { return }
                text?.placePostCard(card, for: head, near: near)
            }
        }
        text.grip.onClick = { [weak session] grip in session?.showBlockMenu(from: grip) }
        text.grip.onDragOut = { [weak session, weak text] event in
            guard let text else { return }
            session?.dragBlockOut(from: text.grip, event: event)
        }
        text.registerForDraggedTypes(text.registeredDraggedTypes + [.koreBlock])
        text.onLandBlock = { [weak session] piece, sender in session?.landBlock(piece, from: sender) ?? piece }
        text.grip.onDrag = { [weak session, weak text] point, event in
            guard let text else { return }
            session?.dragBlock(from: text.grip.line, to: point, event: event)
        }
        text.onUnfoldAll = { [weak session, weak text] in
            guard let session, let text, let storage = text.textStorage else { return }
            session.styler.unfoldAll(in: storage)
            text.placeEmbedsSoon()
        }
        // A file the note names: beside it when the note is outside the vault, else the vault's.
        let openFile: (String) -> Void = { [outside] name in
            if let outside { MacSession.current?.openLink(name, from: outside) } else { _ = MacSession.current?.openFile(name) }
        }
        text.makeEmbed = { [weak session, weak text] block, actions in
            MainActor.assumeIsolated {
                // The line grows to the room its card asks for.
                let grow: (CGFloat) -> Void = { [weak session, weak text, weak block] height in
                    guard let block, let session, let text, let storage = text.textStorage else { return }
                    session.styler.embedMeasured(block, height: height, in: storage)
                    text.placeEmbedsSoon(updateTitle: false)
                }
                // The same, and the next card of its kind opens at that room.
                let key = block.key
                let keep: (CGFloat) -> Void = { height in
                    guard height > 0 else { return }
                    MacEmbedBlock.measured[key] = height
                    grow(height)
                }
                switch block.kind {
                case .collection(let fence):
                    guard let current = MacSession.current, let store = current.store else { return NSView() }
                    weak var made: NSView?
                    // A block above the window's top changes its room under a line being read, which stays.
                    let settle: (CGFloat) -> Void = { [weak text] height in
                        guard let text, let made else { return keep(height) }
                        text.keepingPlace(under: made.frame) { keep(height) }
                    }
                    let card = NSHostingView(rootView: CollectionEmbedCard(written: fence, actions: actions, onHeight: settle).environment(store).environment(current))
                    made = card
                    return card
                case .note(let embed):
                    guard let current = MacSession.current, let store = current.store, let session else { return NSView() }
                    // The line keeps the room the card laid itself out in.
                    let card = MacNoteEmbedCard(embed: embed, sourcePath: session.path, actions: actions, onHeight: keep)
                    return NSHostingView(rootView: card.environment(store).environment(current))
                case .diagram, .math:
                    return MacWebCard(block: block, edit: actions.edit, onHeight: grow)
                case .html, .page:
                    return MacFrameCard(block: block, edit: actions.edit, onHeight: grow)
                case .locked:
                    return NSHostingView(rootView: MacEmbedNotice.locked(edit: actions.edit))
                case .media(let file, let kind, let name):
                    return MacMediaCard(file: file, kind: kind, name: name, onHeight: keep)
                case .pdf(let file, let embed):
                    return NSHostingView(rootView: MacPDFCard(file: CardFile(at: file), title: VaultMedia.pdfName(embed.name), actions: actions, onHeight: keep) {
                        openFile(embed.path)
                    })
                case .video(let preview):
                    return MacVideoCard(preview: preview, onHeight: keep) { [weak text, weak block] seconds in
                        if let block { text?.saveMoment(seconds, of: block) }
                    }
                }
            }
        }
        text.agentViews = { [weak session] in session?.agentMarks.views ?? [] }
        text.onPointer = { [weak session] point in session?.agentMarks.pointer(at: point) }
        text.onPlaced = { [weak session] in
            session?.agentMarks.place()
            session?.find?.paint()
        }
        session.slash.textView = text
        session.links.textView = text
        text.delegate = session
        text.isEditable = editable
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.isAutomaticDataDetectionEnabled = false
        text.smartInsertDeleteEnabled = false
        text.isContinuousSpellCheckingEnabled = spellCheck
        text.drawsBackground = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.insertionPointColor = MacTokens.ns(.accent)
        text.useSmoothCaret(smoothCaret)
        text.selectedTextAttributes = [.backgroundColor: MacTokens.ns(.accentSoft)]
        text.textLayoutManager?.delegate = session.layout
        session.layout.host = text
        text.textStorage?.delegate = session.styler
        session.styler.composing = { [weak text] in text?.hasMarkedText() ?? false }
        session.styler.windowStart = { [weak text] in text?.windowStart }
        session.styler.screenEnd = { [weak text] in text?.embedRange.map(NSMaxRange) }
        session.styler.onEdit = { [weak text] in text?.placeBeforeEdit?.move(withEditAt: $0, removed: $1, by: $2) }
        text.typingAttributes = session.styler.baseAttributes
        text.setAccessibilityLabel("Note text")
        text.prompt = placeholder
        text.promptAttributes = { [weak session] in session?.styler.baseAttributes ?? [:] }
        text.onLink = { target in session.onLink(target) }
        text.onTag = { [weak session] tag, point in session?.clickTag(tag, at: point) }
        text.onHover = { [weak text] hover, glyphs in
            guard let text else { return }
            switch hover {
            case .link(let target): LinkPeek.shared.show(target, at: glyphs, in: text)
            case .footnote(let id): LinkPeek.shared.show(footnote: id, at: glyphs, in: text)
            }
        }
        text.onForceLink = { [weak text] target, rect in
            guard let text else { return }
            NotePeek.shared.show(target, at: rect, in: text)
        }
        text.onToggleTask = { start in session.toggleTask(lineStart: start) }
        text.onSetTask = { start, state in session.setTask(lineStart: start, to: state) }
        text.onOpenPicture = { source in openFile(source.removingPercentEncoding ?? source) }
        text.onAIMenu = { [weak text] in
            guard let text else { return }
            AISelection.show(in: text, vault: session.tools)
        }
        session.selectionBar.view = text
        text.onLinkMenu = { session.selectionBar.showLinkPicker() }

        text.onColumnWidth = { [weak session, weak text] width in
            guard let session, let storage = text?.textStorage else { return }
            session.styler.setColumnWidth(width, in: storage)
            if session.columnWidth.width != width { session.columnWidth.width = width }
        }
        let host = ColumnHost(rootView: ColumnFrame(column: session.columnWidth, content: header))
        host.sizingOptions = [.intrinsicContentSize]
        // An icon or a cover changes the header's height after SwiftUI lays it
        // out: place the text under it again, or the icon lands on the text.
        host.onResize = { [weak text] in text?.layoutColumn() }
        host.landsFold = { [weak text] in text?.landFold() ?? false }
        text.header = host
        session.header = host
        let accessory = ColumnHost(rootView: ColumnFrame(column: session.columnWidth, content: titleAccessory ?? AnyView(EmptyView())))
        accessory.sizingOptions = [.intrinsicContentSize]
        accessory.onResize = { [weak text] in text?.placeEmbedsSoon() }
        // A row more than its frame waits for the text to make room: it is
        // never drawn over the words below.
        accessory.clipsToBounds = true
        accessory.landsFold = { [weak text] in text?.landFold() ?? false }
        text.titleAccessory = accessory
        session.titleAccessory = accessory
        text.onTitle = onTitle
        text.onTitleGap = { [weak session, weak text] gap in
            guard let session, let text, let storage = text.textStorage else { return }
            session.styler.titleGap = gap
            session.styler.restyleTitle(storage)
            text.placeEmbedsSoon()
        }
        if let footer {
            let foot = ColumnHost(rootView: ColumnFrame(column: session.columnWidth, content: footer))
            foot.sizingOptions = [.intrinsicContentSize]
            foot.onResize = { [weak text] in text?.layoutColumn() }
            foot.landsFold = { [weak text] in text?.landFold() ?? false }
            text.footer = foot
            session.footer = foot
        }

        let scroll = embedded ? EmbeddedScrollView() : PageScrollView()
        if !embedded { scroll.setAccessibilityIdentifier("page.scroll") }
        scroll.contentView = embedded ? PassthroughClipView() : PageClipView()
        if embedded {
            text.minSize = .zero
            text.embedded = true
            text.onFocus = onFocus
            session.embedded = true
        }
        scroll.documentView = text
        scroll.hasVerticalScroller = !embedded
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.contentView.postsBoundsChangedNotifications = true

        session.onLink = onLink
        session.onSaved = onSaved
        session.onText = onText
        session.slash.types = types
        session.links.onCreated = onCreated
        session.slash.title = { [weak text] in
            let first = (text?.string ?? "").split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
            return first.hasPrefix("# ") ? String(first.dropFirst(2)) : ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        }
        handle?.session = session
        session.load()
        if focus {
            DispatchQueue.main.async {
                text.window?.makeFirstResponder(text)
                text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        EditorUpdates.count += 1
        let session = context.coordinator
        session.page = context.environment.pageVisibility
        if let text = session.textView, text.isContinuousSpellCheckingEnabled != spellCheck {
            text.isContinuousSpellCheckingEnabled = spellCheck
        }
        if let text = session.textView, text.isEditable != editable { text.isEditable = editable }
        session.textView?.useSmoothCaret(smoothCaret)
        session.slash.types = types
        session.links.onCreated = onCreated
        session.onLink = onLink
        session.onSaved = onSaved
        session.onText = onText
        if let host = session.header as? NSHostingView<ColumnFrame<Header>> {
            host.rootView = ColumnFrame(column: session.columnWidth, content: header)
        }
        if let footer, let foot = session.footer as? NSHostingView<ColumnFrame<AnyView>> {
            foot.rootView = ColumnFrame(column: session.columnWidth, content: footer)
        }
        if let accessory = session.titleAccessory as? NSHostingView<ColumnFrame<AnyView>> {
            accessory.rootView = ColumnFrame(column: session.columnWidth, content: titleAccessory ?? AnyView(EmptyView()))
        }
        session.textView?.layoutColumn()
    }

    /// A page fills its place. Without an answer here SwiftUI measures it by
    /// Auto Layout, all the rows under the text included, at every scroll.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard embedded else { return proposal.replacingUnspecifiedDimensions(by: .zero) }
        return CGSize(width: proposal.width ?? 640, height: nsView.intrinsicContentSize.height)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: EditorSession) {
        coordinator.closePostWords()
        coordinator.flush()
        coordinator.stopWatching()
        MainActor.assumeIsolated { coordinator.find?.close(returnKeys: false) }
        coordinator.slash.hide()
        coordinator.links.hide()
        coordinator.history.dropSteps()
    }
}

/// The editor's state: what is on disk (`base`), what is typed, the debounced
/// save and the watch for writes from elsewhere (sync, agents, Obsidian).
final class EditorSession: NSObject, NSTextViewDelegate {
    let path: String
    /// Where the note's file is read and saved.
    let vault: Vault
    /// The open vault: its notes for links and moves, its templates, Ask AI.
    let tools: Vault
    /// The file, when it is not one of the vault's.
    let outside: OutsideFile?
    let styler = MacMarkdownStyler()
    let layout = MacEditorLayout()
    let slash: MacSlashController
    /// `[[`: the vault's notes under the caret.
    let links: MacLinkCompleter
    /// The pill under a selection: marks, Link, Ask AI.
    lazy var selectionBar = SelectionBar(vault: tools)
    /// What agents wrote or show in this note, drawn over its text.
    private(set) lazy var agentMarks = MainActor.assumeIsolated { MacAgentMarks(path: path, session: self) }
    weak var textView: MacNoteTextView?
    /// What Undo takes back in this note, and in no other.
    let history = EditorHistory()
    /// The page this editor is in, whose corner Find's bar takes.
    weak var page: PageVisibility?
    /// Find, while its bar is open on this note.
    var find: NoteFind? { MainActor.assumeIsolated { MacSession.current?.noteFind.flatMap { $0.session === self ? $0 : nil } } }
    /// Whole blocks are selected (BlockSelect), not text.
    var blockMode = false
    /// The block Esc selected, and where the caret was in it.
    var leftCaret: (block: NSRange, caret: Int)?
    /// The end ⇧↑↓ reach out from while blocks are selected (BlockReach).
    var blockAnchor: BlockReach.Anchor?
    var header: NSView?
    var footer: NSView?
    /// The text column's width, which the header, the title's properties and
    /// the footer lay out at: their wrapped lines then measure their real height.
    let columnWidth = ColumnWidth()
    var titleAccessory: NSView?
    var onLink: (String) -> Void = { _ in }
    var onSaved: (String) -> Void = { _ in }
    var onText: (String) -> Void = { _ in }

    /// The text this editor last read from or wrote to disk.
    private var base = ""
    /// The note's `# ` title when its links last knew it (`settleTitle`).
    private var settledTitle: String?
    /// The title before it, while the links that went by it are being written.
    private var titleBeingLeft: String?
    private var pending: DispatchWorkItem?
    /// When the oldest edit not on its way to disk was made.
    private var unsavedSince: DispatchTime?
    private var dirty = false
    /// When the text last changed under someone's hands, not by being read.
    private(set) var typedAt: Date?
    private var watch: NSObjectProtocol?
    /// The note is a file, or was one when last looked at.
    private(set) var hasFile = false
    /// The disk was heard of while a save was under way, and not read yet.
    private var heardWhileSaving = false

    private var revealWatch: NSObjectProtocol?
    private var previewWatch: NSObjectProtocol?
    private var pictureWatch: NSObjectProtocol?
    private var imageWatch: NSObjectProtocol?
    private var focusWatch: NSObjectProtocol?
    private var retireWatch: NSObjectProtocol?
    /// A rename, move or delete took this note's file (or its folder): what
    /// was typed is saved, and nothing writes to the old path after. The
    /// path that took it, so a failed action can give it back.
    private var retiredBy: String?
    /// Where the note is now, once it moved (`place`).
    private var movedTo: String?
    /// A row of the daily stream: an empty day stays empty, no starting bullet.
    var embedded = false
    /// Where the note was read before a zoom, to come back to.
    var beforeZoom: BeforeZoom?
    /// The caret goes where it is put, into text the page hides too: after a
    /// hidden `^id` (Return at its line's end), on a card's line (a block verb).
    private(set) var caretRulesOff = false
    func withoutCaretRules(_ place: () -> Void) {
        let before = caretRulesOff
        caretRulesOff = true
        defer { caretRulesOff = before }
        place()
    }
    /// An edit made while zoomed into a page is not checked yet (`keepInPage`).
    var mayStray = false
    /// Where the blocks a grip drags land, while it drags.
    var dropTarget: Int?
    /// What those blocks cover.
    var dragged = NSRange()
    /// The note as it was when the grip lifted them, whose places it carries.
    var liftedFrom: String?

    init(path: String, vault tools: Vault, outside: OutsideFile? = nil) {
        self.path = path
        self.tools = tools
        self.outside = outside
        vault = outside?.home ?? tools
        slash = MacSlashController(vault: tools, keepsPictures: outside == nil)
        links = MacLinkCompleter(vault: tools)
        super.init()
        Self.register(self)
        styler.imageURL = { [vault] in vault.attachmentURL($0) }
        styler.toggledFolds = FoldMemory.read(path)
        styler.onFoldsToggled = { FoldMemory.write($0, for: path) }
        styler.embedHeight = { fence in
            MainActor.assumeIsolated {
                guard let store = MacSession.current?.store else { return MacEmbedBlock.height(rows: 1) }
                return MacEmbedBlock.height(fence, in: store)
            }
        }
        // A rename, move or delete is about to take the file, or a folder it
        // is in (VaultStore.taking): save what is typed now, never write this
        // path again. The store waits for that save (NoteWrites).
        retireWatch = NotificationCenter.default.addObserver(forName: .koreRetireEditor, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let taken = note.object as? String, VaultPath.holds(taken, self.place) else { return }
                if note.userInfo?["revive"] as? Bool == true {
                    // The action failed and the file stayed: save again, with what was typed meanwhile.
                    guard self.retiredBy == taken else { return }
                    self.retiredBy = nil
                    if self.dirty { self.scheduleSave() }
                    return
                }
                guard self.retiredBy == nil else { return }
                if self.textView?.hasMarkedText() == true { self.textView?.unmarkText() }
                self.takeInWords()
                self.flush()
                self.retiredBy = taken
            }
        }
        // A link to a note this editor already has open.
        revealWatch = NotificationCenter.default.addObserver(forName: .koreRevealOffset, object: path, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let spot = note.userInfo?["spot"] as? NoteSpot else { return }
                _ = MacSession.current?.takeLanding(for: self.path)
                self.land(on: spot)
            }
        }
        focusWatch = NotificationCenter.default.addObserver(forName: .koreFocusMode, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.textView?.updateFocusVeil() }
        }
        // A link card's title arrived: lay out again the lines that show it.
        previewWatch = NotificationCenter.default.addObserver(forName: LinkPreviews.changed, object: nil, queue: .main) { [weak self] note in
            guard let url = note.object as? String else { return }
            MainActor.assumeIsolated {
                self?.relayout(.macCard) { ($0 as? String) == url }
                // A mention's site icon is known now.
                self?.relayout(.macMention) { ($0 as? MacMention)?.href == url }
                // A Preview with no saved snapshot draws once its post or video is known.
                if let self, let storage = self.textView?.textStorage { self.styler.restylePreviews(of: url, in: storage) }
            }
        }
        // A Preview's face, photo or poster arrived: its lines draw again.
        pictureWatch = NotificationCenter.default.addObserver(forName: MacWebImages.arrived, object: nil, queue: .main) { [weak self] note in
            guard let source = note.object as? String else { return }
            MainActor.assumeIsolated {
                self?.relayout(.macPost) { ($0 as? MacPostEmbed)?.pictures.contains(source) == true }
                self?.relayout(.macCardPicture) { ($0 as? MacCardPicture)?.source == source }
                self?.relayout(.macMention) { ($0 as? MacMention)?.favicon == source }
            }
        }
        // A vault picture's thumbnail is made: the view draws again, once for
        // every thumbnail made in the same turn. Its size came from the file's
        // header at styling time, so nothing moves: no layout pass, no walk
        // over the note (a note of X posts makes dozens at once, and every
        // kept page heard each one).
        imageWatch = NotificationCenter.default.addObserver(forName: MacImages.ready, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.redrawQueued,
                      let view = self.textView, view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return }
                self.redrawQueued = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.redrawQueued = false
                    self.textView?.needsDisplay = true
                }
            }
        }
    }

    /// A redraw for thumbnails just made waits for the end of this turn.
    private var redrawQueued = false

    /// Lays out again the lines whose `key` value `matches`.
    private func relayout(_ key: NSAttributedString.Key, where matches: (Any?) -> Bool) {
        guard let view = textView, let storage = view.textStorage,
              let manager = view.textLayoutManager, let content = manager.textContentManager else { return }
        storage.enumerateAttribute(key, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil, matches(value),
                  let start = content.location(content.documentRange.location, offsetBy: range.location),
                  let end = content.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end) else { return }
            manager.invalidateLayout(for: textRange)
        }
        view.needsDisplay = true
    }

    deinit {
        if let revealWatch { NotificationCenter.default.removeObserver(revealWatch) }
        if let retireWatch { NotificationCenter.default.removeObserver(retireWatch) }
        if let previewWatch { NotificationCenter.default.removeObserver(previewWatch) }
        if let pictureWatch { NotificationCenter.default.removeObserver(pictureWatch) }
        if let imageWatch { NotificationCenter.default.removeObserver(imageWatch) }
        if let focusWatch { NotificationCenter.default.removeObserver(focusWatch) }
    }

    func reveal(_ offset: Int) {
        guard let view = textView, offset <= (view.string as NSString).length else { return }
        if let zoomed = styler.zoom, !NSLocationInRange(offset, zoomed) { zoom(into: nil) }
        // Inside a closed page: that page opens, so the line is there to see.
        openPage(hiding: offset, focus: true)
        let line = (view.string as NSString).lineRange(for: NSRange(location: offset, length: 0))
        view.setSelectedRange(NSRange(location: view.firstWord(after: line.location) ?? line.location, length: 0))
        // A page still out of sight comes back here, not where it was left.
        view.forgetPlace()
        // Let TextKit lay out the destination before aligning it. A distant
        // fragment can still have an estimated vertical position.
        view.scrollRangeToVisible(line)
        view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        view.layoutSubtreeIfNeeded()
        if let rect = view.firstRectForLine(line) { view.enclosingScrollView?.glide(to: rect.minY - MacTokens.space8) }
        view.window?.makeFirstResponder(view)
    }

    // MARK: Load

    static let startBullet = "- "

    func load() {
        Perf.shared.begin("note_open")
        let text = (try? vault.read(path)) ?? ""
        MainActor.assumeIsolated { if !embedded { ActionSignpost.openedBytes = text.utf8.count } }
        base = text
        settledTitle = TitleRename.title(of: text)
        hasFile = isOnDisk
        // An empty note opens on one bullet, ready to type (Settings > Writing);
        // the bullet alone is never written.
        let bullet = text.isEmpty && MacAppearance.defaultBullet && !embedded && outside == nil
        set(bullet ? Self.startBullet : text)
        if embedded, let manager = textView?.textLayoutManager {
            // A row is as tall as all of its text, so it lays it all out now.
            manager.ensureLayout(for: manager.documentRange)
            textView?.sizeToFit()
        }
        if bullet { textView?.setSelectedRange(NSRange(location: 2, length: 0)) }
        Perf.shared.end("note_open")
        NotificationCenter.default.post(name: .koreEditorLoaded, object: path)
        startWatching()
        refreshInk()
        if !embedded, let spot = MainActor.assumeIsolated({ MacSession.current?.takeLanding(for: path) }) {
            // After the first layout, so the line has a place to scroll to.
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.land(on: spot) } }
        }
    }

    private func set(_ text: String) {
        guard let view = textView, let storage = view.textStorage else { return }
        let caret = TextChange.caret(view.selectedRange().location, from: storage.string, to: text)
        // What agents wrote keeps its place until the text is read again.
        let change = TextChange(from: storage.string, to: text)
        MainActor.assumeIsolated { agentMarks.edited(change.range, change.string) }
        view.keepingPlace(writing: text) {
            keepingZoom {
                // Only the lines that changed: TextKit lets go of the height of
                // every line it is given again, and the styler styles each one.
                storage.replaceCharacters(in: change.range, with: change.string)
            }
            view.setSelectedRange(NSRange(location: caret, length: 0))
        }
        history.clear()
        view.placeEmbedsSoon()
        MainActor.assumeIsolated {
            view.dropHoverCard()
            agentMarks.textReplaced()
            find?.noteChanged()
        }
        onText(text)
    }

    // MARK: Edit

    func undoManager(for view: NSTextView) -> UndoManager? { history.manager }

    func textDidChange(_ notification: Notification) {
        dirty = true
        typedAt = .now
        if let textView { history.changed(in: textView) }
        agentMarks.typed()
        textView?.settleLines()
        checkForStrays()
        MainActor.assumeIsolated { find?.noteChanged() }
        textView?.placeEmbedsSoon()
        textView?.updateFocusVeil()
        scheduleSave()
        scheduleText()
        slash.update()
        links.update()
    }

    /// The page's copy of the text (outline, words, the title row) follows
    /// typing a beat behind: copying a long note and reading it again on
    /// every key is what made keys slow there.
    private var textUpdate: DispatchWorkItem?
    private func scheduleText() {
        textUpdate?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sendText() }
        textUpdate = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func sendText() {
        textUpdate?.cancel()
        textUpdate = nil
        guard let view = textView else { return }
        if let storage = view.textStorage { styler.refreshMoments(in: storage) }
        onText(view.string)
        MainActor.assumeIsolated { agentMarks.update() }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let view = textView, let storage = view.textStorage else { return }
        // The zoomed block was deleted whole: the note shows again.
        if styler.zoom?.length == 0 { zoom(into: nil) }
        // A block selected as one thing stays drawn: the caret is not in it.
        let caret = view.window?.firstResponder === view && view.selectedSolid == nil ? view.selectedRange().location : nil
        styler.moveCaret(to: caret, in: storage)
        view.typingAttributes = styler.baseAttributes
        view.placeEmbedsSoon()
        view.updateFocusVeil()
        view.showBlockSelection(selectedBlocks())
        // The caret's line shows its Markdown, the one it left hides it.
        MainActor.assumeIsolated { find?.noteChanged() }
        slash.update(typed: false)
        links.update(typed: false)
        selectionBar.update()
    }

    func textDidEndEditing(_ notification: Notification) {
        guard let storage = textView?.textStorage else { return }
        styler.moveCaret(to: nil, in: storage)
        MainActor.assumeIsolated { find?.noteChanged() }
        textView?.placeEmbedsSoon()
        textView?.updateFocusVeil()
        slash.hide()
        links.hide()
        flush()
        settleTitle()
    }

    /// A new `# ` title is whole once the caret leaves the note, never a
    /// letter at a time: the links that went by the old one follow then.
    private func settleTitle() {
        guard let old = titleLeft() else { return }
        let path = place, title = settledTitle
        MainActor.assumeIsolated {
            guard let store = MacSession.current?.store else { return }
            titleBeingLeft = old
            Task { [weak self] in
                let followed = await store.followTitle(of: path, from: old)
                guard let self, self.settledTitle == title else { return }
                self.titleBeingLeft = nil
                // Asked again the next time the caret leaves the note.
                if !followed { self.settledTitle = old }
            }
        }
    }

    /// The title the note's links still go by, when it has a new one, which
    /// counts as settled from here on. No link of the vault goes by the title
    /// of a file outside it, and the files beside that one are not Kore's.
    private func titleLeft() -> String? {
        guard outside == nil, retiredBy == nil, let text = textView?.string, let title = TitleRename.title(of: text), title != settledTitle else { return nil }
        // A note with no title went by its file's name.
        let old = settledTitle ?? TextRules.stem(place)
        settledTitle = title
        // A day's name is its date, and a `title:` property names the note over its first line.
        guard vault.naming.daily.date(of: place) == nil,
              NoteTitleField.source(text: text, path: place, naming: vault.naming) != .frontmatter else { return nil }
        return old
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if slash.handle(commandSelector) || links.handle(commandSelector) { return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)), agentMarks.escape() { return true }
        if handleBlockCommand(commandSelector) { return true }
        // Nothing drawn stands before the text's first letter to swap it with.
        if commandSelector == #selector(NSResponder.transpose(_:)), textView.selectedRange().location == styler.frontmatter.map(NSMaxRange) { return true }
        // Escape steps out of a zoom when nothing else wants it (a selection collapses first).
        if commandSelector == #selector(NSResponder.cancelOperation(_:)), styler.zoom != nil, textView.selectedRange().length == 0 {
            zoom(in: false)
            return true
        }
        return false
    }

    func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
        // An id's step may land where a page hides something, and a page's step on a hidden id.
        let stepped = stepAroundId(from: old, to: clampToZoom(pastFrontmatter(new)))
        let shown = stepAroundId(from: old, to: aroundPages(from: old, to: stepped))
        // Past a card or a folded section the next line starts with its marker.
        return snappedToBlocks(self.textView?.outOfMarker(shown) ?? shown)
    }

    /// The caret never lands in the frontmatter: Kore shows it only as the
    /// properties above the text, never as raw YAML (Tauri hides it whole).
    private func pastFrontmatter(_ range: NSRange) -> NSRange {
        guard let fm = styler.frontmatter, range.location < NSMaxRange(fm) else { return range }
        let end = max(NSMaxRange(range), NSMaxRange(fm))
        return NSRange(location: NSMaxRange(fm), length: end - NSMaxRange(fm))
    }

    /// No spelling marks on text Kore hides (the frontmatter, a link's
    /// brackets, a hidden `^id`): they drew as red dots under nothing.
    func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range: NSRange) -> Int {
        guard value != 0, let storage = textView.textStorage, NSMaxRange(range) <= storage.length, range.length > 0 else { return value }
        if let fm = styler.frontmatter, NSIntersectionRange(fm, range).length > 0 { return 0 }
        let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        return (font?.pointSize ?? 12) < 1 ? 0 : value
    }

    /// No key reaches into the hidden properties; the app's own edits do
    /// (`BlockModel.keepingProperties`). True when it made the edit itself.
    private func keepsProperties(_ range: NSRange, _ replacement: String?) -> Bool {
        guard let view = textView, let start = styler.frontmatter.map(NSMaxRange), view.isDeleting || range.location >= start,
              let kept = BlockModel.keepingProperties(range, replacement ?? "", in: view.string as NSString, start: start) else { return false }
        if kept.range.length > 0 || !kept.typed.isEmpty {
            view.type(kept.typed, in: kept.range, caret: kept.range.location + (kept.typed as NSString).length)
        }
        return true
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        guard textView.isEditable, !keepsProperties(range, replacementString) else { return false }
        guard editStaysInZoom(range), !keepsZoomedItem(range, replacementString) else { return false }
        // What any delete key takes is the shared rules' (NoteKeys).
        if let view = self.textView, view.isDeleting, replacementString == "", view.press(.delete(range)) { return false }
        agentMarks.edited(range, replacementString)
        // Words move no other line of a list: a letter doesn't pay for it.
        if replacementString.map({ NoteLine.isOnlyWords(range, $0, in: textView.string as NSString) }) != true { self.textView?.holdBeforeEdit() }
        return true
    }

    /// ⌥⇧↑↓ in a table's body row: the row swaps with its neighbour, the
    /// caret keeping its column. Nil when `caret` is not in a body row.
    private func moveTableRow(at caret: Int, up: Bool) -> Bool? {
        guard let view = textView else { return nil }
        let text = view.string as NSString
        guard caret < text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        guard let row = BlockOps.moveRow(at: line, up: up, in: text) else { return nil }
        guard editStaysInZoom(row.range) else { return false }
        return moving(row.range, to: row.replacement) {
            let moved = (view.string as NSString).lineRange(for: NSRange(location: row.caret, length: 0))
            view.setSelectedRange(NSRange(location: row.caret + min(caret - line.location, max(0, moved.length - 1)), length: 0))
        }
    }

    /// Swaps the caret's block with its sibling (BlockOps), one undo
    /// step, the caret riding along; a numbered list counts on by position.
    func moveBlock(up: Bool) -> Bool {
        if blockMode { return moveSelectedBlocks(up: up) }
        guard let view = textView, let storage = view.textStorage else { return false }
        let caret = view.selectedRange().location
        // In a table's body row the row moves inside its table; the grip moves the table.
        if let moved = moveTableRow(at: caret, up: up) { return moved }
        guard let move = BlockOps.move(at: caret, up: up, in: storage.string as NSString, fences: styler.fences), editStaysInZoom(move.range) else { return false }
        let isMoved = moving(move.range, to: move.replacement) {
            var at = move.caret
            if move.firstNumber != nil {
                for edit in BlockOps.renumbered(around: move.range.location, in: storage.string as NSString, start: move.firstNumber).reversed()
                where replace(edit.range, with: edit.number) {
                    if at > edit.range.location { at += (edit.number as NSString).length - edit.range.length }
                }
            }
            rest(at: at)
        }
        if isMoved { view.scrollRangeToVisible(view.selectedRange()) }
        return isMoved
    }

    /// A click on a task's box: an open task (to do, in progress, deferred)
    /// is done, a done or cancelled one is open again.
    func toggleTask(lineStart: Int) {
        guard let storage = textView?.textStorage else { return }
        let text = storage.string as NSString
        let line = text.paragraphRange(for: NSRange(location: min(lineStart, text.length), length: 0))
        guard let state = NoteLine.onPage(line, in: text).item?.task else { return }
        setTask(lineStart: lineStart, to: state.toggled)
    }

    /// Writes `state`'s mark in the task's box, one undo step. Completing a
    /// `@repeat(...)` task appends its next occurrence to the note in the
    /// same step (Tauri's createRepeatSpawner). Completing one that waits
    /// for an ok approves it: its details are right under it.
    func setTask(lineStart: Int, to state: NoteMarks.TaskState) {
        guard let view = textView, let storage = view.textStorage else { return }
        let text = storage.string as NSString
        let line = text.paragraphRange(for: NSRange(location: min(lineStart, text.length), length: 0))
        let raw = text.substring(with: line) as NSString
        guard let item = NoteLine.onPage(raw as String).item, let current = item.task, current != state else { return }
        let r = raw.range(of: "[", options: [], range: NSRange(location: 0, length: item.marker.length))
        guard r.location != NSNotFound else { return }
        let box = line.location + r.location
        if state == .done, current == .waiting { return approve(at: box, in: view) }
        let task = "[ ]" + raw.substring(from: r.location + 3).trimmingCharacters(in: .newlines)
        let spawned = state == .done && !current.isClosed ? TaskRepeats.spawnLine(afterCompleting: task) : nil
        if state == .done { MainActor.assumeIsolated { MacAppearance.knock() } }
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        view.keepingCaret {
            view.write(state.mark, over: NSRange(location: box + 1, length: 1))
            guard let spawned else { return }
            let end = NSRange(location: storage.length, length: 0)
            view.write((storage.string.hasSuffix("\n") ? "" : "\n") + spawned + "\n", over: end)
        }
    }

    /// Approves the waiting task whose box is at `box`, one undo step. When
    /// the file asks for something else by now, the page shows that instead.
    private func approve(at box: Int, in view: MacNoteTextView) {
        guard let edit = vault.approval(at: box, in: view.string, of: path, base: base) else {
            if dirty { flush() } else { checkDisk() }
            return MainActor.assumeIsolated { _ = MacSession.current?.notify(TaskDesk.changed, failed: true) }
        }
        MainActor.assumeIsolated { MacAppearance.knock() }
        view.undoManager?.beginUndoGrouping()
        defer { view.undoManager?.endUndoGrouping() }
        view.keepingCaret { view.write(edit.text, over: edit.range) }
        // At once: a last step that arrives next must find it approved.
        flush()
    }

    // MARK: Save

    /// Saves 0.35 s after the last edit, and 2 s after the first at the
    /// latest: a crash never takes more, however long nobody pauses.
    private func scheduleSave() {
        pending?.cancel()
        let first = unsavedSince ?? .now()
        unsavedSince = first
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: min(.now() + 0.35, first + 2), execute: work)
    }

    /// Saves run one after another off the main thread: typing never waits
    /// for the disk.
    static let saves = DispatchQueue(label: "app.kore.native.mac.save", qos: .userInitiated)
    /// Files outside the vault wait for the apps that hold them, on their own.
    private static let outsideSaves = DispatchQueue(label: "app.kore.native.mac.save-outside", qos: .userInitiated)
    private var queue: DispatchQueue { outside == nil ? Self.saves : Self.outsideSaves }
    /// Writes queued and not yet done.
    private(set) var saving = 0
    /// Keeps a write queued behind a failed one from merging its lines away.
    private let chain = NoteSaveChain()

    /// Writes now if anything is unsaved. The text this write puts on disk is
    /// the next write's base straight away, so writes in a row never read as
    /// a conflict with each other.
    func flush() {
        pending?.cancel()
        (pending, unsavedSince) = (nil, nil)
        guard retiredBy == nil, dirty, let text = textView?.string else { return }
        dirty = false
        // A daily note with nothing typed stays unwritten.
        if base.isEmpty && (text.isEmpty || text == Self.startBullet) { return }
        let (vault, path, was, chain) = (vault, place, base, chain)
        // The list and the page at the note's new path hear of it as of any write.
        let saved = movedTo == nil ? onSaved : { _ in NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path) }
        base = text
        saving += 1
        // A rename, move or delete waits for this write before it takes the file.
        let file = vault.url(for: path)
        MainActor.assumeIsolated { NoteWrites.shared.began(file) }
        queue.async {
            let started = CACurrentMediaTime()
            // As Kore's note session saves: edits on other lines merge in,
            // the same lines changed two ways ask (Vault.saveEdit).
            let result = Result { try chain.save(text, to: path, base: was, in: vault) }
            let ms = (CACurrentMediaTime() - started) * 1000
            DispatchQueue.main.async { [weak self] in
                Perf.shared.record("save", ms: ms)
                MainActor.assumeIsolated {
                    if case .success = result { NoteWrites.shared.ended(file, landed: true) } else { NoteWrites.shared.ended(file, landed: false) }
                    // You wrote here: agents' runs from now on are "while you were away".
                    if case .success = result { AgentInk.shared.ownerWrote() }
                }
                // The words are in the note where it moved: the copy made at its old path went.
                if let copy = chain.takeCleared() {
                    MainActor.assumeIsolated {
                        guard let store = MacSession.current?.store, store.vault.root == vault.root else { return }
                        store.noteRemovedOnDisk(copy)
                    }
                }
                guard let self else { return }
                self.saving -= 1
                switch result {
                case .success(.saved):
                    self.toldSaveFailed = false
                    self.hasFile = true
                    saved(text)
                    self.refreshInkSoon()
                case .success(.merged(let merged)):
                    // Their lines landed beside ours. Typed since? The next
                    // save merges again from this base; else the page takes them.
                    self.hasFile = true
                    self.closePostWords()
                    if self.textView?.string == text, !self.dirty {
                        self.base = merged
                        self.set(merged)
                    }
                    saved(merged)
                case .success(.clash(let theirs)):
                    self.hasFile = true
                    saved(text)
                    self.clash = (base: self.clash?.base ?? was, theirs: theirs)
                    MainActor.assumeIsolated { NoteClashes.shared.raise(path) }
                case .failure(let error):
                    print("[kore-mac] save_error \(error.localizedDescription)")
                    if self.base == text { self.base = chain.kept ?? was }
                    self.dirty = true
                    MainActor.assumeIsolated { self.tellSaveFailed() }
                }
                self.readWhatWasHeard()
            }
        }
    }

    /// Another app's file can refuse a save: the page says so once, until one
    /// lands. A file that is gone says it in its page's header.
    private var toldSaveFailed = false
    @MainActor private func tellSaveFailed() {
        guard let outside, outside.exists, !toldSaveFailed else { return }
        toldSaveFailed = true
        MacSession.current?.notify("Couldn\u{2019}t save \u{201C}\(outside.name)\u{201D}", failed: true)
    }

    /// Whether a pasted or dropped file can be kept with this note: a file
    /// outside the vault has nowhere to keep it.
    func takesFiles() -> Bool {
        guard outside != nil else { return true }
        MainActor.assumeIsolated { _ = MacSession.current?.notify("Add this file to the vault to keep pictures in it", failed: true) }
        return false
    }

    /// The other side of a clash and the text both started from, while the
    /// prompt asks. This side stays saved meanwhile.
    private var clash: (base: String, theirs: String)?

    /// The prompt's answer. Keep mine: the file already holds it. Load
    /// theirs: their text replaces this page. Keep both: the clashing lines
    /// twice, this side's first, as sync merges them.
    func resolveClash(_ answer: ClashAnswer) {
        MainActor.assumeIsolated { NoteClashes.shared.settle(path) }
        closePostWords()
        guard let clash, let view = textView else { return }
        self.clash = nil
        switch answer {
        case .mine:
            break
        case .theirs:
            flush()
            let (vault, path, theirs, saved) = (vault, path, clash.theirs, onSaved)
            saving += 1
            let file = vault.url(for: path)
            MainActor.assumeIsolated { NoteWrites.shared.began(file) }
            queue.async {
                let written = (try? vault.save(theirs, to: path, base: (try? vault.read(path)) ?? "")) != nil
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { NoteWrites.shared.ended(file, landed: written) }
                    guard let self else { return }
                    self.saving -= 1
                    defer { self.readWhatWasHeard() }
                    guard written else { return }
                    self.base = theirs
                    self.hasFile = true
                    self.set(theirs)
                    saved(theirs)
                }
            }
        case .both:
            let mine = view.string
            let both = NoteMerge.merge(base: clash.base, ours: mine, theirs: clash.theirs, newer: .ours)
                ?? NoteMerge.keepBoth(base: clash.base, ours: mine, theirs: clash.theirs, newer: .ours)
            guard both != mine else { return }
            rewrite { _ in both }
        }
    }

    /// Makes the text `change(text)` in one edit of the lines that change. Undo
    /// and Redo are the same edit again, the other way round: the page and the
    /// caret stay, where AppKit's own Undo goes to the words it puts back.
    func rewrite(_ change: (String) -> String) {
        closePostWords()
        guard let view = textView, let storage = view.textStorage else { return }
        let old = storage.string
        let new = change(old)
        guard new != old else { return }
        let edit = TextChange(from: old, to: new)
        // Before the first change the caret stays (a contact's details land at
        // the end); after it, it moves with the text (icon, cover, property).
        let caret = NSRange(location: TextChange.caret(view.selectedRange().location, from: old, to: new), length: 0)
        view.keepingPlace(writing: new) {
            view.breakUndoCoalescing()
            view.undoManager?.beginUndoGrouping()
            defer { view.undoManager?.endUndoGrouping() }
            view.undoManager?.disableUndoRegistration()
            keepingZoom { replace(edit.range, with: edit.string) }
            view.undoManager?.enableUndoRegistration()
            if storage.string != old { view.undoManager?.registerUndo(withTarget: self) { session in session.rewrite { _ in old } } }
            // Once zoomed again: the whole note shows the caret's page as a card.
            guard storage.string == new else { return }
            view.setSelectedRange(caret)
        }
        guard storage.string == new else { return }
        flush()
        // One pick, not typing: the page shows it now. A beat behind, the
        // field's old value was drawn again as its card closed.
        sendText()
    }

    // MARK: Who wrote each line

    private var inkWork: DispatchWorkItem?
    private static let blames = DispatchQueue(label: "app.kore.native.mac.blame", qos: .utility)

    /// Blames again once the typing settles (Tauri waits 2 s).
    private func refreshInkSoon() {
        inkWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshInk() }
        inkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// Reads who wrote each line, off the main thread, while the setting asks.
    func refreshInk() {
        guard outside == nil, LineAuthors.showAll, let text = textView?.string, !text.isEmpty else {
            return MainActor.assumeIsolated { agentMarks.history = nil }
        }
        let (path, root) = (path, vault.root)
        Self.blames.async {
            let writers = LineAuthors.writers(of: path, content: text, root: root)
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.agentMarks.history = writers } }
        }
    }

    // MARK: Writes from elsewhere

    private var isOnDisk: Bool { FileManager.default.fileExists(atPath: vault.url(for: path).path) }

    /// The vault's one watcher (App/VaultWatcher.swift) and Kore Cloud say
    /// which note changed on disk; no timer per open note.
    private func startWatching() {
        guard watch == nil else { return }
        watch = NotificationCenter.default.addObserver(forName: .koreNoteChangedOnDisk, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? String) == self.path else { return }
                self.checkDisk()
            }
        }
    }

    func stopWatching() {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
    }

    /// Writes the words of a post open for editing into the note.
    func closePostWords() { textView?.postWords?.finish() }

    /// Before the page gives way: what is being typed on it outside the text,
    /// a post's words or a property's value, goes into the note.
    func takeInWords() {
        closePostWords()
        guard let view = textView, let field = view.window?.firstResponder as? NSView,
              field !== view, field.isDescendant(of: view) else { return }
        MainActor.assumeIsolated { PropertyDraft.open?.write() }
    }

    /// Quitting writes what every open note still holds, and waits for it.
    /// The links to a note whose title just changed follow before it ends.
    static func saveAll() {
        for editor in all {
            editor.closePostWords()
            editor.flush()
        }
        saves.sync {}
        outsideSaves.sync {}
        for editor in all {
            for old in [editor.titleBeingLeft, editor.titleLeft()].compactMap({ $0 }) {
                _ = try? editor.vault.followTitle(of: editor.place, from: old)
            }
        }
    }

    // MARK: The note moves or goes

    /// Where the note is: its path, or where it moved. Its last words typed
    /// here go there, until this page gives way to one of the new path.
    var place: String { movedTo ?? path }

    /// Words typed here that are not on their way to disk yet.
    var hasWords: Bool { retiredBy == nil && (dirty || textView?.postWords != nil) }

    /// A save found the note gone from `place` and made its file again (NoteSaveChain).
    var hasRemade: Bool { chain.hasRemade }

    /// The note left its path: for `new`, with the words typed here meanwhile,
    /// or for good. The page of a `day` stays, empty again.
    func noteLeft(for new: String?, day: Bool) {
        // First of all: taking the words in may write them itself, and nothing
        // is written at the old path any more.
        if let new { (movedTo, retiredBy) = (new, nil) }
        takeInWords()
        if new != nil {
            // A save still on its way to the old path, or one that made the
            // file again there, has words the note at the new path lacks.
            if saving > 0 || hasRemade { dirty = true }
            flush()
        }
        guard day else { return }
        pending?.cancel()
        (pending, unsavedSince) = (nil, nil)
        (movedTo, retiredBy, dirty) = (nil, nil, false)
        load()
    }

    /// Takes the file's text when it is not the one this page last read or
    /// wrote. The texts tell, never the file's date: a write that lands right
    /// after a save would pass for that save. Words typed since are saved
    /// first, and their save merges.
    func checkDisk() {
        guard movedTo == nil, !dirty, pending == nil else { return }
        guard saving == 0 else { heardWhileSaving = true; return }
        guard let disk = try? vault.read(path) else { return }
        hasFile = true
        guard disk != base else { return }
        // Words of a post open for editing go into the note first: its save merges them.
        closePostWords()
        guard !dirty else { return }
        // A title written elsewhere took its links along there. One typed
        // here has not yet, whatever else changed in the note.
        let title = TitleRename.title(of: disk)
        if title != TitleRename.title(of: base) { settledTitle = title }
        base = disk
        if disk != textView?.string { set(disk) }
    }

    /// Once the last save under way has ended.
    private func readWhatWasHeard() {
        guard heardWhileSaving, saving == 0 else { return }
        heardWhileSaving = false
        checkDisk()
    }
}

extension Notification.Name {
    /// An editor put its note's text in its view (the object is the path).
    static let koreEditorLoaded = Notification.Name("kore.mac.editorLoaded")
    /// Land an open note (object: its path) on the link's `NoteSpot`.
    static let koreRevealOffset = Notification.Name("kore.mac.revealOffset")
    /// Focus mode was turned on or off (View > Focus Mode).
    static let koreFocusMode = Notification.Name("kore.mac.focusMode")
}

/// The page's way into its editor: set by the editor when it is made.
final class EditorHandle {
    weak var session: EditorSession? {
        didSet {
            guard let onReadingOffset else { return }
            oldValue?.textView?.onReadingOffset = nil
            session?.textView?.onReadingOffset = onReadingOffset
        }
    }

    /// The outline can appear before its editor or outlive a replacement.
    var onReadingOffset: ((Int) -> Void)? {
        didSet { session?.textView?.onReadingOffset = onReadingOffset }
    }

    /// A heading click belongs to this pane even if another shows the same path.
    func reveal(_ offset: Int) { session?.reveal(offset) }

    /// The note as typed, nil once its editor is gone.
    var text: String? { session?.textView?.string }
    func rewrite(_ change: (String) -> String) { session?.rewrite(change) }
    /// Writes the last keystrokes now (a vault-wide read is about to start).
    func flush() {
        session?.closePostWords()
        session?.flush()
    }
    func resolveClash(_ answer: ClashAnswer) { session?.resolveClash(answer) }
    /// Another app may have written the file: takes its text if so. The
    /// vault's watcher says this for the vault's notes.
    func checkDisk() { session?.checkDisk() }

    /// The keys stop reaching the text: something covers it.
    func resignFocus() {
        guard let view = session?.textView, let window = view.window, window.firstResponder === view else { return }
        window.makeFirstResponder(nil)
    }
    /// The keys go back to the text: what covered it is gone.
    func focus() {
        guard let view = session?.textView else { return }
        view.window?.makeFirstResponder(view)
    }
}


/// The scroll view of a page (an editor, the notes list). It rubber-bands only where there
/// is something to scroll, as Tauri's page does: never sideways, and not up
/// or down while the note fits (a short daily note stays put under the wheel).
class PageScrollView: NSScrollView {
    private var watch: NSObjectProtocol?

    override var documentView: NSView? {
        didSet {
            if let watch { NotificationCenter.default.removeObserver(watch) }
            guard let documentView else { return }
            documentView.postsFrameChangedNotifications = true
            watch = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: documentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.documentResized() }
            }
            documentResized()
        }
    }

    deinit {
        if let watch { NotificationCenter.default.removeObserver(watch) }
    }

    override func tile() {
        super.tile()
        documentResized()
    }

    /// What shows of the page: the window's bar may take some of it at the top.
    var shownHeight: CGFloat { contentView.bounds.height - contentInsets.top - contentInsets.bottom }

    func documentResized() {
        horizontalScrollElasticity = .none
        let fits = (documentView?.frame.height ?? 0) <= shownHeight + 0.5
        verticalScrollElasticity = fits ? .none : .allowed
    }
}

/// The scroll view around an editor that is one row of a longer page: as tall
/// as its text, with the wheel and the caret's scrolling passed to the page.
final class EmbeddedScrollView: PageScrollView {
    override func documentResized() { invalidateIntrinsicContentSize() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: max(64, documentView?.frame.height ?? 64))
    }

    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}

/// The clip view of a page. A text view sets its clip view's document
/// cursor to the I-beam, and AppKit then shows that cursor over the whole
/// visible area by cursor rect, whatever is drawn on top: Settings, a dialog,
/// a pane header. So it has none: the text view sets its own cursor only
/// where the pointer lands on the text (`MacNoteTextView.updatePointer`).
class PageClipView: NSClipView {
    override var documentCursor: NSCursor? {
        get { nil }
        set {}
    }
}

/// Never scrolls itself: a rect to show goes to the page's scroll view.
final class PassthroughClipView: PageClipView {
    override func scrollToVisible(_ rect: NSRect) -> Bool {
        guard let outer = enclosingScrollView?.superview else { return false }
        return outer.scrollToVisible(convert(rect, to: outer))
    }
}


/// The editor's text column width, as the header, the title's properties and
/// the footer read it.
@Observable final class ColumnWidth {
    var width: CGFloat = MacTokens.readingWidth
}

/// Content laid out at the column's width, so a hosting view's fitting
/// size is its height at that width, not at its one-line ideal width (a
/// long property list measured on one line, then wrapped, ran over the text).
///
/// Nothing in it moves with the host's height, which comes a moment after the
/// content's while a section folds: it keeps its own height, or its lines
/// would share out the host's and the title slide; and it hangs from the top,
/// or SwiftUI would centre it, half above its place and half below.
struct ColumnFrame<Content: View>: View {
    let column: ColumnWidth
    let content: Content
    var body: some View {
        content.frame(width: column.width, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension NSView {
    /// How tall a section over or under the text wants to be. The hosting view
    /// answers for its content; `fittingSize` asks Auto Layout, which first
    /// walks every view in it, and a long list of backlinks has hundreds.
    var sectionHeight: CGFloat {
        let own = intrinsicContentSize.height
        return own == Self.noIntrinsicMetric ? fittingSize.height : own
    }
}

/// A hosting view that tells the text view when its SwiftUI content changes
/// height, so the column is laid out again on the next turn of the run loop.
final class ColumnHost<Content: View>: NSHostingView<Content> {
    var onResize: (() -> Void)?
    /// Lays the page out at once when this height is a fold's (`PageFold`).
    var landsFold: (() -> Bool)?
    private var pending = false

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        resizeSoon()
    }

    /// SwiftUI can change what it draws without a new intrinsic size reaching
    /// AppKit (content filled in by a task while the page was off screen):
    /// a frame that no longer fits the content asks for a new layout too.
    override func layout() {
        super.layout()
        guard abs(sectionHeight - frame.height) > 0.5 else { return }
        if landsFold?() != true { resizeSoon() }
    }

    private func resizeSoon() {
        guard !pending, onResize != nil else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            // The new height can get here before a layout does.
            if self.landsFold?() != true { self.onResize?() }
        }
    }
}
