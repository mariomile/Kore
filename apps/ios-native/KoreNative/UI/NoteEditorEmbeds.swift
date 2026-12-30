import QuickLook
import UIKit
import UniformTypeIdentifiers

/// The editor's embeds: what the cards need from the vault, what a tap on a
/// card does, sub pages and the zoom into a block, the long-press preview of
/// a wiki link, and files dropped into the note.
extension NoteEditor.Coordinator: UIDropInteractionDelegate {
    func setUpEmbeds(in view: NoteTextView) {
        let services = styler.embeds
        services.note = { [weak self] embed in self?.noteContent(embed) ?? .init(title: embed.target) }
        services.isShown = { [weak self] key in self?.shown.contains(key) ?? false }
        services.height = { WebEmbeds.heights[$0] }
        let web = WebEmbeds()
        web.host = view
        web.onHeight = { [weak self] _, _ in self?.restyleEmbeds() }
        web.makeCollection = { [weak self] fence, height in
            guard let self, let store = chrome.store else { return CollectionCard.empty }
            return CollectionCard(fence: fence, store: store, open: { [weak self] note in
                self?.flush()
                self?.onOpenLink(note.path)
            }, change: { [weak self] old, new, place in self?.replaceFence(old, with: new, near: place) }, height: height)
        }
        web.makeBase = { [weak self] target, name, height in
            guard let self, let store = chrome.store else { return CollectionCard.empty }
            return BaseEmbedCard(target: target, view: name, store: store, open: { [weak self] note in
                self?.flush()
                self?.onOpenLink(note.path)
            }, openBase: { [weak self] in
                self?.flush()
                self?.onOpenLink(name.map { target + "#" + $0 } ?? target)
            }, height: height)
        }
        web.press = { [weak self, weak view] tap, offset in
            guard let self, let view else { return }
            openBlock(tap, at: offset, in: view)
        }
        web.turn = { [weak self, weak view] key in
            guard let self, let view else { return }
            toggleFold(key, in: view)
        }
        web.isSelecting = { [weak self] in self?.blockSelector?.active == true }
        view.webEmbeds = web
        self.web = web
        NotificationCenter.default.addObserver(forName: .koreNoteChangedOnDisk, object: nil, queue: .main) { [weak self] _ in self?.noteCache = [:] }
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        hold.minimumPressDuration = 0.4
        hold.delegate = self
        view.addGestureRecognizer(hold)
        view.addInteraction(UIDropInteraction(delegate: self))
        view.textDropDelegate = self
    }

    // MARK: Embedded notes

    /// The words of `![[Note#Heading]]`, as core's `loadTransclusion`.
    func noteContent(_ embed: EmbedSyntax.NoteEmbed) -> EmbedBlock.NoteContent {
        let key = embed.target + "#" + (embed.heading ?? "")
        if let cached = noteCache[key] { return cached }
        let content = readNote(embed)
        noteCache[key] = content
        return content
    }

    private func readNote(_ embed: EmbedSyntax.NoteEmbed) -> EmbedBlock.NoteContent {
        guard let note = resolve(embed.target) else {
            return .init(title: embed.target, message: "[[\(embed.target)]] doesn’t match a note in this vault.")
        }
        if note.path == path { return .init(title: note.title, message: "This note can’t embed itself.", path: note.path) }
        guard let source = try? tools.read(note.path) else { return .init(title: note.title, message: "This note can’t be read.", path: note.path) }
        guard let markdown = EmbedSyntax.transclusion(source, heading: embed.heading) else {
            return .init(title: note.title, message: "No \(embed.heading?.hasPrefix("^") == true ? "block" : "heading") “\(embed.heading?.trimmingCharacters(in: CharacterSet(charactersIn: "^")) ?? "")” in \(note.title).", path: note.path)
        }
        return .init(title: note.title, markdown: markdown, path: note.path)
    }

    // MARK: Collection fences

