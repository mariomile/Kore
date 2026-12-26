import AppKit

/// What an empty note asks ("What’s on your mind?"), drawn where its first
/// words will stand: at the column's edge, or after the bullet an empty note
/// opens with (Settings > Writing). Never part of the text.
extension MacNoteTextView {
    /// Nothing written yet (`NoteText.asksPrompt`), on a page with a prompt.
    var asksPrompt: Bool {
        guard !prompt.isEmpty, let storage = textStorage else { return false }
        return NoteText.asksPrompt(storage.mutableString)
    }

    /// The words came, went or moved: draw their place again.
    func refreshPrompt() {
        let shown = asksPrompt
        if shown || promptShown { needsDisplay = true }
        promptShown = shown
    }

    func drawPrompt() {
        guard asksPrompt else { return }
        var attributes = promptAttributes()
        guard let font = attributes[.font] as? NSFont, let start = promptBaseline(font) else { return }
        attributes[.foregroundColor] = MacTokens.ns(.textSecondary)
        attributes[.paragraphStyle] = nil
        // Without line-fragment options, the point is the baseline's start.
        NSAttributedString(string: prompt, attributes: attributes)
            .draw(with: NSRect(origin: start, size: .zero), options: [], context: nil)
    }

    /// Where the first typed letter's baseline will start, from the laid-out
    /// last line (TextKit's extra one after a return, or in an empty text).
    private func promptBaseline(_ font: NSFont) -> NSPoint? {
        guard let manager = textLayoutManager else { return nil }
        let origin = textContainerOrigin
        var point = NSPoint(x: origin.x, y: origin.y + font.ascender)
        // An empty text has nothing to walk back over.
        let empty = manager.documentRange.isEmpty
        manager.enumerateTextLayoutFragments(from: empty ? manager.documentRange.location : manager.documentRange.endLocation,
                                             options: empty ? [.ensuresLayout, .ensuresExtraLineFragment] : [.reverse, .ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            guard let line = fragment.textLineFragments.last else { return false }
            let frame = fragment.layoutFragmentFrame
            let end = line.locationForCharacter(at: NSMaxRange(line.characterRange))
            point = NSPoint(x: origin.x + frame.minX + line.typographicBounds.minX + end.x,
                            y: origin.y + frame.minY + line.typographicBounds.minY + line.glyphOrigin.y)
            return false
        }
        return point
    }
}
