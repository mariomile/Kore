import Foundation

// Renaming a tag across the vault, and merging it into another, as Kore's
// core does it (packages/core/src/tags/tag-rename.ts, markdown/body-tag.ts,
// apps/desktop/src/lib/tags/use-tag-rename.ts):
//
// - A tag lives in every note that carries it: frontmatter `tags:`, body
//   `#hashtags` (a membership line or a mention in prose alike), and the
//   type definitions that name it (`extends:`, a relation's `target:`).
//   `.base` files name it in their tag filters.
// - Text surgery, not re-serialization: only the characters of the tag name
//   change, so every other byte of every note stays as written.
// - Nested tags follow their parent (`type/project/client` with
//   `type/project`). Renaming onto a tag already in use is a merge: a list
//   that ends up naming it twice keeps the first.
// - The definition `tags/<old>.md` moves to `tags/<new>.md`, unless the new
//   name already has one (a merge of two types): then the target's fields
//   win and the old definition stays where it is, named in the preview.
// - Apply never re-derives: each note is written only while it still holds
//   the bytes the preview read, through the compare-before-write save. Undo
//   puts back what landed, gated the same way.

struct TagRenameRequest: Equatable {
    /// Display casing, no `#`.
    var from: String
    var to: String
}

/// One file the rename rewrites: its bytes when read, and after.
struct TagRenameWrite: Equatable {
    let path: String
    let before: String
    let after: String
}

/// A definition that moves to its renamed tag's path.
struct TagDefinitionMove: Equatable {
    let from: String
    let to: String
}

/// What a rename will do, computed before anything is written.
struct TagRenamePlan: Equatable {
    var writes: [TagRenameWrite] = []
    /// `.base` files whose tag filters name the tag.
    var baseWrites: [TagRenameWrite] = []
    var moves: [TagDefinitionMove] = []
    /// Definitions that stay because the new name already has one.
    var keptDefinitions: [String] = []
    /// Nested tags that follow, new names, sorted.
    var nestedTags: [String] = []
    /// The new name is already a tag: the two become one.
    var merges = false

    /// Something to do: the button is on only then.
    var hasWork: Bool { !writes.isEmpty || !moves.isEmpty || !baseWrites.isEmpty }
}

/// What an apply or an undo did, for the sheet's result line.
struct TagRenameOutcome: Equatable {
    var changed = 0
    var failures: [String] = []
}

/// What landed, for Undo.
struct TagRenameLog: Equatable {
    var writes: [TagRenameWrite] = []
    var baseWrites: [TagRenameWrite] = []
    var moves: [TagDefinitionMove] = []
    var isEmpty: Bool { writes.isEmpty && baseWrites.isEmpty && moves.isEmpty }
}

