import Foundation

// Vault v2: Note, Folder, Type. The same rules the Tauri app keeps in
// packages/core/src/tags (tag-type.ts, type-folder.ts), read straight from the
// vault so they hold where there is no index (a widget, the share sheet):
//
// - A type is a tag with a definition note at `tags/<name>.md` whose
//   frontmatter says `kore: tag` (the older `lore: tag` still reads). Its
//   `properties:` are the type's fields, `icon:` its glyph (an emoji or
//   `icon:<symbol>`), `folder:` its home: new notes of the type are born
//   there, `…/{title}` giving each note a folder of its own. Existing notes
//   never move by themselves.
// - A note's type is a typed tag it is a member of (`TagMembership`). A
//   `#tag` in its prose stays a tag.

/// A type: a tag with a definition note.
struct NoteType: Identifiable, Hashable, Sendable {
    /// The type with only `properties` (a view's shown fields).
    func showing(_ properties: [SchemaProperty]) -> NoteType {
        var type = self
        type.properties = properties
        return type
    }

    /// The tag as the definition's path names it (`person`, `type/person`).
    let tag: String
    /// Folded: lower-cased, NFC, no `#`.
    let key: String
    /// `icon:` on the definition: an emoji, or `icon:<name>`.
    let icon: String?
    /// `folder:` on the definition, graph-relative, maybe ending `/{title}`.
    let folder: String?
    /// `description:` on the definition, when it has one.
    let summary: String?
    private(set) var properties: [SchemaProperty]
    /// The definition note's path.
    let path: String
    /// `extends:`, folded: the types this one builds on.
    var parents: [String] = []
    /// `views:`, its saved views in tab order; the first is the one it opens on.
    var views: [SavedView] = []

    var id: String { key }

    static let titleSegment = "{title}"

    /// "Person" for `person` or `type/person`: the last segment, first letter up.
    var name: String {
        let last = tag.split(separator: "/").last.map(String.init) ?? tag
        return last.prefix(1).uppercased() + last.dropFirst()
    }

    /// What a note of it is: its description, or "An expedition.".
    var about: String { summary ?? "\(name.lowercased().withArticle)." }

    /// One note per folder (`Active/Projects/{title}`).
    var isFolderNoteHome: Bool { folder?.split(separator: "/").last == Substring(Self.titleSegment) }

    /// The folder part of the home, without a trailing `{title}`.
    var homeFolder: String? {
        guard let folder else { return nil }
        return isFolderNoteHome ? folder.split(separator: "/").dropLast().joined(separator: "/") : folder
    }

    /// The folder a new note titled `stem` of this type is created in.
    func folder(forNew stem: String) -> String {
        guard let home = homeFolder else { return "" }
        return isFolderNoteHome ? (home.isEmpty ? stem : home + "/" + stem) : home
    }

    /// Whether a note in `folder` sits where the type keeps its notes: its
    /// home or any folder under it (a project in a folder of its own). A
    /// `{title}` home asks for that folder.
    func holds(folder noteFolder: String) -> Bool {
        guard let home = homeFolder else { return true }
        let place = NoteType.fold(noteFolder), base = NoteType.fold(home)
        if place.hasPrefix(base + "/") { return true }
        return isFolderNoteHome ? base.isEmpty && !place.isEmpty : place == base
    }

    /// The type whose home a note in `folder` could move to: none when it
    /// already sits in the home of any of its types.
    static func home(of types: [NoteType], outside folder: String) -> NoteType? {
        let homed = types.filter { $0.homeFolder != nil }
        return homed.contains { $0.holds(folder: folder) } ? nil : homed.first
    }

    /// The Kore glyph asset for a symbol icon (`icon:users-group` → `Sym-users-group`).
    var symbol: String? {
        shownIcon.flatMap(Self.asset(ofIcon:))
    }

    /// The asset a stored icon names, nil for an emoji.
    static func asset(ofIcon icon: String) -> String? {
        icon.hasPrefix("icon:") ? "Sym-" + icon.dropFirst(5) : nil
    }

    /// An emoji icon.
    var glyph: String? {
        guard let shownIcon, !shownIcon.hasPrefix("icon:"), !shownIcon.isEmpty else { return nil }
        return shownIcon
    }

    /// The icon the type is drawn with: the one its definition names, else
    /// the logo of the service it is named after.
    var shownIcon: String? { icon ?? Self.logo(forKey: key) }