    /// Writes a collection fence's new body over the fence nearest to `place`
    /// that reads as `old`, or removes the fence (and its line) when `new` is
    /// nil. Returns the way back; nil when the note holds no such fence.
    @discardableResult
    func replaceFence(_ old: CollectionFence, with new: CollectionFence?, near place: Int) -> (() -> Void)? {
        guard let view = textView as? NoteTextView else { return nil }
        let text = view.textStorage.string as NSString
        let found = Self.fences(in: text).filter { CollectionFence.parse($0.words) == old }
        guard let fence = found.min(by: { abs($0.whole.location - place) < abs($1.whole.location - place) }) else { return nil }
        let before = onDisk(text as String), start = fence.whole.location
        styler.needsFullRestyle = true
        let back: (NoteEditor.Coordinator) -> Void
        if let new {
            view.edit(fence.body, new.body + "\n")
            back = { $0.replaceFence(new, with: old, near: start) }
        } else {
            let block = text.substring(with: fence.whole)
            view.edit(fence.whole, "")
            Haptics.notify(.success)
            back = { $0.putBack(block, at: start) }
        }
        textViewDidChange(view)
        let after = onDisk(view.textStorage.string), path = path, store = chrome.store
        return { [weak self] in
            if let self { return back(self) }
            // The note was closed meanwhile: its file goes back, if it is still as this change left it.
            do {
                guard let store else { throw TypeViewsError.gone }
                try store.vault.edit(path) { now in
                    guard now == after else { throw TypeViewsError.gone }
                    return before
                }
                store.noteChangedOnDisk(path)
            } catch { IntentInbox.shared.tell("Couldn’t undo: the note has changed") }
        }
    }