enum TagRename {
    private static let tagName = try! NSRegularExpression(pattern: #"^\p{L}[\p{L}\p{N}/_-]*$"#)
    /// A tag token inside a frontmatter scalar's source: a delimiter, an optional `#`, the name.
    private static let token = try! NSRegularExpression(pattern: #"(^|[\s,"'\[])#?(\p{L}[\p{L}\p{N}/_-]*)"#)
    /// The body tag grammar (TAG_ANYWHERE): the start or a space, `#`, the name.
    private static let bodyTag = try! NSRegularExpression(pattern: #"(?:^|\s)#(\p{L}[\p{L}\p{N}/_-]*)"#)
    /// A tag filter in a `.base` expression and its argument list.
    private static let baseCall = try! NSRegularExpression(pattern: #"(\bhasTag|\btags\.contains(?:Any|All)?)\(([^()]*)\)"#)
    private static let baseString = try! NSRegularExpression(pattern: #"(["'])((?:(?!\1)[^\\\n])*)\1"#)

    /// Folded as the index folds tags.
    static func fold(_ tag: String) -> String { tag.precomposedStringWithCanonicalMapping.lowercased() }

    /// A tag as typed in a field: trimmed, without leading `#`.
    static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"^#+"#, with: "", options: .regularExpression)
    }

    static func isTagName(_ value: String) -> Bool {
        tagName.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    /// Why the rename cannot run, or nil (tagRenameProblem).
    static func problem(_ rename: TagRenameRequest) -> String? {
        let to = normalize(rename.to)
        if to.isEmpty { return "Type a name." }
        if !isTagName(to) { return "Use letters, numbers, / _ and - only, starting with a letter." }
        if to == normalize(rename.from) { return "That is the current name." }
        return nil
    }

    /// The new name of `tag` (the tag or one nested under it), or nil when
    /// the rename does not reach it. The new name keeps the casing typed; a
    /// nested tag keeps its own suffix as written.
    static func renamed(_ tag: String, _ rename: TagRenameRequest) -> String? {
        let from = fold(normalize(rename.from))
        let to = normalize(rename.to)
        let key = fold(tag)
        if key == from { return to }
        if key.hasPrefix(from + "/") { return to + String(decoding: Array(tag.utf16.dropFirst(from.utf16.count)), as: UTF16.self) }
        return nil
    }

    /// `tags/<key>.md` for a tag (tagDefinitionPath).
    static func definitionPath(_ tag: String) -> String { "tags/" + fold(normalize(tag)) + ".md" }

    // MARK: One note

    /// `source` with the tag renamed in frontmatter `tags:`, `extends:`,
    /// relation `target:`s and body `#hashtags`; nil when nothing changes.
    static func renaming(_ source: String, _ rename: TagRenameRequest) -> String? {
        let rewrite = { (name: String) in renamed(name, rename) }
        let afterFrontmatter = renamingFrontmatter(source, rewrite) ?? source
        // Most notes carry a type in frontmatter only: skip the body scan
        // when no `#from` appears at all.
        let mention = "#" + fold(normalize(rename.from))
        let afterBody = fold(afterFrontmatter).contains(mention) ? (renamingBody(afterFrontmatter, rewrite) ?? afterFrontmatter) : afterFrontmatter
        return afterBody == source ? nil : afterBody
    }

    /// One replacement inside the frontmatter, in UTF-16 offsets of its text.
    private struct Edit {
        let range: NSRange
        let text: String
    }

    private static func renamingFrontmatter(_ source: String, _ rewrite: (String) -> String?) -> String? {
        guard source.hasPrefix("---\n"), let raw = NoteText.splitFrontmatter(source).0 else { return nil }
        let ns = raw as NSString
        var edits: [Edit] = []
        var lineStarts: [Int] = []
        var offset = 0
        let lines = raw.components(separatedBy: "\n")
        for line in lines {
            lineStarts.append(offset)
            offset += (line as NSString).length + 1
        }
        for key in ["tags", "extends"] {
            guard let block = NoteText.frontmatterBlock(lines, key: key) else { continue }
            let head = lines[block.lowerBound]
            let value = NSRange(location: lineStarts[block.lowerBound] + (key as NSString).length + 1, length: (head as NSString).length - (key as NSString).length - 1)
            let inline = ns.substring(with: value).trimmingCharacters(in: .whitespaces)
            if inline.hasPrefix("[") {
                renameFlowList(ns, inside: value, rewrite, &edits)
            } else if !inline.isEmpty {
                renameScalar(ns, scalarRange(ns, in: value), rewrite, &edits)
            } else {
                renameBlockList(ns, lines: lines, indices: Array(block.dropFirst()), starts: lineStarts, rewrite, &edits)
            }
        }
        if let block = NoteText.frontmatterBlock(lines, key: "properties") {
            for i in block {
                let line = lines[i] as NSString
                let start = lineStarts[i]
                // `    target: x` (or `  - target: x`) in a block item, `target: x` inside `{...}`.
                if let m = try! NSRegularExpression(pattern: #"^\s*(?:-\s+)?target:\s*(.*)$"#).firstMatch(in: lines[i], range: NSRange(location: 0, length: line.length)) {
                    let v = m.range(at: 1)
                    renameScalar(ns, scalarRange(ns, in: NSRange(location: start + v.location, length: v.length)), rewrite, &edits)
                } else if lines[i].contains("{") {
                    for m in try! NSRegularExpression(pattern: #"[{,]\s*target:\s*([^,}]*)"#).matches(in: lines[i], range: NSRange(location: 0, length: line.length)) {
                        let v = m.range(at: 1)
                        renameScalar(ns, scalarRange(ns, in: NSRange(location: start + v.location, length: v.length)), rewrite, &edits)
                    }
                }
            }
        }
        guard !edits.isEmpty else { return nil }
        let next = NSMutableString(string: raw)
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) { next.replaceCharacters(in: edit.range, with: edit.text) }
        let close = source.utf8.index(source.utf8.startIndex, offsetBy: 4 + raw.utf8.count)
        return "---\n" + (next as String) + source[close...]
    }

    /// A scalar's own source inside `range`: spaces around it and a trailing
    /// `# comment` (outside quotes) left out.
    private static func scalarRange(_ ns: NSString, in range: NSRange) -> NSRange {
        var text = ns.substring(with: range)
        var start = range.location
        let lead = text.prefix { $0 == " " || $0 == "\t" }
        start += (String(lead) as NSString).length
        text = String(text.dropFirst(lead.count))
        if !(text.hasPrefix("\"") || text.hasPrefix("'")), let hash = text.range(of: " #") { text = String(text[..<hash.lowerBound]) }
        text = String(text.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
        return NSRange(location: start, length: (text as NSString).length)
    }

    /// Rewrites the tag tokens of one scalar's source in place.
    private static func renameScalar(_ ns: NSString, _ range: NSRange, _ rewrite: (String) -> String?, _ edits: inout [Edit]) {
        guard range.length > 0 else { return }
        let text = ns.substring(with: range)
        let tns = text as NSString
        var out = "", cursor = 0, changed = false
        for m in token.matches(in: text, range: NSRange(location: 0, length: tns.length)) {
            let nameRange = m.range(at: 2)
            let name = tns.substring(with: nameRange)
            guard let to = rewrite(name), to != name else { continue }
            out += tns.substring(with: NSRange(location: cursor, length: nameRange.location - cursor)) + to
            cursor = nameRange.location + nameRange.length
            changed = true
        }
        guard changed else { return }
        out += tns.substring(from: cursor)
        edits.append(Edit(range: range, text: out))
    }

    /// An item's value for the duplicate test: unquoted, `#` dropped, renamed.
    private static func itemKey(_ raw: String, _ rewrite: (String) -> String?) -> String {
        let name = normalize(TypeYAML.unquote(raw.trimmingCharacters(in: .whitespaces)))
        return fold(isTagName(name) ? (rewrite(name) ?? name) : name)
    }

    /// A block list's items (`  - a`): each renamed, and an item the rename
    /// turns into a repeat of an earlier one dropped with its whole line.
    private static func renameBlockList(_ ns: NSString, lines: [String], indices: [Int], starts: [Int], _ rewrite: (String) -> String?, _ edits: inout [Edit]) {
        var seen = Set<String>()
        let item = try! NSRegularExpression(pattern: #"^\s*-\s+(.*)$"#)
        for i in indices {
            let line = lines[i] as NSString
            guard let m = item.firstMatch(in: lines[i], range: NSRange(location: 0, length: line.length)) else { continue }
            let v = m.range(at: 1)
            let value = scalarRange(ns, in: NSRange(location: starts[i] + v.location, length: v.length))
            let key = itemKey(ns.substring(with: value), rewrite)
            if seen.contains(key) {
                // The line and its newline; the frontmatter's last line takes the one before it.
                let lineRange = NSRange(location: starts[i], length: line.length)
                let end = lineRange.location + lineRange.length
                edits.append(Edit(range: end < ns.length ? NSRange(location: lineRange.location, length: lineRange.length + 1)
                                                         : NSRange(location: max(lineRange.location - 1, 0), length: lineRange.length + (lineRange.location > 0 ? 1 : 0)), text: ""))
                continue
            }
            seen.insert(key)
            renameScalar(ns, value, rewrite, &edits)
        }
    }

    /// A flow list's items (`[a, "b"]`), the same way; a dropped repeat
    /// takes the comma before it.
    private static func renameFlowList(_ ns: NSString, inside value: NSRange, _ rewrite: (String) -> String?, _ edits: inout [Edit]) {
        let text = ns.substring(with: value) as NSString
        guard let open = Optional(text.range(of: "[")), open.location != NSNotFound else { return }
        var seen = Set<String>()
        var itemStart = open.location + 1
        var quote: unichar? = nil
        var i = itemStart
        var items: [NSRange] = []
        while i < text.length {
            let c = text.character(at: i)
            if let q = quote { if c == q { quote = nil } }
            else if c == 0x22 || c == 0x27 { quote = c }
            else if c == 0x2C || c == 0x5D {
                items.append(NSRange(location: itemStart, length: i - itemStart))
                if c == 0x5D { break }
                itemStart = i + 1
            }
            i += 1
        }
        for (n, local) in items.enumerated() {
            let range = scalarRange(ns, in: NSRange(location: value.location + local.location, length: local.length))
            guard range.length > 0 else { continue }
            let key = itemKey(ns.substring(with: range), rewrite)
            if seen.contains(key), n > 0 {
                // Back over the spaces to the comma that separates it.
                var cut = range.location
                while cut > 0, [0x20, 0x09].contains(ns.character(at: cut - 1)) { cut -= 1 }
                if cut > 0, ns.character(at: cut - 1) == 0x2C {
                    edits.append(Edit(range: NSRange(location: cut - 1, length: range.location + range.length - cut + 1), text: ""))
                    continue
                }
            }
            seen.insert(key)
            renameScalar(ns, range, rewrite, &edits)
        }
    }

    // MARK: Body

    /// `source` with every indexed `#tag` token `rewrite` maps renamed
    /// (renameBodyTags); only the name after `#` changes. Tokens in code,
    /// links' URLs and wiki targets stay. Nil when none changes.
    static func renamingBody(_ source: String, _ rewrite: (String) -> String?) -> String? {
        let (yaml, bodySub) = NoteText.splitFrontmatter(source)
        let body = String(bodySub)
        let bodyOffset = source.utf16.count - body.utf16.count
        _ = yaml
        let ns = body as NSString
        let excluded = excludedRanges(body)
        var out = "", cursor = 0
        for m in bodyTag.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            let nameRange = m.range(at: 1)
            let hash = nameRange.location - 1
            if excluded.contains(where: { NSLocationInRange(hash, $0) }) { continue }
            let name = ns.substring(with: nameRange)
            guard let to = rewrite(name), to != name else { continue }
            out += ns.substring(with: NSRange(location: cursor, length: nameRange.location - cursor)) + to
            cursor = nameRange.location + nameRange.length
        }
        guard cursor > 0 else { return nil }
        out += ns.substring(from: cursor)
        return String(decoding: Array(source.utf16.prefix(bodyOffset)), as: UTF16.self) + out
    }

    /// `body` without its `#tag` tokens, each with one space beside it, and the
    /// blank runs they leave closed (core's removeBodyTag). Code and wiki
    /// targets stay. Nil when the body does not carry the tag.
    static func removingFromBody(_ body: String, tag: String) -> String? {
        let ns = body as NSString, excluded = excludedRanges(body), wanted = fold(tag)
        let isSpace = { (i: Int) in i >= 0 && i < ns.length && (ns.character(at: i) == 32 || ns.character(at: i) == 9) }
        var out = "", cursor = 0
        for m in bodyTag.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            let name = m.range(at: 1)
            var start = name.location - 1, end = NSMaxRange(name)
            guard fold(ns.substring(with: name)) == wanted, !excluded.contains(where: { NSLocationInRange(start, $0) }) else { continue }
            if isSpace(start - 1) { start -= 1 } else if isSpace(end) { end += 1 }
            start = max(start, cursor)
            out += ns.substring(with: NSRange(location: cursor, length: start - cursor))
            cursor = end
        }
        guard cursor > 0 else { return nil }
        out += ns.substring(from: cursor)
        for (pattern, with) in [("[ \\t]+\n", "\n"), ("\\A\n+", ""), ("\n{3,}", "\n\n"), ("\\s*\\z", "")] {
            out = out.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        return out.isEmpty ? "" : out + "\n"
    }

    /// Where a `#` is not a tag (tagExcludedRanges): fenced code, inline
    /// code, a link's URL, an autolink, a wiki target.
    static func excludedRanges(_ body: String) -> [NSRange] {
        let ns = body as NSString
        var ranges: [NSRange] = []
        // Fenced code: from an opening fence to its closing one (or the end).
        var offset = 0
        var fence: (char: Character, count: Int, start: Int)?
        for line in body.components(separatedBy: "\n") {
            let length = (line as NSString).length
            let trimmed = line.drop { $0 == " " }
            let indent = line.count - trimmed.count
            if indent <= 3, let first = trimmed.first, first == "`" || first == "~" {
                let run = trimmed.prefix { $0 == first }.count
                if let open = fence {
                    if first == open.char, run >= open.count, trimmed.dropFirst(run).trimmingCharacters(in: .whitespaces).isEmpty {
                        ranges.append(NSRange(location: open.start, length: offset + length - open.start))
                        fence = nil
                    }
                } else if run >= 3 {
                    fence = (first, run, offset)
                }
            }
            offset += length + 1
        }
        if let open = fence { ranges.append(NSRange(location: open.start, length: ns.length - open.start)) }
        let patterns = [
            #"(`+)[\s\S]*?(?<!`)\1(?!`)"#, // inline code
            #"!?\[\[[^\]\n]*\]\]"#, // wiki links and embeds
            #"\]\([^)\s]*(?:\s+"[^"]*")?\)"#, // a link's URL
            #"<[a-zA-Z][a-zA-Z0-9+.-]*:[^\s<>]*>"#, // autolinks
            #"\bhttps?://[^\s<>]+"#, // bare URLs
        ]
        for pattern in patterns {
            for m in try! NSRegularExpression(pattern: pattern).matches(in: body, range: NSRange(location: 0, length: ns.length)) {
                if !ranges.contains(where: { NSLocationInRange(m.range.location, $0) }) { ranges.append(m.range) }
            }
        }
        return ranges
    }

    // MARK: .base files

    /// A `.base` file with the tag renamed in its tag filters, nil when none
    /// names it (renameTagInBaseSource).
    static func renamingBase(_ source: String, _ rename: TagRenameRequest) -> String? {
        let ns = source as NSString
        var out = "", cursor = 0
        for call in baseCall.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            let argsRange = call.range(at: 2)
            let args = ns.substring(with: argsRange)
            let ans = args as NSString
            var next = "", c = 0
            for literal in baseString.matches(in: args, range: NSRange(location: 0, length: ans.length)) {
                let value = ans.substring(with: literal.range(at: 2))
                let name = value.hasPrefix("#") ? String(value.dropFirst()) : value
                guard isTagName(name), let to = renamed(name, rename) else { continue }
                let quote = ans.substring(with: literal.range(at: 1))
                next += ans.substring(with: NSRange(location: c, length: literal.range.location - c)) + quote + (value.hasPrefix("#") ? "#" : "") + to + quote
                c = literal.range.location + literal.range.length
            }
            guard c > 0 else { continue }
            next += ans.substring(from: c)
            out += ns.substring(with: NSRange(location: cursor, length: argsRange.location - cursor)) + next
            cursor = argsRange.location + argsRange.length
        }
        guard cursor > 0 else { return nil }
        out += ns.substring(from: cursor)
        return out == source ? nil : out
    }

    // MARK: Plan

    /// Plans `rename` over the notes, definitions, tags in use and bases
    /// (planTagRename). Pure: nothing is read or written.
    static func plan(_ rename: TagRenameRequest, notes: [(path: String, source: String)], definitions: [(tagKey: String, notePath: String)],
                     tags: [String], bases: [(path: String, source: String)] = []) -> TagRenamePlan {
        var plan = TagRenamePlan()
        for note in notes {
            if let after = renaming(note.source, rename) { plan.writes.append(TagRenameWrite(path: note.path, before: note.source, after: after)) }
        }
        for base in bases {
            if let after = renamingBase(base.source, rename) { plan.baseWrites.append(TagRenameWrite(path: base.path, before: base.source, after: after)) }
        }
        let fromKey = fold(normalize(rename.from))
        let used = Set(tags.map(fold))
        let defined = Set(definitions.map(\.tagKey))
        // A destination itself renamed away is not an occupied one.
        func occupied(_ keys: Set<String>, _ key: String) -> Bool { keys.contains(key) && renamed(key, rename) == nil }
        for tag in tags {
            guard let to = renamed(tag, rename) else { continue }
            if fold(tag) != fromKey, !plan.nestedTags.contains(to) { plan.nestedTags.append(to) }
            if fold(to) != fold(tag), occupied(used, fold(to)) { plan.merges = true }
        }
        plan.nestedTags.sort()
        for definition in definitions {
            guard let to = renamed(definition.tagKey, rename) else { continue }
            let destination = definitionPath(to)
            // A change of casing only: the folded path stays.
            if fold(destination) == fold(definition.notePath) { continue }
            if occupied(defined, fold(to)) {
                plan.keptDefinitions.append(definition.notePath)
                continue
            }
            plan.moves.append(TagDefinitionMove(from: definition.notePath, to: destination))
        }
        return plan
    }
}

extension NoteText {
    /// `text` without `tag`: out of frontmatter `tags:` (the key goes when it
    /// empties) and every `#tag` in the body, as core's `removeNoteTag`; nil
    /// when the note did not carry it.
    static func removingTag(_ text: String, tag raw: String) -> String? {
        let tag = raw.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard !tag.isEmpty else { return nil }
        var result = text
        let clean = { (s: String) in s.trimmingCharacters(in: CharacterSet(charactersIn: "# \"'")).lowercased() }
        let listed = frontmatterValues(result).first { $0.key == "tags" }?.value
        // `tags: a, b` is one text that names two.
        let tags = if case let .string(text)? = listed { text.split { $0 == "," || $0.isWhitespace }.map(String.init) } else { listed?.items ?? [] }
        if tags.contains(where: { clean($0) == tag.lowercased() }) {
            let rest = tags.filter { clean($0) != tag.lowercased() }
            result = settingProperty(result, key: "tags", value: rest.isEmpty ? nil : .list(rest))
        }
        let body = splitFrontmatter(result).1
        if let stripped = TagRename.removingFromBody(String(body), tag: tag) {
            result = String(result[..<body.startIndex]) + stripped
        }
        return result == text ? nil : result
    }
}

extension Vault {
    /// The rename's plan over this vault: every note on disk that may name
    /// the tag (daily notes, templates and definitions too, as Tauri renames
    /// every note; read whole only when its text mentions it), the type
    /// definitions, the tags in use and the `.base` files.
    func tagRenamePlan(_ rename: TagRenameRequest) -> TagRenamePlan {
        let types = noteTypes()
        let needle = TagRename.fold(TagRename.normalize(rename.from))
        let paths = Array(Set(notePaths()).union(types.map(\.path))).sorted()
        var notes: [(path: String, source: String)] = []
        for path in paths {
            guard let text = try? read(path), TagRename.fold(text).contains(needle) else { continue }
            notes.append((path, text))
        }
        var bases: [(path: String, source: String)] = []
        for file in files() where file.kind == .base {
            if let text = try? read(file.path), text.lowercased().contains(needle) { bases.append((file.path, text)) }
        }
        let used = tags(members: false).map(\.tag)
        return TagRename.plan(rename, notes: notes, definitions: types.map { ($0.key, $0.path) }, tags: used, bases: bases)
    }

    /// The vault path of every note in `folder` ("" is the whole vault), by
    /// Kore's one path rule, hidden folders left out.
    func notePaths(in folder: String = "") -> [String] {
        guard let walker = FileManager.default.enumerator(at: folder.isEmpty ? root : url(for: folder), includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var paths: [String] = []
        for case let url as URL in walker {
            let path = VaultPath.of(url, under: rootPath)
            if VaultPath.isNote(path) { paths.append(path) }
        }
        return paths
    }

    /// Writes `next` over `path` only while it still holds `expected`,
    /// through the compare-before-write save.
    private func rewrite(_ path: String, expected: String, next: String) throws {
        try writing(path) {
            guard (try? read(path)) == expected else { throw TagRenameError.editedMeanwhile }
            _ = try save(next, to: path, base: expected)
        }
    }

    /// Moves a definition note, never over an existing file.
    private func moveDefinition(from: String, to: String) throws {
        let target = url(for: to)
        guard !FileManager.default.fileExists(atPath: target.path) else { throw TagRenameError.occupied }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writing(from, to) { try FileManager.default.moveItem(at: url(for: from), to: target) }
        Vault.wrote(url(for: from))
        Vault.wrote(target)
        // What the type's notes hide follows its tag. The rename has landed
        // by now, so a settings file that can't be read never undoes it.
        try? HiddenNoteFields.typeRenamed(from: Self.definedTag(at: from), to: Self.definedTag(at: to), root: root)
    }

    /// The folded tag a definition note at `path` (`tags/<tag>.md`) defines.
    private static func definedTag(at path: String) -> String {
        NoteType.fold(String((path as NSString).deletingPathExtension.dropFirst("tags/".count)))
    }

    /// Applies a plan: note rewrites first, then `.base` files, then the
    /// definition moves, so a moved definition already carries its
    /// rewritten references. Returns what landed, for Undo.
    func applyTagRename(_ plan: TagRenamePlan) -> (outcome: TagRenameOutcome, log: TagRenameLog) {
        var outcome = TagRenameOutcome(), log = TagRenameLog()
        for write in plan.writes {
            do { try rewrite(write.path, expected: write.before, next: write.after); log.writes.append(write) }
            catch { outcome.failures.append("\(write.path): \(TagRenameError.message(error))") }
        }
        for write in plan.baseWrites {
            do { try rewrite(write.path, expected: write.before, next: write.after); log.baseWrites.append(write) }
            catch { outcome.failures.append("\(write.path): \(TagRenameError.message(error))") }
        }
        for move in plan.moves {
            do { try moveDefinition(from: move.from, to: move.to); log.moves.append(move) }
            catch { outcome.failures.append("\(move.from): \(TagRenameError.message(error))") }
        }
        outcome.changed = log.writes.count
        return (outcome, log)
    }

    /// Puts back what an apply did, in reverse: moves, then bases, then
    /// notes. A note edited since keeps its newer content.
    func undoTagRename(_ log: TagRenameLog) -> TagRenameOutcome {
        var outcome = TagRenameOutcome()
        for move in log.moves.reversed() {
            do { try moveDefinition(from: move.to, to: move.from) } catch { outcome.failures.append("\(move.to): \(TagRenameError.message(error))") }
        }
        for write in log.baseWrites {
            do { try rewrite(write.path, expected: write.after, next: write.before) } catch { outcome.failures.append("\(write.path): \(TagRenameError.message(error))") }
        }
        for write in log.writes {
            do { try rewrite(write.path, expected: write.after, next: write.before); outcome.changed += 1 }
            catch { outcome.failures.append("\(write.path): \(TagRenameError.message(error))") }
        }
        return outcome
    }
}

enum TagRenameError: Error {
    case editedMeanwhile, occupied

    static func message(_ error: Error) -> String {
        switch error as? TagRenameError {
        case .editedMeanwhile: "was edited in the meantime"
        case .occupied: "a note is already at the new path"
        case nil: error.localizedDescription
        }
    }
}
