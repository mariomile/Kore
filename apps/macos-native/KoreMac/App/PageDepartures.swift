import Foundation

extension MacRoute {
    /// The note, file or folder of the vault the page is about.
    var path: String? {
        switch self {
        case .note(let at), .similar(let at), .localGraph(let at), .canvas(let at), .file(let at), .base(let at, _), .folder(let at): at
        default: nil
        }
    }

    /// The page shows the note, file or folder at `place`, or something in it.
    func isAbout(_ place: String) -> Bool { path.map { VaultPath.holds(place, $0) } ?? false }

    /// The same page once what it is about left its path: at the new one, or
    /// nil when it was deleted.
    func after(_ left: some Sequence<Departure>) -> MacRoute? {
        if case .graphPart(let part) = self { return .graphPart(part.after(left)) }
        var page = self
        for departure in left where page.isAbout(departure.path) {
            guard let new = departure.movedTo, let path = page.path else { return nil }
            page = page.at(VaultPath.moved(path, from: departure.path, to: new))
        }
        return page
    }

    private func at(_ path: String) -> MacRoute {
        switch self {
        case .note: .note(path)
        case .similar: .similar(path)
        case .localGraph: .localGraph(path)
        case .canvas: .canvas(path)
        case .file: .file(path)
        case .base(_, let view): .base(path, view)
        case .folder: .folder(path)
        default: self
        }
    }
}

extension MacSession {
    /// What was at `old` is at `new`: every page goes on with it there.
    func follow(from old: String, to new: String) {
        guard old != new else { return }
        PropertyPanelPrefs.shared.moved(from: old, to: new)
        apply([Departure(path: old, movedTo: new)])
    }

    /// The notes, files or folders at `paths` left the vault, and their pages go.
    func leave(_ paths: [String]) { apply(paths.map { Departure(path: $0) }) }

    /// Another device or app took notes, files or folders from their paths, or
    /// may have (`gone` looks). The page of one that moved follows it; one with
    /// words not saved yet stays (`VaultStore.gone`).
    /// The others close, and a notice says why when one was in a pane.
    func takenAway(_ left: [Departure]) {
        let pages = Set((tabs.all + tabs.closed.map(\.tab)).flatMap(\.pages).compactMap(\.path)).union(EditorSession.openPaths)
        let known = left.filter { left in pages.contains { VaultPath.holds(left.path, $0) } }
        guard let store, !known.isEmpty else { return }
        Task {
            let gone = await store.gone(among: known)
            guard self.store === store else { return }
            let shown = gone.filter { left in left.movedTo == nil && tabs.all.contains { $0.panes.contains { $0.route.isAbout(left.path) } } }
            apply(gone)
            guard let first = shown.first?.path else { return }
            let name = shown.count == 1 ? "“\(((first as NSString).lastPathComponent as NSString).deletingPathExtension)” was" : "\(shown.count) open pages were"
            notify("\(name) moved or deleted by another device or app", seconds: 5)
        }
    }
}

extension VaultStore {
    /// Which of `left` are gone from their paths, once no word can be lost by
    /// closing their pages. The words typed in a note that moved go with it.
    /// Those of a deleted one are saved, which writes it again; a save that
    /// fails keeps the page, the only place that has them.
    func gone(among left: [Departure]) async -> [Departure] {
        var gone: [Departure] = []
        for departure in left {
            let moved = departure.movedTo.map { Vault.present(vault.url(for: $0)) } ?? false
            if moved {
                // A save under way still goes to the old path. It lands first, and its words
                // go on to the new one with the page (`EditorSession.noteLeft`).
                _ = await NoteWrites.shared.settled(vault.url(for: departure.path))
                gone.append(departure)
            } else if await settle(departure.path) { gone.append(Departure(path: departure.path)) }
        }
        return gone.filter { left in
            // The Mac's disk takes a new name that differs only in capitals for the old one.
            if let new = left.movedTo, new.compare(left.path, options: .caseInsensitive) == .orderedSame { return true }
            let isThere = Vault.present(vault.url(for: left.path))
            return left.movedTo != nil ? !isThere || EditorSession.hasRemade(at: left.path) : !isThere && !EditorSession.hasWords(at: left.path)
        }
    }

    /// Waits until every word typed at `path` is on disk. False when they
    /// can't be written.
    func settle(_ path: String) async -> Bool {
        repeat {
            guard await NoteWrites.shared.settled(vault.url(for: path)) else { return false }
        } while EditorSession.save(at: path)
        return true
    }
}