    /// The note's ` ```collection ` fences: each whole on its lines, and the
    /// lines inside it with what they say.
    static func fences(in text: NSString) -> [(whole: NSRange, body: NSRange, words: String)] {
        var found: [(whole: NSRange, body: NSRange, words: String)] = []
        var location = 0
        var opener: NSRange?
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let content = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            if let start = opener {
                if content.hasPrefix("```") {
                    let body = NSRange(location: NSMaxRange(start), length: line.location - NSMaxRange(start))
                    found.append((NSRange(location: start.location, length: NSMaxRange(line) - start.location), body, text.substring(with: body)))
                    opener = nil
                }
            } else if content == "```collection" {
                opener = line
            } else if content.hasPrefix("```") {
                // Another fence: skip to its end so its lines are never read as a collection.
                var end = NSMaxRange(line)
                while end < text.length {
                    let next = text.lineRange(for: NSRange(location: end, length: 0))
                    end = NSMaxRange(next)
                    if text.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("```") { break }
                }
                location = end
                continue
            }
            location = NSMaxRange(line)
        }
        return found
    }

    /// A removed block, whole on lines of its own where it stood, or as near
    /// as the note still goes.
    private func putBack(_ block: String, at location: Int) {
        guard let view = textView as? NoteTextView else { return }
        let text = view.textStorage.string as NSString
        let isAtEnd = location >= text.length
        let place = isAtEnd ? text.length : text.lineRange(for: NSRange(location: location, length: 0)).location
        let opening = isAtEnd && text.length > 0 && text.character(at: text.length - 1) != 10 ? "\n" : ""
        styler.needsFullRestyle = true
        view.edit(NSRange(location: place, length: 0), opening + block + (isAtEnd || block.hasSuffix("\n") ? "" : "\n"))
        textViewDidChange(view)
    }

    // MARK: Taps

    func blockTap(at point: CGPoint, in view: UITextView) -> (tap: EmbedBlock.Tap, offset: Int)? {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager else { return nil }
        let inContainer = CGPoint(x: point.x - view.textContainerInset.left, y: point.y - view.textContainerInset.top)
        guard let fragment = layout.textLayoutFragment(for: inContainer) as? MarkerFragment else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard let tap = fragment.blockTap(at: CGPoint(x: inContainer.x - frame.minX, y: inContainer.y - frame.minY)) else { return nil }
        return (tap, content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location))
    }

    func openBlock(_ tap: EmbedBlock.Tap, at offset: Int, in view: UITextView) {
        switch tap {
        case .note(let target, let heading):
            flush()
            Haptics.selection()
            onOpenLink(heading.map { target + "#" + $0 } ?? target)
        case .file(let name):
            // A canvas opens as its board, as a `[[link]]` to it does.
            if FileRoute.opens(name) { flush(); onOpenLink(name); return }
            guard let url = vault.attachmentURL(name) else { Haptics.notify(.warning); return }
            FilePreview.show(url, from: view)
        case .page:
            Haptics.impact(.light)
            zoomBlock(at: offset)
        case .web(let address):
            guard let url = URL(string: address) else { return }
            Haptics.selection()
            UIApplication.shared.open(url)
        case .show(let key):
            Haptics.selection()
            WebEmbeds.forget(key)
            shown.insert(key)
            restyleEmbeds()
        }
    }

    // MARK: Sub pages

    /// `/page` and ⌥⌘P: the caret's block becomes a page, or a page words
    /// again (`PageBlocks.turned`, the Mac's rule too).
    func togglePage(in view: UITextView) { turnPage([], at: view.selectedRange.location, in: view) }

    /// Turn into: Page, for the selected blocks: one becomes a page (and a
    /// page stays one), several go into a page together.
    func makePage(of blocks: [NSRange]) {
        guard let view = textView, let first = blocks.first else { return }
        let text = view.textStorage.string as NSString, title = styler.titleLineRange(in: text)
        let others = blocks.filter { $0.location != title?.location }
        if others.count == 1, PageBlocks.isTitle(BlockModel.line(at: others[0].location, in: text), in: text) { return }
        turnPage(blocks, at: first.location, in: view)
        blocksEdited()
    }

    /// One undo step; says why when it can't.
    private func turnPage(_ blocks: [NSRange], at location: Int, in view: UITextView) {
        let text = view.textStorage.string as NSString
        let hidden = styler.foldableSections(text).filter(styler.isShut).map(\.body)
        switch PageBlocks.turned(blocks, at: location, hidden: hidden, title: styler.titleLineRange(in: text), in: text) {
        case .refused(let why): refusePage(why)
        case .edit(let range, let replacement):
            leavePage(changedBy: [(range, replacement)])
            let (edit, title) = PageBlocks.landing((range, replacement), open: styler.openPages, in: view.textStorage.string as NSString)
            styler.needsFullRestyle = true
            view.edit(edit.range, edit.replacement)
            // A card is no place for the caret, which goes on under it.
            let text = view.textStorage.string as NSString, shown = styler.zoom ?? NSRange(location: 0, length: text.length)
            let caret = PageBlocks.stepped(title, from: 0, over: PageBlocks.closed(PageBlocks.all(in: text), open: styler.openPages), within: shown, in: text)
            view.selectedRange = NSRange(location: caret, length: 0)
            Haptics.notify(.success)
        }
    }

    private func refusePage(_ why: String) {
        IntentInbox.shared.tell(why)
        Haptics.notify(.error)
    }

    /// `edits` are about to change the open page's own line: the note shows
    /// what holds it first.
    func leavePage(changedBy edits: [BlockOps.Edit]) {
        guard let view = textView, PageBlocks.touchesOpen(styler.zoom, edits, in: view.textStorage.string as NSString) else { return }
        zoomUp()
    }

    // MARK: Zoom

    /// The lines a zoom into the block at `location` shows: a heading's
    /// section, a list item with what is nested under it, else the line.
    func zoomRange(at location: Int) -> NSRange? {
        guard let view = textView else { return nil }
        return BlockZoomPath.zoomRange(in: view.textStorage.string as NSString, at: location)
    }

    func zoomBlock(at location: Int) {
        guard let range = wholeBlock(at: location) ?? zoomRange(at: location) else { return }
        zoom(into: range)
    }

    /// A zoom asked with a key: the next letter goes where the caret was.
    func writingOn(in view: UITextView, _ zoom: () -> Void) {
        let selection = view.selectedRange, isWriting = view.isFirstResponder
        zoom()
        guard isWriting, !view.isFirstResponder, view.becomeFirstResponder() else { return }
        view.selectedRange = selection
        (view as? NoteTextView)?.revealCaret()
    }

    func zoom(into range: NSRange) {
        guard let view = textView as? NoteTextView else { return }
        if beforeZoom == nil { beforeZoom = view.place() }
        view.endEditing(true)
        setZoom(range, in: view)
        let text = view.textStorage.string as NSString
        let path = BlockZoomPath.crumbs(in: text, above: range.location, titleLine: styler.titleLineRange(in: text))
        let crumbs: [(title: String, go: () -> Void)] = path.map { crumb in
            (crumb.title, { [weak self] in
                guard let self else { return }
                if let target = crumb.range { self.zoom(into: target) } else { self.zoomOut() }
            })
        }
        let bar = ZoomCrumbBar(crumbs: crumbs, up: { [weak self] in self?.zoomUp() })
        view.zoomBar = bar
        view.webEmbeds?.textChanged()
        view.setContentOffset(CGPoint(x: 0, y: -view.adjustedContentInset.top), animated: false)
        view.chromeChanged()
    }

    /// One level up: the parent item, else the enclosing section, else the note.
    func zoomUp() {
        guard let view = textView, let zoomed = styler.zoom else { return }
        let text = view.textStorage.string as NSString
        let path = BlockZoomPath.crumbs(in: text, above: zoomed.location, titleLine: styler.titleLineRange(in: text))
        if let parent = path.last?.range { zoom(into: parent) } else { zoomOut() }
    }

    func zoomOut() {
        guard let view = textView as? NoteTextView else { return }
        setZoom(nil, in: view)
        view.zoomBar = nil
        view.webEmbeds?.textChanged()
        view.chromeChanged()
        if let beforeZoom { view.goBack(to: beforeZoom) }
        beforeZoom = nil
        Haptics.selection()
    }

    /// Shows only `range` of the note, nil for all of it.
    private func setZoom(_ range: NSRange?, in view: NoteTextView) {
        styler.setZoom(range, in: view.textStorage)
        view.fill?.hiddenLinesChanged()
        inkMarks?.shownChanged()
    }

    /// Ask AI on whole blocks: their text, as a selection.
    func askAI(blocks starts: [Int]) {
        guard let view = textView, !starts.isEmpty else { return }
        let ranges = starts.sorted().map { blockRange(at: $0) }
        let union = ranges.dropFirst().reduce(ranges[0]) { NSUnionRange($0, $1) }
        let text = view.textStorage.string as NSString
        guard NSMaxRange(union) <= text.length, AskAI.available(text: text as String) else { Haptics.notify(.warning); return }
        askAI(text.substring(with: union), range: union, in: view)
    }

    // MARK: Wiki link preview

    /// The `[[link]]` a hold at `point` previews. A link with no note yet has
    /// nothing to show: a hold there is its block's.
    func heldLink(at point: CGPoint, in view: UITextView) -> (target: String, note: NoteSummary)? {
        guard let target = link(at: point, in: view), let note = resolve(target) else { return nil }
        return (target, note)
    }

    @objc func longPressed(_ g: UILongPressGestureRecognizer) {
        // A hold on a task's box: its states (Obsidian's marks), shown once
        // the finger lifts, so the lift's own touch can't dismiss the menu.
        if g.state == .began, let view = textView {
            let point = g.location(in: view)
            heldTask = boxHeld(at: point, in: view).map { taskMenu($0, at: point, in: view) }
            if heldTask != nil { Haptics.impact(.medium) }
        }
        if let show = heldTask {
            if g.state == .ended { show() }
            if [.ended, .cancelled, .failed].contains(g.state) { heldTask = nil }
            return
        }
        guard g.state == .began, let view = textView, let (target, note) = heldLink(at: g.location(in: view), in: view),
              let source = try? tools.read(note.path) else { return }
        let markdown = EmbedSyntax.transclusion(source, heading: nil) ?? ""
        guard let window = view.window, let hit = view.closestPosition(to: g.location(in: view)) else { return }
        Haptics.impact(.medium)
        let anchor = view.convert(view.caretRect(for: hit), to: window)
        WikiLinkPreview.show(title: note.title, markdown: markdown, near: anchor, in: window) { [weak self] in
            self?.flush()
            self?.onOpenLink(target)
        }
    }

    // MARK: Dropped files

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.items.contains { item in
            let p = item.itemProvider
            if p.canLoadObject(ofClass: UIImage.self) { return true }
            return p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        guard let view = textView else { return }
        let spot = session.location(in: view)
        if let position = view.closestPosition(to: spot) { view.selectedRange = NSRange(location: view.offset(from: view.beginningOfDocument, to: position), length: 0) }
        for item in session.items {
            let provider = item.itemProvider
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url, url.isFileURL, let data = try? Data(contentsOf: url) else { return }
                    DispatchQueue.main.async { self?.dropFile(data, named: url.lastPathComponent) }
                }
            } else if provider.canLoadObject(ofClass: UIImage.self) {
                _ = provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                    guard let image = object as? UIImage, let data = image.pngData() else { return }
                    DispatchQueue.main.async { if let view = self?.textView { self?.embedImage(data, extension: "png", in: view) } }
                }
            }
        }
    }

    /// Pictures and files are kept in the vault, beside its notes: a file
    /// outside it takes none, and says why.
    func takesFiles() -> Bool {
        guard outside != nil else { return true }
        IntentInbox.shared.tell("Add this file to the vault to keep pictures in it")
        return false
    }

    /// Saved, then said: a file over Tauri's limit gets the same warning, never a wall.
    func warnIfLarge(_ name: String, bytes: Int) {
        if let warning = AttachmentSize.warning(name: name, bytes: bytes) { IntentInbox.shared.tell(warning) }
    }

    /// A dropped or pasted picture goes to the attachment folder; any other
    /// file to `attachments/`, embedded as `![[name]]`, as Tauri's vault-media plugin.
    func dropFile(_ data: Data, named name: String) {
        guard takesFiles(), let view = textView else { return }
        let ext = (name as NSString).pathExtension.lowercased()
        if ImageEmbed.extensions.contains(ext) {
            embedImage(data, extension: ext, in: view)
            return
        }
        guard let saved = try? vault.saveAttachment(data, named: name) else { Haptics.notify(.error); return }
        warnIfLarge(name, bytes: data.count)
        embedAttachment(saved)
    }

    /// `![[name]]` on a line of its own at the caret.
    func embedAttachment(_ saved: String) {
        guard let view = textView else { return }
        let text = view.textStorage.string as NSString
        let at = min(view.selectedRange.location, text.length)
        let before = at > 0 ? text.character(at: at - 1) : 10
        let embed = (before == 10 ? "" : "\n") + "![[\(saved)]]\n"
        view.edit(NSRange(location: at, length: 0), embed)
        view.selectedRange = NSRange(location: at + (embed as NSString).length, length: 0)
        Haptics.notify(.success)
        textViewDidChange(view)
    }
}

