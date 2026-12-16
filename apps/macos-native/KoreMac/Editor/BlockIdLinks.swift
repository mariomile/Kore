import AppKit

/// Links to a line or a heading (block-id-plugin, copy-block-link.ts): a
/// followed `[[Note#^id]]` or `[[Note#Heading]]` lands on its line and
/// flashes it; "Copy link to line" gives a line an Obsidian `^id` when it
/// has none and copies `[[Note#^id]]`. The styler hides the id; the caret
/// steps around it, so typing at the end of the line never moves it.
extension EditorSession {
    /// Scrolls to the line `fragment` names and flashes it; a beep when the
    /// note has no such line.
    func land(on fragment: String) {
        guard let view = textView, let offset = BlockIds.offset(of: fragment, in: view.string) else { NSSound.beep(); return }
        reveal(offset)
        flashLine(at: offset)
    }

    /// The line at `offset` washes in the accent's soft tone, then fades.
    private func flashLine(at offset: Int) {
        guard let view = textView else { return }
        let line = (view.string as NSString).lineRange(for: NSRange(location: offset, length: 0))
        guard let rect = view.firstRectForLine(line) else { return }
        let flash = NSView(frame: rect.insetBy(dx: -MacTokens.space2, dy: -2))
        flash.wantsLayer = true
        flash.layer?.cornerRadius = MacTokens.radiusMd
        flash.layer?.backgroundColor = MacTokens.ns(.accentSoft).cgColor
        // Over the text (a subview draws above it), so a light wash.
        flash.alphaValue = 0.55
        view.addSubview(flash)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 1.2
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            flash.animator().alphaValue = 0
        }, completionHandler: { flash.removeFromSuperview() })
    }

    /// A caret landing inside a hidden `^id` stops at the line's visible end;
    /// a step right from there goes on to the next line.
    func stepAroundId(from old: NSRange, to new: NSRange) -> NSRange {
        guard !idStepOff, new.length == 0, let view = textView,
              let tail = styler.hiddenIdTail(at: new.location, in: view.string as NSString),
              new.location > tail.location, new.location <= NSMaxRange(tail) else { return new }
        let text = view.string as NSString
        if old.length == 0, old.location == tail.location, new.location == tail.location + 1 {
            let next = NSMaxRange(text.lineRange(for: NSRange(location: tail.location, length: 0)))
            return NSRange(location: next > NSMaxRange(tail) ? next : tail.location, length: 0)
        }
        return NSRange(location: tail.location, length: 0)
    }

    /// Gives the line at `line` an id when it has none (only that line
    /// changes, one undo step) and copies `[[Note#^id]]`.
    func copyLinkToLine(_ line: NSRange) {
        guard let view = textView, let storage = view.textStorage else { return }
        let text = storage.string as NSString
        var content = text.substring(with: line)
        if content.hasSuffix("\n") { content.removeLast() }
        let ensured = BlockIds.ensured(content)
        if let append = ensured.append {
            let end = NSRange(location: line.location + (content as NSString).length, length: 0)
            guard view.shouldChangeText(in: end, replacementString: append) else { return }
            idStepOff = true
            storage.replaceCharacters(in: end, with: append)
            view.didChangeText()
            idStepOff = false
        }
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("[[\(stem)#^\(ensured.id)]]", forType: .string)
        flashLine(at: line.location)
    }
}
