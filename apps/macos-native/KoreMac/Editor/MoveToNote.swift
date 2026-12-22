import AppKit
import SwiftUI

/// Move to note… (move-branch-picker, move-branch.ts): the grip's block,
/// or a heading with its section, goes to the end of a note picked from a
/// search; links to its `^id`s follow it there. One undo step takes it back
/// out of that note as well.
extension EditorSession {
    /// The picker under the grip; the pick moves the branch at `line`.
    func pickNoteToMove(_ line: NSRange, from grip: BlockGrip) {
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
        popover.show(relativeTo: grip.frame, of: view, preferredEdge: .maxY)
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
        let piece = text.substring(with: branch)
        guard let landing = try? vault.appendBlock(piece, to: note.path, seed: nil) else { NSSound.beep(); return }
        changedOnDisk(note.path)
        let gone = BlockOps.removal(of: branch, in: text)
        view.undoManager?.beginUndoGrouping()
        if view.shouldChangeText(in: gone, replacementString: "") {
            storage.replaceCharacters(in: gone, with: "")
            view.didChangeText()
        }
        registerMoveUndo(landing, in: note.path)
        view.undoManager?.endUndoGrouping()
        view.setSelectedRange(NSRange(location: min(gone.location, storage.length), length: 0))
        flush()
        followIds(in: piece, to: note.path)
    }

    /// Undo takes the piece back out of the other note; redo adds it again.
    private func registerMoveUndo(_ landing: Vault.BlockLanding, in other: String, added: Bool = true) {
        guard let undo = textView?.undoManager else { return }
        undo.registerUndo(withTarget: self) { session in
            let next: Vault.BlockLanding?
            if added {
                next = (try? session.vault.removeBlock(landing, from: other)) == true ? landing : nil
            } else {
                next = try? session.vault.appendBlock(landing.piece, to: other, seed: nil)
            }
            guard let next else { return }
            session.changedOnDisk(other)
            session.registerMoveUndo(next, in: other, added: !added)
        }
    }

    private func changedOnDisk(_ path: String) {
        MainActor.assumeIsolated { MacSession.current?.store?.noteChangedOnDisk(path) }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
    }

    /// `[[This#^id]]` anywhere in the vault becomes `[[Other#^id]]` for each
    /// id the moved lines carry; the files are read off the main thread.
    private func followIds(in piece: String, to other: String) {
        let ids = piece.components(separatedBy: "\n").compactMap(BlockIds.id(of:))
        guard !ids.isEmpty else { return }
        let stem = { (path: String) in ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
        let from = stem(path), to = stem(other), vault = vault
        let paths = MainActor.assumeIsolated { MacSession.current?.store?.notes.map(\.path) ?? [] }
        Task.detached(priority: .utility) {
            var changed: [String] = []
            for note in paths {
                guard let text = try? vault.read(note), text.contains("[[\(from)#^") else { continue }
                var next = text
                for id in ids { next = next.replacingOccurrences(of: "[[\(from)#^\(id)", with: "[[\(to)#^\(id)") }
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