enum PastedFile {
    /// The type of a file on the pasteboard with nothing text-like beside
    /// it (no words, no web address, no picture). Read from the types
    /// alone, so asking never shows the paste prompt.
    static func type(_ types: [String]) -> UTType? {
        let all = types.compactMap { UTType($0) }
        guard !all.contains(where: { $0.conforms(to: .text) || $0.conforms(to: .image) || ($0.conforms(to: .url) && $0 != .fileURL) }) else { return nil }
        return all.first { $0 != .fileURL && ($0.conforms(to: .data) || $0.conforms(to: .content)) }
    }
}

/// Opens a vault file in Quick Look.
final class FilePreview: NSObject, QLPreviewControllerDataSource {
    private static var current: FilePreview?
    private let url: URL

    private init(_ url: URL) { self.url = url }

    static func show(_ url: URL, from view: UIView? = nil) {
        var top = (view?.window ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        let previewer = FilePreview(url)
        current = previewer
        let controller = QLPreviewController()
        controller.dataSource = previewer
        top?.present(controller, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
}

/// The card a long press on a `[[wiki link]]` opens: the note's title and
/// its first lines on glass beside the link; a tap opens the note, a tap
/// anywhere else puts it away.
enum WikiLinkPreview {
    static func show(title: String, markdown: String, near anchor: CGRect, in window: UIWindow, open: @escaping () -> Void) {
        let backdrop = UIControl(frame: window.bounds)
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let glass = UIVisualEffectView(effect: UIGlassEffect())
        glass.cornerConfiguration = .uniformCorners(radius: .fixed(22))
        let width = min(window.bounds.width - 2 * Tokens.space4, 340)
        let heading = UILabel()
        heading.text = title
        heading.font = Tokens.inter(16, .semibold)
        heading.textColor = Tokens.text
        let body = UILabel()
        body.numberOfLines = 9
        body.lineBreakMode = .byTruncatingTail
        body.attributedText = EmbedBlock.excerpt(markdown.isEmpty ? "Empty note" : markdown)
        let stack = UIStackView(arrangedSubviews: [heading, body])
        stack.axis = .vertical
        stack.spacing = Tokens.space2
        stack.layoutMargins = UIEdgeInsets(top: Tokens.space4, left: Tokens.space4, bottom: Tokens.space4, right: Tokens.space4)
        stack.isLayoutMarginsRelativeArrangement = true
        stack.frame.size.width = width
        let height = stack.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingExpandedSize.height), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        glass.contentView.addSubview(stack)
        stack.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let below = anchor.maxY + Tokens.space2 + height < window.bounds.height - window.safeAreaInsets.bottom - Tokens.space4
        let y = below ? anchor.maxY + Tokens.space2 : max(window.safeAreaInsets.top + Tokens.space2, anchor.minY - Tokens.space2 - height)
        glass.frame = CGRect(x: (window.bounds.width - width) / 2, y: y, width: width, height: height)
        glass.accessibilityLabel = "Preview of \(title)"
        glass.isAccessibilityElement = false
        backdrop.addSubview(glass)
        window.addSubview(backdrop)
        glass.alpha = 0
        glass.transform = ReduceMotion.isOn ? .identity : CGAffineTransform(scaleX: 0.94, y: 0.94)
        UIView.koreAnimate(springDuration: 0.3, bounce: 0.15) {
            glass.alpha = 1
            glass.transform = .identity
        }
        func dismiss() { UIView.animate(withDuration: 0.15, animations: { backdrop.alpha = 0 }, completion: { _ in backdrop.removeFromSuperview() }) }
        backdrop.addAction(UIAction { _ in dismiss() }, for: .touchUpInside)
        let hit = UIButton(frame: glass.bounds)
        hit.addAction(UIAction { _ in
            dismiss()
            open()
        }, for: .touchUpInside)
        glass.contentView.addSubview(hit)
    }
}
