import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Pictures, cards, videos and files in the note: drawing, picking, pasting and playing them.
extension NoteEditor.Coordinator {
    /// A picture's size or pixels, or a link's preview, arrived: lay out
    /// the lines with embeds and web links again.
    func restyleEmbeds() {
        guard let view = textView else { return }
        let text = view.textStorage.string as NSString
        var offsets: Set<Int> = []
        for needle in ["![", "://"] {
            var search = NSRange(location: 0, length: text.length)
            while true {
                let found = text.range(of: needle, options: [], range: search)
                guard found.location != NSNotFound else { break }
                offsets.insert(text.lineRange(for: found).location)
                let next = NSMaxRange(text.lineRange(for: found))
                search = NSRange(location: next, length: text.length - next)
            }
        }
        web?.textChanged()
        styler.restyleBlocks(view.textStorage)
        guard !offsets.isEmpty else { (view as? NoteTextView)?.chromeChanged(); return }
        styler.restyleLines(view.textStorage, at: Array(offsets))
        // Pictures change the page's height: the headings moved.
        (view as? NoteTextView)?.chromeChanged()
    }

    /// Many arrive at once (the network returned): the note draws again once.
    @objc func previewArrived() {
        guard !previewsDue else { return }
        previewsDue = true
        DispatchQueue.main.async { [weak self] in
            self?.previewsDue = false
            self?.restyleEmbeds()
        }
    }

    func textWidthChanged(_ width: CGFloat) {
        guard abs(width - styler.contentWidth) > 0.5 else { return }
        styler.contentWidth = width
        DispatchQueue.main.async { [weak self] in
            guard let self, let view = textView else { return }
            styler.restyleTables(view.textStorage)
            restyleEmbeds()
        }
    }

    /// The picture drawn under `point`, by its source as written.
    func image(at point: CGPoint, in view: UITextView) -> String? {
        fragment(at: point, in: view).flatMap { $0.fragment.imageSource(at: $0.point) }
    }

    /// A stacked link card's appearance or open button under `point`,
    /// and where it draws in the text view.
    func cardButton(at point: CGPoint, in view: UITextView) -> (appearance: Bool, rect: CGRect, url: String)? {
        guard let hit = fragment(at: point, in: view), let card = hit.fragment.linkCard,
              let frame = hit.fragment.linkCardFrame, let buttons = card.buttons else { return nil }
        let origin = hit.fragment.layoutFragmentFrame.origin
        let shift = CGPoint(x: frame.minX, y: frame.minY)
        for (rect, appearance) in [(buttons.appearance, true), (buttons.open, false)] {
            let local = rect.offsetBy(dx: shift.x, dy: shift.y)
            if local.contains(hit.point) {
                return (appearance, local.offsetBy(dx: origin.x + view.textContainerInset.left, dy: origin.y + view.textContainerInset.top), card.url)
            }
        }
        return nil
    }

    /// The page of the link card drawn under `point`.
    func linkCard(at point: CGPoint, in view: UITextView) -> String? {
        fragment(at: point, in: view).flatMap { $0.fragment.linkCardURL(at: $0.point) }
    }

    /// Plays `id` in its preview card, from `seconds`; the same video seeks.
    func play(_ id: String, from seconds: Int, in view: UITextView) {
        Haptics.selection()
        if let player, player.id == id {
            player.seek(seconds)
            return
        }
        player?.stop()
        let made = InlinePlayer(id: id, start: seconds, in: view)
        made.locate = { [weak self, weak view] in
            guard let self, let view else { return nil }
            return self.playerRect(for: id, in: view)
        }
        made.reveal = { [weak self, weak view] in
            guard let self, let view, let rect = self.playerRect(for: id, in: view) else { return }
            view.scrollRectToVisible(rect.insetBy(dx: 0, dy: -80), animated: true)
        }
        made.stopped = { [weak self, weak made] in
            if let self, self.player === made { self.player = nil }
        }
        player = made
        made.follow()
    }

    /// The line holding `id`'s preview (`![](youtube…)`), checked where it was last.
    func previewLine(of id: String, in text: NSString) -> NSRange? {
        func isPreview(_ offset: Int) -> NSRange? {
            guard offset < text.length, let spot = LinkLooks.spot(in: text, at: offset), spot.look == .preview,
                  LinkIDs.youtube(spot.url) == id else { return nil }
            return text.lineRange(for: NSRange(location: offset, length: 0))
        }
        if let line = isPreview(playerLine) { return line }
        var search = NSRange(location: 0, length: text.length)
        while true {
            let found = text.range(of: id, options: [], range: search)
            guard found.location != NSNotFound else { return nil }
            if let line = isPreview(found.location) {
                playerLine = line.location
                return line
            }
            search = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
        }
    }