    /// The logo a type named after a service carries while its definition
    /// names no icon. The whole tag counts: `work/x` is not the X type.
    static func logo(forKey key: String) -> String? {
        switch key {
        case "x", "type/x": "icon:x"
        case "readwise", "type/readwise": "icon:readwise"
        default: nil
        }
    }

    static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).precomposedStringWithCanonicalMapping.lowercased()
    }
}

extension Vault {
    /// Every type in the vault, in its order (`TypeOrder`). Reads `tags/` (a few small files).
    func noteTypes() -> [NoteType] {
        let base = root.appendingPathComponent("tags", isDirectory: true)
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        let basePath = base.standardizedFileURL.path
        var raw: [(tag: String, path: String, map: [String: Any])] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let yaml = NoteText.splitFrontmatter(text.replacingOccurrences(of: "\r\n", with: "\n")).0 else { continue }
            let map = TypeYAML.parse(yaml)
            let marker = (map["kore"] as? String) ?? (map["lore"] as? String)
            guard marker == "tag" else { continue }
            let relative = String(url.standardizedFileURL.deletingPathExtension().path.dropFirst(basePath.count + 1))
            raw.append((relative, "tags/" + relative + ".md", map))
        }
        let byKey = Dictionary(raw.map { (NoteType.fold($0.tag), $0) }, uniquingKeysWith: { a, _ in a })
        // `extends:` carries a parent's fields over, the child's own first.
        func properties(_ key: String, seen: Set<String>) -> [SchemaProperty] {
            guard let entry = byKey[key], !seen.contains(key) else { return [] }
            var own = Self.schemaProperties(entry.map["properties"])
            for parent in TypeDefinition.storedParents(entry.map) {
                for property in properties(parent, seen: seen.union([key])) where !own.contains(where: { $0.key == property.key }) {
                    own.append(property)
                }
            }
            return own
        }
        let types = raw.map { entry in
            let key = NoteType.fold(entry.tag)
            let folder = (entry.map["folder"] as? String).flatMap(Self.typeFolder)
            return NoteType(tag: entry.tag, key: key, icon: (entry.map["icon"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                            folder: folder, summary: entry.map["description"] as? String,
                            properties: properties(key, seen: []), path: entry.path,
                            parents: TypeDefinition.storedParents(entry.map),
                            views: TypeViews.parse(entry.map["views"]))
        }
        return TypeOrder.sorted(types, by: TypeOrder.load(root: root))
    }

    /// A `folder:` value as core's `parseTypeFolder` reads it.
    static func typeFolder(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, !trimmed.contains("\\") else { return nil }
        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        for (i, s) in segments.enumerated() {
            if s.isEmpty || s == "." || s == ".." { return nil }
            if s.contains("{"), !(s == Substring(NoteType.titleSegment) && i == segments.count - 1) { return nil }
        }
        return trimmed
    }

    private static func schemaProperties(_ value: Any?) -> [SchemaProperty] {
        var claimed = Set<String>()
        return ((value as? [Any]) ?? []).compactMap { item in
            guard let map = item as? [String: Any], let key = map["key"] as? String, let type = map["type"] as? String,
                  !key.isEmpty, !NoteField.reserved.contains(key), !claimed.contains(key) else { return nil }
            claimed.insert(key)
            let options = (map["options"] as? [Any])?.compactMap { $0 as? String } ?? []
            return SchemaProperty(name: (map["name"] as? String) ?? key, key: key, type: type, options: options, target: map["target"] as? String,
                                  colors: (map["colors"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String })
        }
    }

    /// What each tag among `tags` declares, in order. One with no definition
    /// of its own takes its nearest defined ancestor's, as core does.
    func tagSchemas(for tags: [String]) -> [TagSchema] {
        guard !tags.isEmpty else { return [] }
        let types = Dictionary(noteTypes().map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return tags.compactMap { tag in
            TagCount.prefixes(NoteType.fold(tag)).reversed().lazy.compactMap { types[$0] }.first
                .map { TagSchema(tag: tag, icon: $0.icon, properties: $0.properties) }
        }
    }

    /// The tags a note is a member of, folded, in order: its frontmatter
    /// `tags:`, then those of a tags-only first or last paragraph.
    static func typedTags(_ text: String) -> [String] {
        IndexedNote(path: "", source: text, layout: .standard).tags.filter(\.isMember).map(\.key)
    }

    /// A new note of `type` titled `title`: `tags: [type]` in the frontmatter,
    /// in the type's home (its own folder under a `{title}` home), with the
    /// type's starting values and its template's text. Returns its path.
    /// `values` (a board lane's, a calendar day's) come last and win; the
    /// whole note is written once, so a failure leaves no half-made note.
    func createNote(of type: NoteType, titled title: String, in folder: String? = nil, members: [String]? = nil,
                    values: [String: FrontmatterValue] = [:], besides reserved: Set<String> = []) throws -> String {
        let note = newNote(of: type, titled: title, in: folder, members: members, values: values, besides: reserved)
        return try writeNewNote(note.text, named: note.name, in: note.folder, besides: reserved)
    }

    /// That note before it is written. `reserved` are the paths of notes that
    /// have no file yet: a folder per note keeps clear of theirs too.
    func newNote(of type: NoteType, titled title: String = "Untitled", in folder: String? = nil, members: [String]? = nil,
                 values: [String: FrontmatterValue] = [:], besides reserved: Set<String> = []) -> NewNote {
        let trimmed = title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        var stem = trimmed.isEmpty ? "Untitled" : trimmed
        // A folder per note: the folder and the file take the next free name
        // together ("Untitled 2/Untitled 2.md"), as Tauri's probe does, so a
        // second note never lands inside the first one's folder.
        if folder == nil, type.isFolderNoteHome {
            var n = 1
            let base = stem
            func isTaken(_ home: String) -> Bool {
                FileManager.default.fileExists(atPath: url(for: home).path) || reserved.contains { $0.hasPrefix(home + "/") }
            }
            while isTaken(type.folder(forNew: stem)) {
                n += 1
                stem = "\(base) \(n)"
            }
        }
        let place = folder ?? type.folder(forNew: stem)
        var typed = NoteText.settingProperty(Self.newNoteText(title: stem), key: "tags", value: .list([type.tag]))
        for field in startingFields(for: type.tag, members: members) { typed = NoteText.settingProperty(typed, key: field.key, value: field.value) }
        let body = startingBody(of: type, titled: trimmed == "Untitled" ? "" : trimmed)
        if !body.isEmpty { typed += (typed.hasSuffix("\n") ? "\n" : "\n\n") + body + "\n" }
        typed = values.keys.sorted().reduce(typed) { NoteText.settingProperty($0, key: $1, value: values[$1]) }
        return NewNote(text: typed, name: stem, folder: place)
    }
}

/// The small part of YAML frontmatter Kore writes: block and flow maps and
/// lists of scalars, nested by indentation. Enough to read a definition's
/// `properties:`; anything else reads as a plain string.
enum TypeYAML {
    static func parse(_ text: String) -> [String: Any] {
        let lines = inlineBlockScalars(text).components(separatedBy: "\n").map { line -> (Int, String) in
            let indent = line.prefix { $0 == " " }.count
            return (indent, String(line.dropFirst(indent)))
        }.filter { !$0.1.trimmingCharacters(in: .whitespaces).isEmpty && !$0.1.hasPrefix("#") }
        var i = 0
        return (block(lines, &i, indent: 0) as? [String: Any]) ?? [:]
    }

    /// A map or a list starting at `i`, made of the lines indented `indent` or more.
    private static func block(_ lines: [(Int, String)], _ i: inout Int, indent: Int) -> Any {
        guard i < lines.count else { return [String: Any]() }
        let start = lines[i].0
        if lines[i].1.hasPrefix("- ") || lines[i].1 == "-" {
            var list: [Any] = []
            while i < lines.count, lines[i].0 == start, lines[i].1.hasPrefix("- ") || lines[i].1 == "-" {
                let rest = lines[i].1 == "-" ? "" : String(lines[i].1.dropFirst(2))
                if rest.isEmpty {
                    i += 1
                    list.append(i < lines.count && lines[i].0 > start ? block(lines, &i, indent: lines[i].0) : "")
                } else if !rest.hasPrefix("{"), let colon = keyColon(rest) {
                    // `- key: value` opens a map whose other keys sit under `key`.
                    var map: [String: Any] = [:]
                    let inner = start + 2
                    entry(String(rest[..<colon]), String(rest[rest.index(after: colon)...]), lines, &i, indent: inner, into: &map)
                    while i < lines.count, lines[i].0 == inner, !lines[i].1.hasPrefix("- "), let c = keyColon(lines[i].1) {
                        let line = lines[i].1
                        entry(String(line[..<c]), String(line[line.index(after: c)...]), lines, &i, indent: inner, into: &map)
                    }
                    list.append(map)
                } else {
                    list.append(scalar(rest))
                    i += 1
                }
            }
            return list
        }
        var map: [String: Any] = [:]
        while i < lines.count, lines[i].0 == start, let c = keyColon(lines[i].1) {
            let line = lines[i].1
            entry(String(line[..<c]), String(line[line.index(after: c)...]), lines, &i, indent: start, into: &map)
        }
        // A line this block cannot read is skipped so parsing moves on.
        if i < lines.count, lines[i].0 > indent, keyColon(lines[i].1) == nil, !lines[i].1.hasPrefix("- ") { i += 1 }
        return map
    }

    /// `key: value` at line `i`; an empty value takes the deeper block below.
    private static func entry(_ rawKey: String, _ rawValue: String, _ lines: [(Int, String)], _ i: inout Int, indent: Int, into map: inout [String: Any]) {
        let key = unquote(rawKey.trimmingCharacters(in: .whitespaces))
        let value = rawValue.trimmingCharacters(in: .whitespaces)
        i += 1
        if value.isEmpty {
            // A list may sit at the key's own indent (`key:\n- a`).
            if i < lines.count, lines[i].0 > indent || (lines[i].0 == indent && lines[i].1.hasPrefix("- ")) {
                map[key] = block(lines, &i, indent: lines[i].0)
            } else {
                map[key] = ""
            }
        } else {
            map[key] = scalar(value)
        }
    }

    /// Where `key:` ends in a line, outside quotes and brackets.
    static func keyColon(_ line: String) -> String.Index? {
        var quote: Character?
        var idx = line.startIndex
        while idx < line.endIndex {
            let c = line[idx]
            if let q = quote { if c == q { quote = nil } }
            else if c == "\"" || c == "'" { quote = c }
            else if c == "[" || c == "{" { return nil }
            else if c == ":" {
                let next = line.index(after: idx)
                if next == line.endIndex || line[next] == " " { return idx }
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    static func scalar(_ raw: String) -> Any {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if let hash = s.range(of: " #"), !s.hasPrefix("\""), !s.hasPrefix("'") { s = String(s[..<hash.lowerBound]) }
        if s.hasPrefix("[["), s.hasSuffix("]]") { return s }
        if s.hasPrefix("["), s.hasSuffix("]") { return split(String(s.dropFirst().dropLast())).map(scalar) }
        if s.hasPrefix("{"), s.hasSuffix("}") {
            var map: [String: Any] = [:]
            for part in split(String(s.dropFirst().dropLast())) {
                guard let c = keyColon(part) else { continue }
                map[unquote(String(part[..<c]).trimmingCharacters(in: .whitespaces))] = scalar(String(part[part.index(after: c)...]))
            }
            return map
        }
        let lower = s.lowercased()
        if lower == "true" { return true }
        if lower == "false" { return false }
        if s.hasPrefix("\"") || s.hasPrefix("'") { return unquote(s) }
        if let n = Double(s), n.isFinite { return n }
        return s
    }

    /// Splits a flow collection's inside on its top-level commas.
    static func split(_ s: String) -> [String] {
        var parts: [String] = [], current = "", depth = 0
        var quote: Character?
        for c in s {
            if let q = quote { if c == q { quote = nil } }
            else if c == "\"" || c == "'" { quote = c }
            else if c == "[" || c == "{" { depth += 1 }
            else if c == "]" || c == "}" { depth -= 1 }
            else if c == ",", depth == 0 {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                continue
            }
            current.append(c)
        }
        let last = current.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { parts.append(last) }
        return parts
    }

    static func unquote(_ s: String) -> String {
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") { return unescape(String(s.dropFirst().dropLast())) }
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") { return String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") }
        return s
    }

    /// A double-quoted scalar's escapes, as YAML reads them; an unknown
    /// escape keeps its backslash.
    static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = "", escaping = false
        for c in s {
            if escaping {
                switch c {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "0": out.append("\0")
                case "\"", "\\", "/": out.append(c)
                default: out.append("\\"); out.append(c)
                }
                escaping = false
            } else if c == "\\" {
                escaping = true
            } else {
                out.append(c)
            }
        }
        if escaping { out.append("\\") }
        return out
    }

    // MARK: Block scalars

    private static let blockHeader = try! NSRegularExpression(pattern: #"^([|>])([1-9]?)([+-]?)([1-9]?)\s*(#.*)?$"#)

    /// Rewrites every `key: |` / `key: >` block scalar (and `- |` in a
    /// list) as one double-quoted line holding the text YAML reads from it:
    /// literal or folded, with its chomping and indentation indicators. The
    /// line reader after it then needs no notion of blocks.
    static func inlineBlockScalars(_ text: String) -> String {
        guard text.contains("|") || text.contains(">") else { return text }
        let lines = text.components(separatedBy: "\n")
        var out: [String] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let indent = line.prefix { $0 == " " }.count
            let body = String(line.dropFirst(indent))
            var head = body, prefix = ""
            if body.hasPrefix("- ") { prefix = "- "; head = String(body.dropFirst(2)) }
            var valueStart = head.startIndex
            if let colon = keyColon(head) { valueStart = head.index(after: colon) } else if prefix.isEmpty { out.append(line); i += 1; continue }
            let value = head[valueStart...].trimmingCharacters(in: .whitespaces)
            let ns = value as NSString
            guard let m = blockHeader.firstMatch(in: value, range: NSRange(location: 0, length: ns.length)) else { out.append(line); i += 1; continue }
            let folded = ns.substring(with: m.range(at: 1)) == ">"
            let digit = ns.substring(with: m.range(at: 2)) + ns.substring(with: m.range(at: 4))
            let chomp = ns.substring(with: m.range(at: 3))
            // The block's lines: deeper than the header line, or blank.
            var j = i + 1
            var contentIndent = Int(digit).map { indent + $0 }
            var block: [String] = []
            while j < lines.count {
                let l = lines[j]
                let lIndent = l.prefix { $0 == " " }.count
                let blank = l.trimmingCharacters(in: .whitespaces).isEmpty
                if blank { block.append(""); j += 1; continue }
                if contentIndent == nil { contentIndent = lIndent }
                guard let ci = contentIndent, lIndent >= ci, lIndent > indent else { break }
                block.append(String(l.dropFirst(ci)))
                j += 1
            }
            var trailing = 0
            while let last = block.last, last.isEmpty { block.removeLast(); trailing += 1 }
            var content = folded ? fold(block) : block.joined(separator: "\n")
            if !block.isEmpty {
                switch chomp {
                case "-": break
                case "+": content += String(repeating: "\n", count: trailing + 1)
                default: content += "\n"
                }
            } else if chomp == "+" {
                content = String(repeating: "\n", count: trailing)
            }
            let quoted = "\"" + content
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\t", with: "\\t") + "\""
            out.append(String(repeating: " ", count: indent) + prefix + String(head[..<valueStart]) + (valueStart == head.startIndex ? "" : " ") + quoted)
            // Blank lines the block swallowed past its end belong to what follows.
            i = j
        }
        return out.joined(separator: "\n")
    }

    /// A folded block's lines: a line break between two plain lines reads
    /// as a space, blank lines as breaks, more-indented lines keep theirs.
    private static func fold(_ lines: [String]) -> String {
        var out = "", previous: String?, blanks = 0
        for line in lines {
            if line.isEmpty { blanks += 1; continue }
            if let prev = previous {
                let literal = prev.hasPrefix(" ") || prev.hasPrefix("\t") || line.hasPrefix(" ") || line.hasPrefix("\t")
                if blanks > 0 { out += String(repeating: "\n", count: literal ? blanks + 1 : blanks) }
                else { out += literal ? "\n" : " " }
            } else {
                out += String(repeating: "\n", count: blanks)
            }
            out += line
            previous = line
            blanks = 0
        }
        return out
    }
}

extension [NoteType] {
    /// The types that build on `key` (`extends:`), directly or further down,
    /// by key and without `key` itself. A loop is walked once
    /// (tag-inheritance.ts `tagDescendants`).
    func building(on key: String) -> [String] {
        var found = Set<String>(), queue = [key]
        while let next = queue.popLast() {
            for type in self where type.parents.contains(next) && type.key != key && found.insert(type.key).inserted { queue.append(type.key) }
        }
        return found.sorted()
    }

    /// Their tags in words ("#tug, #ferry"), empty when none builds on `key`.
    func tagsBuilding(on key: String) -> String {
        building(on: key).map { child in "#\(first { $0.key == child }?.tag ?? child)" }.joined(separator: ", ")
    }

    /// Each type that builds on others, with all those it reaches.
    var bases: [String: [String]] {
        var bases: [String: [String]] = [:]
        for parent in Set(flatMap(\.parents)) {
            for child in building(on: parent) { bases[child, default: []].append(parent) }
        }
        return bases
    }
}

extension String {
    /// "A fact", "An idea": the word as a sentence starts with it.
    var withArticle: String { "\(first.map { "aeiou".contains($0) } == true ? "An" : "A") \(self)" }
}
