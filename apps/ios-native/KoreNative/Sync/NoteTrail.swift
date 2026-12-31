import Foundation

/// Where the notes of one sync went (packages/core/src/cloud/note-trail.ts).
/// A note that lives on as a private one takes along what Kore Cloud has of
/// it at its earlier path, so a sync keeps in mind the private notes it met
/// and the notes it deleted (`SameNote` tells which are one), and puts the
/// writes of notes that swapped paths in order.
struct NoteTrail {
    /// The private notes on this disk that this sync has met.
    private var privateNotes: [String: SameNote.Text] = [:]
    /// The notes this sync deleted from Kore Cloud, which still keeps their
    /// versions: the private one each may be now can be reported after it.
    private var deleted: [String: (version: Int, text: SameNote.Text)] = [:]

    /// Notes the text of the private note this disk has at `path`; nil when it has none there.
    mutating func setPrivate(_ path: String, _ source: String?) {
        guard let source else { privateNotes[path] = nil; return }
        if let held = privateNotes[path], held.source.utf8.elementsEqual(source.utf8) { return }
        privateNotes[path] = SameNote.Text(source)
    }

    func hasPrivate(_ path: String) -> Bool { privateNotes[path] != nil }

    /// Where the note that had `text` is now, when it is a private one. One
    /// that `isHere` no longer finds on this disk took nothing along.
    func privateNote(of text: SameNote.Text, isHere: (String) -> Bool) -> String? {
        privateNotes.filter { SameNote.isSame($0.value, as: text) && isHere($0.key) }.keys.min()
    }

    mutating func addDeleted(_ path: String, version: Int, _ source: String) { deleted[path] = (version, SameNote.Text(source)) }
    mutating func forgetDeleted(_ path: String) { deleted[path] = nil }
    /// The text of the note this sync deleted at `path`.
    func deletedText(_ path: String) -> SameNote.Text? { deleted[path]?.text }

    /// `writes` in an order that loses nothing. Where another note is now, the
    /// one that left goes first: a write over it would leave its text there
    /// with nothing to tell where it went. `known` is what Kore Cloud has.
    func plan(_ writes: [CloudWrite], known: CloudSyncState, isHere: (String) -> Bool) -> (now: [CloudWrite], later: Set<String>) {
        var order = PushOrder(writes)
        for (path, note) in deleted where privateNote(of: note.text, isHere: isHere) != nil { order.vacate(.purge(path, at: note.version)) }
        /// The notes no longer at their path.
        var gone: [SameNote.Placed] = []
        /// Those of them a private note took the path of, while they may live on elsewhere.
        var taken = Set<String>()
        for write in writes {
            guard let base = known.synced(write.path), base.version > 0, !known.isGone(write.path) else { continue }
            let text = SameNote.Text(base.source)
            if stays(write, text) { continue }
            gone.append((write.path, base.source))
            if privateNote(of: text, isHere: isHere) != nil {
                order.vacate(.purge(write.path, at: base.version))
            } else if hasPrivate(write.path) {
                taken.insert(write.path)
            }
        }
        let left = Set(gone.map(\.path))
        let made: [SameNote.Placed] = writes.compactMap { write in
            guard let source = write.source, left.contains(write.path) || known.entry(write.path) == nil else { return nil }
            return (write.path, source)
        }
        let renames = SameNote.pair(gone: gone, made: made), moving = Set(renames.map(\.from))
        for (from, to) in renames {
            // Its versions are not the private note's: they stay.
            if taken.contains(from), let entry = known.entry(from) { order.put(.deletion(from, at: entry.version)) }
            // Of a row of renames only the last has a free path to go to, or
            // that of a note that is no longer anywhere.
            let isFree = known.entry(to) == nil, emptied = isFree ? from : to
            if let entry = known.entry(emptied), isFree || !moving.contains(to), !order.later.contains(to) { order.vacate(.deletion(emptied, at: entry.version)) }
        }
        order.holdBack(renames)
        return (order.now.values.sorted { $0.path < $1.path }, order.later)
    }

    /// Whether the note Kore Cloud has at the path of `write` is still the one there after it.
    private func stays(_ write: CloudWrite, _ text: SameNote.Text) -> Bool {
        (write.source.map(SameNote.Text.init) ?? privateNotes[write.path]).map { SameNote.isSame($0, as: text) } ?? false
    }
}

/// The writes of one push, some of them held back for the next one.
private struct PushOrder {
    private(set) var now: [String: CloudWrite]
    private(set) var later = Set<String>()

    init(_ writes: [CloudWrite]) { now = Dictionary(writes.map { ($0.path, $0) }, uniquingKeysWith: { $1 }) }

    mutating func put(_ write: CloudWrite) { now[write.path] = write }

    /// Has `removal` go before the write that brings another note to its path, if any.
    mutating func vacate(_ removal: CloudWrite) {
        let write = now[removal.path]
        if write?.source != nil { later.insert(removal.path) }
        if write?.purge != true { put(removal) }
    }

    /// A deletion goes with the write that brings its note to its new path, when that one waits.
    mutating func holdBack(_ renames: [(from: String, to: String)]) {
        var found = -1
        while found < later.count {
            found = later.count
            for (from, to) in renames where later.contains(to) && !later.contains(from) && now[from]?.purge != true {
                later.insert(from)
                now[from] = nil
            }
        }
    }
}

extension CloudWrite {
    static func deletion(_ path: String, at version: Int) -> CloudWrite { CloudWrite(path: path, source: nil, baseVersion: version) }
    /// The deletion of a note that became private: its kept versions go too.
    static func purge(_ path: String, at version: Int) -> CloudWrite { CloudWrite(path: path, source: nil, baseVersion: version, purge: true) }
}
