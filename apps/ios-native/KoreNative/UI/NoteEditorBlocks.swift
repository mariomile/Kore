import UIKit

/// Block selection: what the selected blocks can do, and moving them to another note.
extension NoteEditor.Coordinator: BlockEditing {
    func blockRange(at location: Int) -> NSRange { blockRanges(at: [location])[0] }

    func blockRanges(at locations: [Int]) -> [NSRange] {
        guard let view = textView else { return locations.map { NSRange(location: $0, length: 0) } }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return locations.map { _ in NSRange(location: 0, length: 0) } }
        let fences = self.fences, walks = LazyWalks()
        return locations.map { BlockModel.block(at: text.lineRange(for: NSRange(location: min($0, text.length - 1), length: 0)), in: text, fences: fences, walks: walks) }
    }

    var fences: [NSRange] {
        guard let text = textView.map({ $0.textStorage.string as NSString }) else { return [] }
        return styler.fences(in: text) ?? BlockModel.fences(in: text)
    }

    func wholeBlock(at location: Int) -> NSRange? {
        guard let text = textView.map({ $0.textStorage.string as NSString }), text.length > 0 else { return nil }
        return BlockModel.whole(at: text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0)), in: text, fences: styler.fences(in: text))
    }

    func blocks(reachedBy words: NSRange) -> [NSRange]? {
        guard let text = textView.map({ $0.textStorage.string as NSString }), words.length > 0, NSMaxRange(words) <= text.length else { return nil }
        return BlockModel.reached(by: words, in: text, page: styler.zoom, fences: styler.fences(in: text)) { styler.isAside($0, in: text) }
    }

    func canMoveBlock(at location: Int, up: Bool) -> Bool {
        guard let view = textView else { return false }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return false }
        return BlockOps.canMove(at: min(location, text.length - 1), up: up, in: text, fences: styler.fences(in: text))
    }

    func runOnBlock(_ action: FormatBar.Action, at location: Int) -> Int {
        guard let view = textView else { return location }
        return freely {
            view.selectedRange = NSRange(location: location, length: 0)
            apply(action)
            let text = view.textStorage.string as NSString
            let caret = view.selectedRange.location
            // The block moved is a post, and the caret can't stay in it.
            if view.isFirstResponder, let post = PostBlock.at(caret, in: text) { view.selectedRange = post.range }
            return text.lineRange(for: NSRange(location: min(caret, max(0, text.length - 1)), length: 0)).location
        }
    }

    func makePage(at location: Int) {
        guard let view = textView else { return }
        togglePage(in: view, at: location)
        blocksEdited()
    }

    func blocksEdited() {
        web?.textChanged()
        guard let view = textView else { return }
        styler.needsFullRestyle = true
        textViewDidChange(view)
        refreshOutline()
    }

    func notes(matching query: String) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return tools.titled(q, limit: 60).filter { $0.path != path }
    }

    func hideCaretLine() {
        guard let view = textView, let old = styler.caret else { return }
        styler.caret = nil
        styler.restyleLines(view.textStorage, at: [old])
    }

    func copyLink(at location: Int) -> Bool {
        guard let view = textView else { return false }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return false }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let link = BlockOps.linkToLine(line, note: stem, in: text, fences: styler.fences(in: text)) else { return false }
        if let append = link.append {
            view.edit(NSRange(location: append.at, length: 0), append.text)
            blocksEdited()
        }
        UIPasteboard.general.string = link.link
        return true
    }

    func moveBranch(_ range: NSRange, to note: NoteSummary) { moveBranches([range], to: note) }

    /// Cuts the branches here (in text order, not overlapping) and adds them,
    /// in that order, to the end of `note`; links to their block ids follow
    /// them to the new note, in this note (`[[#^id]]`), in the moved text and
    /// in every note that links here (move-branch.ts).
    func moveBranches(_ ranges: [NSRange], to note: NoteSummary) {
        guard let view = textView, !ranges.isEmpty else { return }
        let text = view.textStorage.string as NSString
        let pieces = ranges.map { range -> String in
            let piece = text.substring(with: range)
            return piece.hasSuffix("\n") ? piece : piece + "\n"
        }.joined()
        let ids = pieces.components(separatedBy: "\n").compactMap(BlockIds.id(of:))
        let links = BlockMoveLinks.moved(ids, from: path, to: note.path, in: tools, waiting: false)
        let moved = links.landing(pieces)
        do {
            let target = try tools.read(note.path)
            let kept = links.receiving(target)
            let joined = kept.isEmpty || kept.hasSuffix("\n") ? kept + moved : kept + "\n" + moved
            _ = try tools.save(joined, to: note.path, base: target)
        } catch {
            Haptics.notify(.error)
            return
        }
        for range in BlockOps.removals(of: ranges, in: text).reversed() { view.edit(range, "") }
        for edit in links.leaving(view.textStorage.string) { view.edit(edit.range, edit.name) }
        blocksEdited()
        flush()
        Haptics.notify(.success)
        guard !ids.isEmpty else { return }
        let tools = self.tools, path = self.path
        Task.detached(priority: .userInitiated) {
            for other in tools.linkSources(of: path) where other != path {
                guard let text = try? tools.read(other) else { continue }
                let next = links.rewrite(text)
                if next != text { _ = try? tools.save(next, to: other, base: text) }
            }
        }
    }
}
