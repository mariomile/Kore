import Foundation

/// Keeps every link on the note or file it reaches while one of them moves,
/// takes another name, or a whole folder goes elsewhere.
///
/// What a link reaches depends on every note in the vault, not only on the
/// one that moves: two notes can have one name, and a note that takes a new
/// name can take it from another. So each link that could be touched is asked
/// what it reaches before the move and again after it, and is written anew
/// only when the answer is no longer the same note. Everything else in those
/// notes stays as it was, and a link in code is not a link.
struct LinkFollow {
    /// A link as the index keeps it.
    private struct Address: Hashable {
        let isWiki: Bool
        let key: String
        let pathKey: String?

        init(isWiki: Bool, key: String, pathKey: String?) { (self.isWiki, self.key, self.pathKey) = (isWiki, key, pathKey) }

        init(_ link: IndexedNote.Link) { self.init(isWiki: link.isWiki, key: link.key, pathKey: link.pathKey) }
    }

    private typealias Reached = [String: [Address: String]]

    /// One move at a time: a second one that starts before the first has
    /// written its links would send them to a place that note has left.
    static let turn = NSLock()

    private let vault: Vault
    private let index: VaultIndex
    /// A note, a file or a folder, and where it goes.
    private let from: String
    private let to: String
    private let renaming: LinkRespelling.Renaming?
    private let namesFiles: Bool
    /// The bare name `![[plan.canvas]]` finds a file by, when it takes another.
    private let fileName: String?
    /// What the links of each note reach, by where that note was before.
    private var reached: Reached
    /// The names and paths whose links may be touched.
    private let names: Set<String>
    private let paths: Set<String>
    /// Notes that were in the folder, or the note itself.
    private let moving: [String]
    /// Notes that may name a file that moves, or a file from a place that moves.
    private var showing: Set<String>

    /// Takes the links as they are, before `from` goes `to` its new place.
    /// Throws when the index cannot say: nothing may move then.
    init(in vault: Vault, from: String, to: String) throws {
        let from = VaultPath.canonical(from), to = VaultPath.canonical(to)
        guard let index = vault.index else { throw Vault.FileError.unread }
        (self.vault, self.index, self.from, self.to) = (vault, index, from, to)
        namesFiles = vault.naming.byFileName
        moving = try index.current("SELECT path FROM notes WHERE path = ?1 OR substr(path, 1, length(?1) + 1) = ?1 || '/'", [.text(from)]) { $0.text(0) }
        let place = Self.place(from, to)
        let stem = TextRules.stem(from), next = TextRules.stem(to)
        renaming = VaultPath.isNote(from) && stem != next ? .init(old: stem, new: next, target: next) : nil
        let name = (from as NSString).lastPathComponent
        fileName = !VaultPath.isNote(from) && name != (to as NSString).lastPathComponent && vault.isFoundByName(from) ? name : nil
        let claims = try index.current("SELECT key FROM note_claims WHERE note_path IN (SELECT value FROM json_each(?1))", [Self.json(moving)]) { $0.text(0) }
        names = Set(claims + moving.map { TextRules.fold(TextRules.stem(place($0))) })
        paths = Set(moving.flatMap { [TextRules.foldPath($0), TextRules.foldPath(place($0))] })
        reached = try Self.links(index, names: names, paths: paths, sources: moving)
        showing = Set(try index.current("""
            SELECT note_path FROM attachments WHERE path = ?1 OR substr(path, 1, length(?1) + 1) = ?1 || '/' OR lower(path) = lower(?3)
              OR note_path IN (SELECT value FROM json_each(?2))
            """, [.text(from), Self.json(moving), .text(fileName ?? from)]) { $0.text(0) })
        if !VaultPath.isNote(from) {
            showing.formUnion(try index.notesThatMayLinkFile(named: fileName))
        }
    }

    /// The links to a note that stays where it is, whose title changed from
    /// `old`: it left that name, and may have taken its new one from another.
    init(in vault: Vault, note path: String, titledBefore old: String) throws {
        let path = VaultPath.canonical(path)
        guard let index = vault.index else { throw Vault.FileError.unread }
        (self.vault, self.index, from, to, moving, showing) = (vault, index, path, path, [], [])
        namesFiles = vault.naming.byFileName
        fileName = nil
        let title = try index.current("SELECT title FROM notes WHERE path = ?", [.text(path)]) { $0.text(0) }.first ?? old
        renaming = title == old ? nil : .init(old: old, new: title, target: namesFiles ? TextRules.stem(path) : title)
        let key = TextRules.fold(old)
        let claims = try index.current("SELECT key, tier FROM note_claims WHERE note_path = ?", [.text(path)]) { (key: $0.text(0), tier: Int($0.int(1))) }
        names = Set(claims.map(\.key) + [key]).subtracting([""])
        paths = []
        // The names it had before: all but the new title, and the old one.
        let aliases = Set(try index.current("SELECT alias FROM aliases WHERE note_path = ?", [.text(path)]) { TextRules.fold($0.text(0)) })
        let titleTier = namesFiles ? 3 : 2, stem = TextRules.fold(TextRules.stem(path))
        var had: [String: Int] = [:]
        for claim in claims {
            had[claim.key] = claim.tier != titleTier ? claim.tier : aliases.contains(claim.key) ? 3 : claim.key == stem ? 4 : nil
        }
        had[key] = min(had[key] ?? titleTier, titleTier)
        reached = try Self.links(index, names: names, paths: paths, sources: [], holders: Self.holders(index, of: names, when: path, had: had))
    }