    /// Typing a saved moment's words updates its chip on the video's card.
    func refreshMoments(in view: UITextView) {
        let text = view.textStorage.string as NSString
        let at = view.selectedRange.location
        guard text.length > 0 else { return }
        let line = text.substring(with: text.lineRange(for: NSRange(location: min(at, text.length - 1), length: 0)))
        guard line.contains("youtu.be/"), let url = EditorSyntax.bareURL.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length))
            .map({ (line as NSString).substring(with: $0.range) }) ?? line.components(separatedBy: "(").dropFirst().first?.components(separatedBy: ")").first,
              let id = LinkIDs.youtube(url), let preview = previewLine(of: id, in: text) else { return }
        styler.restyleLines(view.textStorage, at: [preview.location])
    }

    /// Where `id`'s preview picture draws now, in the text view.
    private func playerRect(for id: String, in view: UITextView) -> CGRect? {
        guard let line = previewLine(of: id, in: view.textStorage.string as NSString),
              let layout = view.textLayoutManager,
              let location = layout.location(layout.documentRange.location, offsetBy: line.location),
              let fragment = layout.textLayoutFragment(for: location) as? MarkerFragment,
              let card = fragment.linkCard, let cardFrame = fragment.linkCardFrame, let picture = card.playerRect else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        return picture.offsetBy(dx: origin.x + cardFrame.minX + view.textContainerInset.left, dy: origin.y + cardFrame.minY + view.textContainerInset.top)
    }

    /// Writes the moment playing now under the video, as a line to name it:
    /// `- [7:05](https://youtu.be/ID?t=425) `. Not playing yet: it starts.
    func saveMoment(_ id: String, in view: UITextView) {
        guard let player, player.id == id else {
            play(id, from: 0, in: view)
            return
        }
        let text = view.textStorage.string as NSString
        guard let line = previewLine(of: id, in: text) else { return }
        let (at, prefix) = LinkLooks.momentInsertion(in: text, after: line, id: id)
        let added = prefix + LinkLooks.momentLine(id: id, seconds: player.seconds)
        view.edit(NSRange(location: at, length: 0), added)
        view.selectedRange = NSRange(location: at + (added as NSString).length, length: 0)
        if !view.isFirstResponder { view.becomeFirstResponder() }
        Haptics.notify(.success)
        textViewDidChange(view)
    }

    /// The drawn paragraph under `point`, and the point in its own coordinates.
    func fragment(at point: CGPoint, in view: UITextView) -> (fragment: MarkerFragment, point: CGPoint)? {
        guard let layout = view.textLayoutManager else { return nil }
        let inContainer = CGPoint(x: point.x - view.textContainerInset.left, y: point.y - view.textContainerInset.top)
        guard let fragment = layout.textLayoutFragment(for: inContainer) as? MarkerFragment else { return nil }
        let frame = fragment.layoutFragmentFrame
        return (fragment, CGPoint(x: inContainer.x - frame.minX, y: inContainer.y - frame.minY))
    }

    /// A web link opens in the browser; nothing else leaves the app this way.
    func openExternally(_ address: String) {
        guard let url = URL(string: address), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        flush()
        UIApplication.shared.open(url)
    }

    func openLightbox(_ source: String, from view: UITextView) {
        guard let image = images.fullImage(source) else { return }
        ImageLightbox.present(image, from: view)
    }

    func pickImage(from view: UITextView) {
        guard takesFiles() else { return }
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        var top = view.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(picker, animated: true)
    }

    /// Attach file: any files from Files, as Tauri's picker takes them.
    func pickFiles(from view: UITextView) {
        guard takesFiles() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        var top = view.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(picker, animated: true)
    }

    /// Puts the picker's own copies of the files in the vault and their
    /// embeds at the caret, which follows the note if a sync changes it
    /// meanwhile. A picture goes where pictures go; any other file is
    /// moved off the main thread, never read into memory.
    func attach(_ urls: [URL]) {
        let vault = vault
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let placed: [() -> Void] = urls.map { url in
                let name = url.lastPathComponent
                if ImageEmbed.extensions.contains(url.pathExtension.lowercased()), let data = try? Data(contentsOf: url) {
                    try? FileManager.default.removeItem(at: url)
                    return { self?.dropFile(data, named: name) }
                }
                let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard let saved = try? vault.moveAttachment(from: url) else { return { Haptics.notify(.error) } }
                return {
                    self?.warnIfLarge(name, bytes: bytes)
                    self?.embedAttachment(saved)
                }
            }
            // Together, so one undo takes them all back.
            DispatchQueue.main.async { placed.forEach { $0() } }
        }
    }

    /// The picked photo goes into the vault's attachments and its embed
    /// where the slash or the caret was.
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else {
            imageInsertAt = nil
            return
        }
        // A PNG (a screenshot) stays a PNG; photos (HEIC) become JPEG,
        // which every Kore surface and Obsidian can show.
        if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { [weak self] data, _ in
                guard let data else { return }
                DispatchQueue.main.async { self?.insertImage(data, extension: "png") }
            }
            return
        }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            guard let data = (object as? UIImage)?.jpegData(compressionQuality: 0.85) else { return }
            DispatchQueue.main.async { self?.insertImage(data, extension: "jpg") }
        }
    }

    private func insertImage(_ data: Data, extension ext: String) {
        guard let view = textView, let at = imageInsertAt else { return }
        imageInsertAt = nil
        view.selectedRange = NSRange(location: min(at, view.textStorage.length), length: 0)
        embedImage(data, extension: ext, in: view)
    }

    /// Paste as Tauri pastes: a picture is saved to the vault's
    /// attachments and embedded; a web address over selected words
    /// links them (`[words](url)`). Anything else pastes as text, so a
    /// lone address stays bare (and draws as a link card on its own line).
    ///
    /// Every word is written here, at once. UIKit's own paste can land a turn
    /// later, when the selection it was meant for has moved, and it notes an
    /// Undo step even when its delegate has refused it and written the words
    /// itself: undoing both cut into the note.
    func paste(in view: UITextView) -> Bool {
        if view.markedTextRange != nil {
            view.unmarkText()
            textViewDidChange(view)
        }
        // On a selected post, what is pasted goes on a line under it.
        let board = UIPasteboard.general
        if board.numberOfItems > 0, let post = selectedPost(in: view) { writeUnder(post, in: view) }
        if board.hasImages {
            if let png = board.data(forPasteboardType: UTType.png.identifier) {
                embedImage(png, extension: "png", in: view)
                return true
            }
            if let jpeg = board.image?.jpegData(compressionQuality: 0.85) {
                embedImage(jpeg, extension: "jpg", in: view)
                return true
            }
        }
        if let type = PastedFile.type(board.types), let provider = board.itemProviders.first {
            var name = provider.suggestedName ?? "Pasted file"
            if (name as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension { name += "." + ext }
            _ = provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { [weak self] data, _ in
                guard let data else { return }
                DispatchQueue.main.async { self?.dropFile(data, named: name) }
            }
            return true
        }
        let selection = view.selectedRange
        // An address pasted on an empty line takes its site's look (Settings, Links).
        if selection.length == 0, let address = board.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           address.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            let text = view.textStorage.string as NSString
            let line = caretLine(text, selection.location)
            if text.length == 0 || text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let spot = LinkSpot(url: address, title: nil, range: selection, look: .card, ownLine: true, marked: false)
                let markdown = LinkLooks.markdown(spot, as: LinkLooks.defaultLook(for: address), title: pageTitle(address))
                // A post's card brings the lines around it (XPostCard.landing).
                if XPostCard.head(address) != markdown,
                   let edit = BlockGaps.change(selection, typing: markdown, selection: selection, in: text) {
                    apply(edit, in: view)
                } else {
                    view.edit(selection, markdown)
                    view.selectedRange = NSRange(location: selection.location + (markdown as NSString).length, length: 0)
                }
                textViewDidChange(view)
                readPostCard(address, head: markdown, near: selection.location, in: view)
                return true
            }
            var item = line
            while item.length > 0, text.character(at: NSMaxRange(item) - 1) == 10 { item.length -= 1 }
            // In an empty bullet a post's card takes the bullet's place, as deep.
            if LinkLooks.defaultLook(for: address) == .preview, let head = XPostCard.head(address),
               let indent = XPostCard.indent(ofEmptyBullet: text.substring(with: item)), !isProtected(selection.location, in: view) {
                view.edit(item, indent + head)
                view.selectedRange = NSRange(location: item.location + ((indent + head) as NSString).length, length: 0)
                textViewDidChange(view)
                readPostCard(address, head: head, indent: indent, near: item.location, in: view)
                return true
            }
        }
        if selection.length > 0, let address = board.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           address.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            if let link = InlineFormat.pastedLink(address, over: selection, in: view.textStorage.string as NSString) {
                write(link.text, over: selection, in: view)
                return true
            }
        }
        let text = view.textStorage.string as NSString
        // In a code block everything pastes as plain text.
        if BlockModel.protectedRanges(text).fences.contains(where: { NSLocationInRange(selection.location, $0) && $0.location != text.lineRange(for: NSRange(location: selection.location, length: 0)).location }),
           let plain = board.string {
            view.edit(selection, plain)
            view.selectedRange = NSRange(location: selection.location + (plain as NSString).length, length: 0)
            textViewDidChange(view)
            return true
        }
        // Kore's own copy (or Obsidian's) brings its Markdown, which the
        // clean plain-text flavour beside it would lose; rich text from
        // Safari, Mail, Notes or Pages arrives as Markdown.
        let own = board.data(forPasteboardType: RichText.markdownType).flatMap { String(data: $0, encoding: .utf8) }
            .map { WholeLines(selection, in: text) == nil ? WholeLines.landing($0, at: selection.location, in: text) : $0 }
        let incoming = own ?? RichText.markdown(from: board)
        let start = BlockOps.pasteStart(selection, in: text)
        // Lines pasted into a list item stay in that item.
        if let lines = incoming ?? board.string, !isProtected(selection.location, in: view), let (range, listed) = listPaste(lines, at: selection, in: view) {
            view.edit(range, listed)
            view.selectedRange = NSRange(location: range.location + (listed as NSString).length, length: 0)
            renumber(around: range.location, in: view)
            styler.needsFullRestyle = true
            textViewDidChange(view)
            if own == nil { countPasted(from: start, in: view) }
            return true
        }
        guard let words = incoming ?? board.string ?? board.url?.absoluteString, !words.isEmpty else { return false }
        if incoming != nil {
            styler.needsFullRestyle = true
            Haptics.selection()
        }
        write(words, over: selection, in: view)
        // Kore's own copy goes back as it was.
        if own == nil { countPasted(from: start, in: view) }
        return true
    }

    /// Makes real items of the numbers written in what was pasted from
    /// `start` to the caret (`BlockOps.pastedNumbers`): a step of Undo of its
    /// own, which gives back the words as they came.
    private func countPasted(from start: Int, in view: UITextView) {
        guard let counted = BlockOps.pastedNumbers(from: start, to: view.selectedRange.location, in: view.textStorage.string as NSString) else { return }
        view.editorUndo?.seal()
        defer { view.editorUndo?.seal() }
        styler.needsFullRestyle = true
        view.edit(counted.edit.range, counted.edit.replacement, selecting: NSRange(location: counted.caret, length: 0))
        textViewDidChange(view)
        revealCaret(in: view)
    }

    /// Writes `words` over `range`, the caret after them: where the rules for
    /// keys and posts put them, else just there.
    private func write(_ words: String, over range: NSRange, in view: UITextView) {
        // A paste is a step of Undo by itself, not more of the word before it.
        view.editorUndo?.seal()
        defer { view.editorUndo?.seal() }
        if !takes(words, over: range, in: view) {
            view.edit(range, words, selecting: NSRange(location: range.location + (words as NSString).length, length: 0))
            textViewDidChange(view)
        }
        revealCaret(in: view)
    }

    /// Words dropped at `place` go in as pasted ones do.
    func drop(_ words: String, at place: Int) {
        guard let view = textView, !words.isEmpty else { return }
        let spot = NSRange(location: min(place, view.textStorage.length), length: 0)
        view.selectedRange = spot
        write(words, over: spot, in: view)
    }

    /// Several lines pasted on a list item (`TypingRules.pasteInItem`):
    /// what they replace and what goes there. Nil for any other paste.
    private func listPaste(_ pasted: String, at selection: NSRange, in view: UITextView) -> (NSRange, String)? {
        let text = view.textStorage.string as NSString
        let line = caretLine(text, selection.location)
        var lineText = line.length > 0 ? text.substring(with: line) : ""
        if lineText.hasSuffix("\n") { lineText.removeLast() }
        guard let paste = TypingRules.pasteInItem(pasted, line: lineText, caret: selection.location - line.location) else { return nil }
        return (paste.replacesItem ? NSRange(location: line.location, length: (lineText as NSString).length) : selection, paste.text)
    }

    /// The title of a link's page; a private note never asks the web for it.
    func pageTitle(_ url: String) -> String? {
        styler.previewsAllowed ? LinkPreviews.shared.preview(url)?.title : nil
    }

    /// An X post's first line just written (`XPostCard.head`): once the
    /// post is read, its whole card takes that line's place, as the
    /// share sheet's card does. Offline the line waits, the post's link, for
    /// the network; left before that, it waits with the share sheet's
    /// (`PendingSourceNotes`). In a private note it stays.
    func readPostCard(_ url: String, head: String, indent: String = "", near: Int, in view: UITextView) {
        // The card keeps the post's pictures in the vault: outside it the line stays a link.
        guard outside == nil, styler.previewsAllowed, XPostCard.head(url) == head, let note = XPostCard.note(url) else { return }
        let vault = vault, pending = pendingPosts, read = readPost, wait = waitForNetwork
        let item = PendingSourceNotes.Item(note: note, path: path, card: indent + head)
        PendingSourceNotes.held.insert(note.id)
        try? pending?.add(item)
        postReads.append(Task { @MainActor [weak self, weak view] in
            defer { PendingSourceNotes.held.remove(note.id) }
            let reading = await XPostCard.reading(note, keepingImagesIn: vault, read: read, wait: wait) {
                guard let text = view?.textStorage.string else { return false }
                return !NoteText.isPrivate(text) && XPostCard.place(of: indent + head, in: text as NSString, near: near) != nil
            }
            // Left before the post was read: the app writes the card into the file.
            guard !Task.isCancelled, reading != .refused else { return }
            pending?.remove(item)
            guard case .card(let card) = reading, let self, let view,
                  let at = XPostCard.place(of: indent + head, in: view.textStorage.string as NSString, near: near) else { return }
            // The page goes with a caret left on the line, as after any
            // paste; a reader who moved on stays where they are.
            let follows = view.isFirstResponder && view.selectedRange.location > at.location && view.selectedRange.location <= NSMaxRange(at)
            let page = view as? NoteTextView
            var shown = page?.place()
            let landed = XPostCard.landing(XPostCard.indented(card, by: indent), over: at, caret: view.selectedRange)
            self.styler.needsFullRestyle = true
            view.edit(at, landed.text)
            view.selectedRange = landed.caret
            self.textViewDidChange(view)
            if let top = shown?.offset, top >= NSMaxRange(at) { shown?.offset += (landed.text as NSString).length - at.length }
            if !follows {
                if let page, let shown { page.go(to: shown) }
                return
            }
            // The photos above the caret are laid out first, or it stops short.
            page?.revealCaret(afterResize: true)
            DispatchQueue.main.async { [weak page] in page?.revealCaret(afterResize: true) }
        })
    }

    /// Saves the picture as Kore names pasted files (`assets/pasted-<ms>.png`)
    /// and puts `![](path)` on a line of its own at the caret.
    func embedImage(_ data: Data, extension ext: String, in view: UITextView) {
        guard takesFiles() else { return }
        guard let path = try? vault.saveAsset(data, extension: ext) else {
            Haptics.notify(.error)
            return
        }
        warnIfLarge((path as NSString).lastPathComponent, bytes: data.count)
        let text = view.textStorage.string as NSString
        let at = view.selectedRange.location
        let before = at > 0 ? text.character(at: at - 1) : 10
        let after = at < text.length ? text.character(at: at) : 10
        let embed = "![](\(path.replacingOccurrences(of: " ", with: "%20")))"
        insert((before == 10 ? "" : "\n") + embed + (after == 10 ? "" : "\n"), caretAfter: nil, in: view)
        Haptics.notify(.success)
        textViewDidChange(view)
    }
}

extension NoteEditor.Coordinator: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        attach(urls)
    }
}

/// Words dragged in from another app are written by the editor, as pasted ones
/// are (`paste(in:)`): UIKit's own drop would put them where its rules don't.
extension NoteEditor.Coordinator: UITextDropDelegate {
    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, proposalForDrop drop: UITextDropRequest) -> UITextDropProposal {
        guard isOwnDrop(drop) else { return drop.suggestedProposal }
        let proposal = UITextDropProposal(operation: .copy)
        proposal.dropPerformer = .delegate
        return proposal
    }

    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, willPerformDrop drop: UITextDropRequest) {
        guard isOwnDrop(drop), let view = textView else { return }
        let place = view.offset(from: view.beginningOfDocument, to: drop.dropPosition)
        _ = drop.dropSession.loadObjects(ofClass: NSString.self) { [weak self] items in
            let words = items.compactMap { $0 as? NSString }.map { $0 as String }.joined(separator: "\n")
            DispatchQueue.main.async { self?.drop(words, at: place) }
        }
    }

    private func isOwnDrop(_ drop: UITextDropRequest) -> Bool {
        !drop.isSameView && drop.dropSession.canLoadObjects(ofClass: NSString.self)
    }
}
