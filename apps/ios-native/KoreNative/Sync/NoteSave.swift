import Foundation

extension Vault {
    /// What saving the editor's text did.
    enum EditOutcome: Sendable, Equatable {
        case saved
        /// Another writer changed other lines: both landed, this text.
        case merged(String)
        /// Another writer changed the same lines: this side is saved, theirs
        /// waits for the person to pick (the note's conflict prompt).
        case clash(theirs: String)
    }

    /// The note editor's save, as Kore's note session saves: when the file
    /// is no longer `base` (sync, the Mac, an agent got there first), edits
    /// on separate lines merge; the same lines changed two ways keep this
    /// text on disk and hand theirs back. Never a copy file (Kore #568).
    func saveEdit(_ text: String, to path: String, base: String) throws -> EditOutcome {
        // Another app may hold a file outside the vault: that wait is this
        // file's own, never every note's.
        if outside != nil {
            var outcome = EditOutcome.saved
            try change(path) { onDisk in
                let joined = Self.joining(text, base: base, onDisk: onDisk)
                outcome = joined.outcome
                return joined.text
            }
            return outcome
        }
        Self.writing.lock()
        defer { Self.writing.unlock() }
        let onDisk = try? read(path)
        let joined = Self.joining(text, base: base, onDisk: onDisk)
        _ = try save(joined.text, to: path, base: joined.outcome == .saved ? base : onDisk ?? base)
        return joined.outcome
    }

    /// What the file says once the editor's text meets what is on disk.
    private static func joining(_ text: String, base: String, onDisk: String?) -> (text: String, outcome: EditOutcome) {
        guard let onDisk, onDisk != base, onDisk != text else { return (text, .saved) }
        if NoteMerge.clashes(base: base, ours: text, theirs: onDisk) { return (text, .clash(theirs: onDisk)) }
        let merged = NoteMerge.merge(base: base, ours: text, theirs: onDisk, newer: .ours)
            ?? NoteMerge.keepBoth(base: base, ours: text, theirs: onDisk, newer: .ours)
        return (merged, .merged(merged))
    }

    /// Changes a note no editor can take the change for, in its line endings.
    /// Never between an editor's read and its write: whichever comes second
    /// starts from what the first one wrote. A `change` that throws writes nothing.
    func rewrite(_ path: String, _ change: (String) throws -> String) throws {
        Self.writing.lock()
        defer { Self.writing.unlock() }
        let text = try read(path), crlf = text.contains("\r\n")
        let changed = try change(crlf ? text.replacingOccurrences(of: "\r\n", with: "\n") : text)
        let next = crlf ? changed.replacingOccurrences(of: "\n", with: "\r\n") : changed
        if next != text { _ = try save(next, to: path, base: text) }
    }

    /// Held from a note's read to its write, by the editors and `rewrite`.
    private static let writing = NSLock()
}

/// One editor's saves of one note, run in the order they were queued. Each
/// starts from the text the one before it was writing; when that write
/// failed the file still holds older text, and a merge from text that never
/// landed would read its lines as removed on disk and drop them. So a save
/// whose base never landed starts from what the file kept instead, however
/// many writes failed in a row.
///
/// A save under way while another device moves its note finds no file, and
/// makes it again so its words are on disk. The save that follows the note to
/// its new path takes them there, and that copy goes to the vault's trash.
final class NoteSaveChain: @unchecked Sendable {
    /// The texts no write landed since the last that did, and what the file kept.
    private var lost: (texts: Set<String>, kept: String)?
    /// The file a save made again: the text the note had before it, and what it holds.
    private var remade: (path: String, base: String, text: String)?
    /// The copy `save` cleared since the caller last asked.
    private var cleared: String?
    /// Held for the three above only, never while a file is written: the
    /// main thread asks for them as the next save runs.
    private let lock = NSLock()
    /// One save at a time, so only the one running changes the three above.
    private let saving = NSLock()

    /// Whether the last save to find its note gone made the file again.
    var hasRemade: Bool {
        lock.lock()
        defer { lock.unlock() }
        return remade != nil
    }

    /// The path of the copy that went once its words were at the note's new
    /// path, told once.
    func takeCleared() -> String? {
        lock.lock()
        defer { cleared = nil; lock.unlock() }
        return cleared
    }

    /// What the file holds while the last writes failed, for the editor to
    /// go on from; nil once one landed.
    var kept: String? {
        lock.lock()
        defer { lock.unlock() }
        return lost?.kept
    }

    func save(_ text: String, to path: String, base: String, in vault: Vault) throws -> Vault.EditOutcome {
        saving.lock()
        defer { saving.unlock() }
        if let known = lost, !known.texts.contains(base) { lock.withLock { lost = nil } }
        let copy = remade.flatMap { isCopy($0, of: path, in: vault) ? $0 : nil }
        let from = copy?.base ?? lost?.kept ?? base
        let isGone = !from.isEmpty && !Vault.present(vault.url(for: path))
        do {
            let outcome = try vault.saveEdit(text, to: path, base: from)
            let isCleared = copy.map { (try? vault.trash($0.path)) != nil } ?? false
            let landed = if case .merged(let merged) = outcome { merged } else { text }
            lock.withLock {
                lost = nil
                if isCleared { cleared = copy?.path }
                if isGone {
                    remade = (path, from, landed)
                } else if remade?.path == path {
                    remade?.text = landed
                } else {
                    remade = nil
                }
            }
            return outcome
        } catch {
            lock.withLock { lost = ((lost?.texts ?? []).union([text]), from) }
            throw error
        }
    }

    /// The file made again is still as the last save left it, and is not the
    /// note at `path` under a name that differs in capitals only.
    private func isCopy(_ remade: (path: String, base: String, text: String), of path: String, in vault: Vault) -> Bool {
        let number = { (path: String) in
            (try? FileManager.default.attributesOfItem(atPath: vault.url(for: path).path))?[.systemFileNumber] as? Int
        }
        guard remade.path != path, let copy = number(remade.path), copy != number(path) else { return false }
        return (try? vault.read(remade.path)) == remade.text
    }
}