    /// Who had each of `names` when the note at `path` had those in `had`:
    /// the `note_keys` of that moment.
    private static func holders(_ index: VaultIndex, of names: Set<String>, when path: String, had: [String: Int]) throws -> [String: String] {
        let others = try index.current("""
            SELECT key, tier, note_path, note_path < ?2 FROM note_claims
            WHERE key IN (SELECT value FROM json_each(?1)) AND note_path != ?2 ORDER BY tier, note_path
            """, [json(names), .text(path)]) { (key: $0.text(0), tier: Int($0.int(1)), path: $0.text(2), isFirst: $0.int(3) != 0) }
        var holders = had.mapValues { _ in path }
        for (key, claims) in Dictionary(grouping: others, by: \.key) {
            let best = claims[0]
            guard let tier = had[key], tier < best.tier || tier == best.tier && !best.isFirst else { holders[key] = best.path; continue }
        }
        return holders
    }

    /// After the move, with the index told of it: the links that no longer
    /// reach what they did are written again. Returns the notes and canvases
    /// that changed. Throws before it has written any.
    func finish() throws -> [String] {
        let place = Self.place(from, to)
        let now = try Self.links(index, names: names, paths: paths, sources: moving.map(place))
        var sources = Set(showing.map(place))
        for (source, links) in reached {
            let after = now[place(source)] ?? [:]
            let isMoved = place(source) != source
            if links.contains(where: { link, target in
                after[link] != place(target) || isMoved && !link.isWiki || target == from && renaming != nil || spellsOldPath(link, target)
            }) { sources.insert(place(source)) }
        }
        let back = Self.place(to, from)
        let layout = NoteLayout.load(root: vault.root)
        var asked: [String: String?] = [:]
        var changed: [String] = []
        for source in sources.sorted() {
            // A note that was elsewhere is read with the links it had there.
            let before = moving.contains(back(source)) ? back(source) : source
            var isChanged = false
            try? vault.rewrite(source) { text in
                let next = rewritten(text, at: source, before: before, layout: layout) { target in
                    if let known = asked[target] { return known }
                    let found = Vault.resolve(link: target) { sql, value in index.rows(sql, [value], waits: false) { $0.text(0) } }
                    asked[target] = found
                    return found
                }
                isChanged = next != text
                return next
            }
            if isChanged { changed.append(source) }
        }
        return from == to ? changed : changed + CanvasFollow.follow(in: vault, place)
    }

    // MARK: One note

    private struct Edit {
        let from: Int
        let to: Int
        let text: String
    }

    private func rewritten(_ text: String, at source: String, before: String, layout: NoteLayout, resolve: (String) -> String?) -> String {
        let note = IndexedNote(path: before, source: text, layout: layout)
        let characters = text as NSString
        let links = reached[before] ?? [:]
        let place = Self.place(from, to)
        var edits: [Edit] = note.links.compactMap { link in
            if link.isWiki, link.pathKey == nil, link.key.isEmpty || link.key == fileName.map(TextRules.fold) { return file(link, in: characters, at: source, before: before) }
            guard let target = links[Address(link)] else { return nil }
            return link.isWiki ? wiki(link, in: characters, header: note.frontmatter.bodyOffset, target: target, resolve: resolve)
                : markdown(link, in: characters, at: source, to: place(target), isMoved: source != before || place(target) != target)
        }
        edits += note.fileLinks.compactMap { file($0, in: characters, at: source, before: before) }
        if let cover = cover(note, in: characters) { edits.append(cover) }
        let result = NSMutableString(string: text)
        for edit in edits.sorted(by: { $0.from > $1.from }) {
            result.replaceCharacters(in: NSRange(location: edit.from, length: edit.to - edit.from), with: edit.text)
        }
        return result as String
    }

