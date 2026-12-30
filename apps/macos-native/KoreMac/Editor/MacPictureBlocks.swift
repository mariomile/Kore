import AppKit

/// Pictures as solid blocks in the Mac editor (Tauri's image nodes): the
/// selection steps over a picture or takes it whole (the shared ImageAtoms
/// rules), a click selects it, Return or a double click opens it large,
/// words typed beside it start their own line. MacImageFragment draws them.
extension MacNoteTextView {
    /// Pictures are drawn (Settings > Writing > Markdown syntax is not Show).
    var picturesAreBlocks: Bool { MacAppearance.marks != .show && !hasMarkedText() }

    func updateSelectedPicture() {
        guard let storage = textStorage else { return }
        defer { placePictureHandle() }
        let now = picturesAreBlocks ? ImageAtoms.selected(selectedRange(), in: storage.string as NSString)?.range : nil
        guard now != selectedPicture else { return }
        let old = selectedPicture
        selectedPicture = now
        for range in [old, now].compactMap({ $0 }) where NSMaxRange(range) <= storage.length { redrawLine(of: range) }
        // AppKit told of the new selection before the picture was known.
        if (old == nil) != (now == nil) { showBlockSelection(cardedBlocks) }
    }

    /// Lays out and draws again the line holding `range`.
    func redrawLine(of range: NSRange) {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return }
        manager.invalidateLayout(for: textRange)
        needsDisplay = true
    }

    /// The picture drawn under `point`: its embed and its name as written.
    func picture(at point: NSPoint) -> (range: NSRange, source: String)? {
        guard picturesAreBlocks, let manager = textLayoutManager else { return nil }
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let under = self.fragment(at: local) else { return nil }
        var hit: (range: NSRange, source: String)?
        // The stack sits in its line's room above the text; a picture taller
        // than its spacing could reach the line before: look at the next too.
        var looked = 0
        manager.enumerateTextLayoutFragments(from: under.rangeInElement.location, options: []) { fragment in
            looked += 1
            if let image = fragment as? MacImageFragment, let embed = image.embed, embed.stacked, let start = image.paragraphStart {
                let origin = image.layoutFragmentFrame.origin
                for (picture, box) in zip(embed.pictures, image.boxes) where box.offsetBy(dx: origin.x, dy: origin.y).contains(local) {
                    hit = (NSRange(location: start + picture.offset, length: picture.length), picture.source)
                }
            }
            return hit == nil && looked < 2
        }
        return hit
    }

    /// Return on a selected picture opens it large.
    func openSelectedPicture() -> Bool {
        guard let storage = textStorage, picturesAreBlocks,
              let atom = ImageAtoms.selected(selectedRange(), in: storage.string as NSString) else { return false }
        onOpenPicture?(atom.source)
        return true
    }

    /// Typing at the end of a picture line, or with a picture selected,
    /// starts a new line under the pictures: they stay a line of their own.
    /// True when it typed.
    func typeBesidePictures(_ typed: String, replacementRange: NSRange) -> Bool {
        guard !typed.hasPrefix("\n"), picturesAreBlocks, let storage = textStorage else { return false }
        let text = storage.string as NSString
        var sel = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        if ImageAtoms.selected(sel, in: text) != nil {
            sel = NSRange(location: NSMaxRange(ImageAtoms.content(of: text.paragraphRange(for: sel), in: text)), length: 0)
        }
        guard sel.length == 0, let prefix = ImageAtoms.typingPrefix(at: sel.location, in: text) else { return false }
        insertTextIgnoringPictures(prefix + typed, replacementRange: sel)
        return true
    }

    /// Each picture laid out on screen, named for VoiceOver and UI tests:
    /// it is drawn, so the text view alone would read its Markdown.
    func drawnPictures() -> [NSAccessibilityElement] {
        guard let manager = textLayoutManager, let window else { return [] }
        var found: [NSAccessibilityElement] = []
        manager.enumerateTextLayoutFragments(from: manager.textViewportLayoutController.viewportRange?.location, options: []) { fragment in
            guard let viewport = manager.textViewportLayoutController.viewportRange,
                  fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            guard let image = fragment as? MacImageFragment, let embed = image.embed, embed.stacked, let start = image.paragraphStart else { return true }
            for (picture, box) in zip(embed.pictures, image.boxes) {
                let rect = box.offsetBy(dx: image.layoutFragmentFrame.minX + textContainerOrigin.x, dy: image.layoutFragmentFrame.minY + textContainerOrigin.y)
                let element = self.pictureElements.next { NSAccessibilityElement() }
                element.setAccessibilityRole(.image)
                element.setAccessibilityLabel("Picture " + ((picture.source.removingPercentEncoding ?? picture.source) as NSString).lastPathComponent)
                let selected = selectedPicture == NSRange(location: start + picture.offset, length: picture.length)
                element.setAccessibilityValue(selected ? "selected" : "")
                element.setAccessibilitySelected(selected)
                element.setAccessibilityFrame(window.convertToScreen(convert(rect, to: nil)))
                element.setAccessibilityParent(self)
                element.setAccessibilityIdentifier("editor.picture")
                found.append(element)
            }
            return true
        }
        return found
    }
}
