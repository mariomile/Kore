import AppKit
import SwiftUI

/// Move to note… (move-branch-picker, move-branch.ts): the grip's block,
/// or a heading with its section, goes to the end of a note picked from a
/// search; links to its `^id`s follow it there. One undo step takes it back
/// out of that note as well.
extension EditorSession {
    /// ⇧⌘M: the picker under the caret's line, for its block, section or item.
    func pickNoteToMove() {
        guard let view = textView, view.isEditable else { return }
        let text = view.string as NSString
        let line = PageBlocks.ownLine(at: view.selectedRange().location, in: text)
        guard styler.gripBlock(at: line, in: text) != nil, styler.zoom?.location != line.location,
              let row = view.firstLineFrame(line) else { NSSound.beep(); return }
        pickNoteToMove(line, at: row)
    }

    /// The picker under `anchor`; the pick moves the branch at `line`.
    func pickNoteToMove(_ line: NSRange, at anchor: NSRect) {
        guard let view = textView else { return }
        let here = path
        let notes = MainActor.assumeIsolated { (MacSession.current?.store?.notes ?? []).filter { $0.path != here } }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: LinkPicker(selected: "", notes: notes, prompt: "Move to note…", webLinks: false) { [weak self, weak popover] target in
            popover?.close()
            guard let self, case .note(let note) = target else { return }
            self.move(line, to: note)
        })
        popover.show(relativeTo: anchor, of: view, preferredEdge: .maxY)
    }

    /// The blocks at `line` go together, a title with its section.
    private func move(_ line: NSRange, to note: NoteSummary) {
        guard let view = textView else { return }
        let text = view.string as NSString
        let branches = blocks(at: line.location).map { block in
            let line = BlockModel.line(at: block.location, in: text)
            return NoteLine(line, in: text).isTitle ? BlockModel.branch(at: line, in: text) : block
        }
        guard let first = branches.first else { NSSound.beep(); return }
        let whole = branches.reduce(first, NSUnionRange)
        guard editStaysInZoom(whole), carry(whole, to: note.path) else { NSSound.beep(); return }
    }

    /// A block let go on a day of a calendar (MacDayDrop): it goes to the end of
    /// that day's note, made if there is none, and a due task comes due then.
    func drop(_ block: NSRange, on day: Date, copying: Bool) {
        guard let view = textView else { return }
        let words = DayMove.words(of: (view.string as NSString).substring(with: block))
        let target = tools.naming.daily.path(for: day)
        let seed = NoteTemplates.seed(forPath: target, dailyDate: day, vault: tools)
        let session = MainActor.assumeIsolated { MacSession.current }
        guard carry(block, to: target, seed: seed, copying: copying, shaped: { DayMove.block($0, for: day) }) else {
            MainActor.assumeIsolated { session?.notify("Couldn\u{2019}t move the block to that day.", failed: true) }
            return
        }
        let name = "\(copying ? "Copy" : "Move") to \(DayMove.name(of: day))"
        view.undoManager?.setActionName(name)
        MainActor.assumeIsolated {
            session?.notify("\(copying ? "Copied" : "Moved") to \(DayMove.name(of: day)): \(words)") { [weak view, weak session] in
                // Only while it is the last thing done: anything typed since comes first on ⌘Z.
                guard let undo = view?.undoManager, undo.canUndo, undo.undoActionName == name else {
                    session?.notify("This can\u{2019}t be undone any more.", failed: true)
                    return
                }
                undo.undo()
            }
        }
    }

    /// Takes `block` to the end of the note at `target` (`seed`: what that
    /// note starts with when there is none; `shaped`: the block as it reads
    /// there), one undo step. False, and nothing changes, when it couldn't be
    /// written.
    private func carry(_ block: NSRange, to target: String, seed: String? = nil, copying: Bool = false,
                       shaped: (String) -> String = { $0 }) -> Bool {
        guard let view = textView, let storage = view.textStorage else { return false }
        let text = storage.string as NSString
        let words = text.substring(with: block)
        let links = BlockMoveLinks.moved(copying ? [] : Self.blockIds(in: words), from: path, to: target, in: tools, waiting: false)
        let there = try? tools.read(target)
        let piece = BlockOps.landing(shaped(links.landing(words)), after: there ?? seed ?? "")
        // The target's own links to the moving lines become same-note ones first.
        if let there {
            let kept = links.receiving(there)
            if kept != there { _ = try? tools.save(kept, to: target, base: there) }
        }
        guard let landing = try? tools.appendBlock(piece, to: target, seed: seed) else { return false }
        changedOnDisk(target)
        view.undoManager?.beginUndoGrouping()
        if !copying {
            let place = takeOut(block)
            retargetOwnLinks(links)
            view.setSelectedRange(NSRange(location: min(place, storage.length), length: 0))
        }
        registerMoveUndo(landing, in: target)
        view.undoManager?.endUndoGrouping()
        flush()
        follow(links)
        return true
    }

    /// Undo takes the piece back out of the other note, only where it is
    /// sure to be the copy that landed; redo adds it again. When it can't
    /// be told apart (edited there, gone, or pasted a second time) the
    /// other note keeps it, the move says so, and no redo is offered.
    private func registerMoveUndo(_ landing: Vault.BlockLanding, in other: String, added: Bool = true) {
        guard let undo = textView?.undoManager else { return }
        undo.registerUndo(withTarget: self) { session in
            let next: Vault.BlockLanding?
            if added {
                next = (try? session.tools.removeBlock(landing, from: other)) == true ? landing : nil
            } else {
                next = try? session.tools.appendBlock(landing.piece, to: other, seed: nil)
            }
            guard let next else {
                let name = ((other as NSString).lastPathComponent as NSString).deletingPathExtension
                MainActor.assumeIsolated {
                    MacSession.current?.notify(added ? "The moved lines changed in \u{201C}\(name)\u{201D}, so they stay there too." : "Couldn\u{2019}t move the lines to \u{201C}\(name)\u{201D} again.", failed: true)
                }
                return
            }
            // Once this step is whole: the other note's editor, when one is
            // open in the window, empties the undo they share as it reloads.
            DispatchQueue.main.async { session.changedOnDisk(other) }
            session.registerMoveUndo(next, in: other, added: !added)
        }
    }

    private func changedOnDisk(_ path: String) {
        MainActor.assumeIsolated { MacSession.current?.store?.noteChangedOnDisk(path) }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
    }

    /// This note's own links to lines that moved out (`[[#^id]]`) name the
    /// note they went to, as part of the caller's undo step.
    func retargetOwnLinks(_ links: BlockMoveLinks) {
        guard let view = textView, let storage = view.textStorage else { return }
        for edit in links.leaving(storage.string) where view.shouldChangeText(in: edit.range, replacementString: edit.name) {
            storage.replaceCharacters(in: edit.range, with: edit.name)
            view.didChangeText()
        }
    }

    /// `[[This#^id]]` in every other note that links here becomes
    /// `[[Other#^id]]` for each id the moved lines carry (BlockMoveLinks);
    /// the files are read off the main thread.
    func follow(_ links: BlockMoveLinks) {
        guard !links.ids.isEmpty else { return }
        let source = path, vault = tools
        Task.detached(priority: .utility) {
            var changed: [String] = []
            for note in vault.linkSources(of: source) where note != source {
                guard let text = try? vault.read(note) else { continue }
                let next = links.rewrite(text)
                if next != text, (try? vault.save(next, to: note, base: text)) != nil { changed.append(note) }
            }
            await MainActor.run {
                for note in changed {
                    MacSession.current?.store?.noteChangedOnDisk(note)
                    NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: note)
                }
            }
        }
    }
}