    private func wiki(_ link: IndexedNote.Link, in text: NSString, header: Int, target: String, resolve: (String) -> String?) -> Edit? {
        let path = Self.place(from, to)(target)
        let renaming = target == from ? renaming : nil
        let span = NSRange(location: link.from, length: link.to - link.from)
        let inner = text.substring(with: NSRange(location: span.location + 2, length: span.length - 4))
        let written = LinkRespelling.Wiki(inner)
        let isRight = resolve(link.target) == path && !spellsOldPath(Address(link), target)
        // Where files are named after titles, a file that took a name takes
        // its links along even when an alias would still catch them: Obsidian
        // follows file names alone. Elsewhere a title that stays keeps them.
        let isRenamed = renaming.map { $0.isOld(written.name) && (from != to && namesFiles || !isRight) } ?? false
        guard !isRight || isRenamed || renaming != nil && written.words != nil else { return nil }
        // Another bar on the line may be a table's, and end the cell at this one.
        let line = text.lineRange(for: NSRange(location: span.location, length: 0))
        let isEmbed = span.location > 0 && text.character(at: span.location - 1) == 33
        guard let next = LinkRespelling.wiki(
            written, name: isRenamed ? renaming?.target ?? written.name : written.name, to: path, renaming: renaming,
            isPath: link.pathKey == TextRules.foldPath(target), addsWords: !isEmbed && !text.substring(with: line).contains("|"),
            reaches: { resolve($0) == path }), next != inner else { return nil }
        guard span.location < header else { return Edit(from: link.from, to: link.to, text: "[[\(next)]]") }
        let marks = [link.from - 1, link.to].map { $0 >= 0 && $0 < header ? text.character(at: $0) : 0 }
        let quote: Character? = marks[0] != marks[1] ? nil : marks[0] == 34 ? "\"" : marks[0] == 39 ? "'" : nil
        let before = text.substring(with: NSRange(location: line.location, length: span.location - line.location))
        guard let property = LinkRespelling.property(next, quote: quote, after: before) else { return nil }
        return quote == nil ? Edit(from: link.from, to: link.to, text: property) : Edit(from: link.from - 1, to: link.to + 1, text: property)
    }

    private func markdown(_ link: IndexedNote.Link, in text: NSString, at source: String, to path: String, isMoved: Bool) -> Edit? {
        guard isMoved, NoteReference.markdown(link.target, in: source)?.path != path, let (range, angled) = href(of: link, in: text) else { return nil }
        let next = LinkRespelling.href(link.target, angled: angled, from: source, to: path, fromTop: false)
        guard NoteReference.markdown(next, in: source)?.path == path else { return nil }
        return Edit(from: range.location, to: range.upperBound, text: next)
    }

    /// A picture or another file, named by an embed or a link. Its words and
    /// size stay; only its place is written again. A bare `![[name.png]]` is
    /// found wherever the file is, so only a new name changes it.
    private func file(_ link: IndexedNote.Link, in text: NSString, at source: String, before: String) -> Edit? {
        let place = Self.place(from, to)
        if link.isWiki {
            let inner = text.substring(with: NSRange(location: link.from + 2, length: link.to - link.from - 4))
            let written = LinkRespelling.Wiki(inner)
            if let fileName, written.name.caseInsensitiveCompare(fileName) == .orderedSame {
                return Edit(from: link.from + 2, to: link.to - 2, text: written.inner(name: (to as NSString).lastPathComponent, words: written.words))
            }
            guard TextRules.contains(written.name, "/"), let old = NoteReference.embeddedAttachment(written.name), place(old) != old, wasThere(old) else { return nil }
            let name = (written.name.unicodeScalars.first == "/" ? "/" : "") + place(old)
            return Edit(from: link.from + 2, to: link.to - 2, text: written.inner(name: name, words: written.words))
        }
        guard let old = NoteReference.attachments(link.target, in: before).first(where: wasThere) else { return nil }
        let path = place(old)
        func reaches(_ href: String) -> Bool { NoteReference.attachments(href, in: source).first(where: isThere) == path }
        guard !reaches(link.target), let (range, angled) = href(of: link, in: text) else { return nil }
        // From the vault's top, as Kore and Obsidian both find it, unless the
        // person wrote the way there from the note.
        let isRelative = link.target.utf8.starts(with: "../".utf8)
        let hrefs = [link.target, "/" + link.target].map { LinkRespelling.href($0, angled: angled, from: source, to: path, fromTop: !isRelative) }
        guard let next = hrefs.first(where: reaches) else { return nil }
        return Edit(from: range.location, to: range.upperBound, text: next)
    }

