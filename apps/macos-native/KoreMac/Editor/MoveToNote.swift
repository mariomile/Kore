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

    private func move(_ line: NSRange, to note: NoteSummary) {
        guard let view = textView, let storage = view.textStorage else { return }
        let text = storage.string as NSString
        guard NSMaxRange(line) <= text.length else { return }
        let head = text.substring(with: line)
        let branch = head.range(of: #"^#{1,6} "#, options: .regularExpression) != nil
            ? BlockModel.branch(at: line, in: text)
            : styler.gripBlock(at: line, in: text) ?? BlockModel.block(at: line, in: text)
        guard editStaysInZoom(branch) else { NSSound.beep(); return }
        let ids = Self.blockIds(in: text.substring(with: branch))
        let links = BlockMoveLinks.moved(ids, from: path, to: note.path, in: vault, waiting: false)
        let target = try? vault.read(note.path)
        let piece = BlockOps.landing(links.landing(text.substring(with: branch)), after: target ?? "")
        // The target's own links to the moving lines become same-note ones first.
        if let target {
            let kept = links.receiving(target)
            if kept != target { _ = try? vault.save(kept, to: note.path, base: target) }
        }
        guard let landing = try? vault.appendBlock(piece, to: note.path, seed: nil) else { NSSound.beep(); return }
        changedOnDisk(note.path)
        let gone = BlockOps.removal(of: branch, in: text)
        view.undoManager?.beginUndoGrouping()
        if view.shouldChangeText(in: gone, replacementString: "") {
            storage.replaceCharacters(in: gone, with: "")
            view.didChangeText()
        }
        retargetOwnLinks(links)
        registerMoveUndo(landing, in: note.path)
        view.undoManager?.endUndoGrouping()
        view.setSelectedRange(NSRange(location: BlockGaps.caret(afterRemovalAt: gone.location, in: storage.string as NSString), length: 0))
        flush()
        follow(links)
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
                next = (try? session.vault.removeBlock(landing, from: other)) == true ? landing : nil
            } else {
                next = try? session.vault.appendBlock(landing.piece, to: other, seed: nil)
            }
            guard let next else {
                let name = ((other as NSString).lastPathComponent as NSString).deletingPathExtension
                MainActor.assumeIsolated {
                    MacSession.current?.notify(added ? "The moved lines changed in \u{201C}\(name)\u{201D}, so they stay there too." : "Couldn\u{2019}t move the lines to \u{201C}\(name)\u{201D} again.", failed: true)
                }
                return
            }
            session.changedOnDisk(other)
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
        let source = path, vault = vault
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
