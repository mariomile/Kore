import AppKit

/// A place in a note that something outside it leads to.
enum NoteSpot {
    /// A link's `#Heading` or `#^id`.
    case fragment(String)
    /// A line, by where it opens in the note's text: a backlink's quote.
    case offset(Int)
}

/// Links to a line or a heading (block-id-plugin, copy-block-link.ts): a
/// followed `[[Note#^id]]` or `[[Note#Heading]]` lands on its line and
/// flashes it; "Copy link to line" gives a line an Obsidian `^id` when it
/// has none and copies `[[Note#^id]]`. The styler hides the id; the caret
/// steps around it, so typing at the end of the line never moves it.
extension EditorSession {
    /// Scrolls to the line at `spot` and flashes it; a beep when the note has
    /// no such line.
    func land(on spot: NoteSpot) {
        guard let view = textView else { return }
        let offset: Int? = switch spot {
        case .fragment(let fragment): BlockIds.offset(of: fragment, in: view.string)
        // The note may be shorter than when it was quoted.
        case .offset(let offset): min(max(0, offset), (view.string as NSString).length)
        }
        guard let offset else { NSSound.beep(); return }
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
        guard !caretRulesOff, new.length == 0, let view = textView,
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
    /// changes, one undo step) and copies `[[Note#^id]]` (BlockOps.linkToLine).
    func copyLinkToLine(_ line: NSRange) {
        guard let view = textView, let storage = view.textStorage else { return }
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let link = BlockOps.linkToLine(line, note: stem, in: storage.string as NSString, fences: styler.fences) else { NSSound.beep(); return }
        if let append = link.append {
            let end = NSRange(location: append.at, length: 0)
            guard view.shouldChangeText(in: end, replacementString: append.text) else { return }
            withoutCaretRules {
                storage.replaceCharacters(in: end, with: append.text)
                view.didChangeText()
            }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.link, forType: .string)
        flashLine(at: line.location)
    }
}