    /// `cover: Folder/picture.png`; one written as a link is among the links.
    private func cover(_ note: IndexedNote, in text: NSString) -> Edit? {
        guard let old = note.frontmatter.coverAttachment, Self.place(from, to)(old) != old, wasThere(old) else { return nil }
        let line = text.range(of: "\ncover:", range: NSRange(location: 0, length: note.frontmatter.bodyOffset))
        guard line.location != NSNotFound else { return nil }
        let whole = text.lineRange(for: NSRange(location: line.upperBound, length: 0))
        let at = text.range(of: old, options: .literal, range: whole)
        guard at.location != NSNotFound, !text.substring(with: whole).contains("[[") else { return nil }
        return Edit(from: at.location, to: at.upperBound, text: Self.place(from, to)(old))
    }

    /// The `href` of a `[words](href)`, without its angle brackets.
    private func href(of link: IndexedNote.Link, in text: NSString) -> (NSRange, angled: Bool)? {
        let raw = text.substring(with: NSRange(location: link.from, length: link.to - link.from)) as NSString
        guard let match = MarkdownNode.inlineLink.first(raw) else { return nil }
        let range = match.range(at: 3), angled = raw.substring(with: range).hasPrefix("<")
        let inside = NSRange(location: link.from + range.location + (angled ? 1 : 0), length: range.length - (angled ? 2 : 0))
        guard text.substring(with: inside).utf8.elementsEqual(link.target.utf8) else { return nil }
        return (inside, angled)
    }

    // MARK: Places

    /// Where each path is once `from` is at `to`.
    static func place(_ from: String, _ to: String) -> (String) -> String {
        { path in
            if path == from { return to }
            return path.hasPrefix(from + "/") ? to + path.dropFirst(from.count) : path
        }
    }

    private func isThere(_ path: String) -> Bool { FileManager.default.fileExists(atPath: vault.url(for: path).path) }

    /// Before the move: a file that went is at its new place, and one that is
    /// at the new place was not there.
    private func wasThere(_ path: String) -> Bool {
        let next = Self.place(from, to)(path)
        return next != path ? isThere(next) : Self.place(to, from)(path) == path && isThere(path)
    }

    /// A link by path still finds a file whose capitals changed, on a Mac and
    /// in Kore, but nowhere else.
    private func spellsOldPath(_ link: Address, _ target: String) -> Bool {
        link.pathKey == TextRules.foldPath(target) && Self.place(from, to)(target) != target
    }

    // MARK: The index

    /// The links with one of `names` or `paths`, and all links of `sources`,
    /// with the note each reaches: by path, else by name. `holders` says who
    /// had the names at another moment than now.
    private static func links(_ index: VaultIndex, names: Set<String>, paths: Set<String>, sources: [String], holders: [String: String]? = nil) throws -> Reached {
        let rows = try index.current("""
            SELECT DISTINCT l.source_path, l.kind, l.target_key, l.target_path_key,
              (SELECT path FROM notes WHERE path_key = l.target_path_key AND kind != 'template' ORDER BY path LIMIT 1),
              CASE WHEN l.kind = 'wiki' AND l.target_key != '' THEN (SELECT note_path FROM note_keys WHERE key = l.target_key) END
            FROM links l
            WHERE l.target_key IN (SELECT value FROM json_each(?1)) OR l.target_path_key IN (SELECT value FROM json_each(?2))
              OR l.source_path IN (SELECT value FROM json_each(?3))
            """, [json(names), json(paths), json(sources)]) { row in
            (source: row.text(0), link: Address(isWiki: row.text(1) == "wiki", key: row.text(2), pathKey: row.optional(3)), byPath: row.optional(4), byName: row.optional(5))
        }
        var found: Reached = [:]
        for row in rows {
            let byName = holders.map { row.link.isWiki ? $0[row.link.key] : nil } ?? row.byName
            if let target = row.byPath ?? byName { found[row.source, default: [:]][row.link] = target }
        }
        return found
    }

    private static func json(_ list: some Collection<String>) -> SQLite.Value {
        .text((try? JSONEncoder().encode(Array(list))).map { String(decoding: $0, as: UTF8.self) } ?? "[]")
    }
}

extension VaultIndex {
    /// The notes that may link a file without showing it (`[[Folder/plan.pdf]]`):
    /// such a link has no path in the index, so each is to be read. `name` is
    /// the file's, when that alone finds it.
    func notesThatMayLinkFile(named name: String?) throws -> [String] {
        try current("SELECT DISTINCT source_path FROM links WHERE kind = 'wiki' AND target_key IN ('', ?) AND target_path_key IS NULL", [.text(TextRules.fold(name ?? ""))]) { $0.text(0) }
    }
}

extension Vault {
    /// Whether `![[name.png]]` with no folder finds this file, not another of
    /// that name. While the names are still being read, it is taken to.
    func isFoundByName(_ path: String) -> Bool {
        guard let found = attachmentURL((path as NSString).lastPathComponent) else { return true }
        return found.standardizedFileURL.path == url(for: path).standardizedFileURL.path
    }
}
