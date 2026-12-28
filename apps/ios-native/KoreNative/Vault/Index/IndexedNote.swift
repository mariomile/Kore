import Foundation

/// Everything the index keeps of one note: the Swift side of `parseNote` and
/// `buildIndexedNote` (packages/core/src/markdown/extract.ts and
/// indexing/indexed-note.ts). VaultIndexTests holds the two to the same
/// answers on one vault, so a rule changed there has to change here. Two
/// differences are meant: Obsidian's `[/]`, `[>]`, `[-]` and `[?]` are tasks
/// here, and a table's `[[Note\|words]]` is a link to `Note`.
struct IndexedNote {
    /// Raise when the same file would be read differently: the index rebuilds.
    static let projection = 5

    enum Kind: String, Sendable { case daily, note, template, tag }

    struct Link {
        var isWiki: Bool
        var target: String
        var key: String
        var pathKey: String?
        var from: Int
        var to: Int
        /// The property it is a value of, as written; nil for one in the text.
        var relation: String?
    }

    struct Tag {
        var name: String
        var key: String
        /// The note is one of these, rather than only mentioning it.
        var isMember: Bool
    }

    struct Claim: Equatable {
        var key: String
        var tier: Int
    }

    struct Task {
        var offset: Int
        var raw: String
        var text: String
        var checked: Bool
        /// How many list items it sits under.
        var depth: Int
        /// More than a line of a checklist: it has a person, an id, a date
        /// or a priority (`isListedTask`, packages/core/src/tasks/shared-task.ts).
        var isShared = false
        /// What was last said under it, when it is shared.
        var update: String?
    }

    struct Property: Equatable {
        var key: String
        var value: String
        var kind: String
    }

    struct Heading {
        var level: Int
        var text: String
        var isTopLevel: Bool
        var from: Int
    }

    let path: String
    let kind: Kind
    /// The day a daily note is for, `YYYY-MM-DD`.
    let day: String?
    let frontmatter: NoteFrontmatter
    let title: String
    let headings: [Heading]
    let links: [Link]
    let tags: [Tag]
    let aliases: [String]
    let claims: [Claim]
    let attachments: [String]
    /// Where the body names a file: its embeds, and Markdown links to files.
    let fileLinks: [Link]
    let tasks: [Task]
    let properties: [Property]
    let text: String
    let preview: String
    /// The file holds a sync's conflict markers: the note needs review.
    let hasConflict: Bool

    /// The note's first `# ` heading, named or not.
    var heading: String? { headings.first { $0.level == 1 && !$0.text.isEmpty }?.text }

    /// What lists, tasks, links and properties show of the note, all but its
    /// words: two reads with the same shape look the same everywhere else.
    var shape: Int {
        var hasher = Hasher()
        hasher.combine(title)
        hasher.combine(preview)
        hasher.combine(hasConflict)
        hasher.combine(aliases)
        hasher.combine(attachments)
        for tag in tags { hasher.combine(tag.key); hasher.combine(tag.isMember) }
        for task in tasks { hasher.combine(task.raw); hasher.combine(task.update) }
        for link in links { hasher.combine(link.target); hasher.combine(link.relation) }
        // Every field, also the ones that are no property: a reusable collection's rules are under `kore:`.
        for (key, value) in frontmatter.entries { hasher.combine(key); hasher.combine(value) }
        return hasher.finalize()
    }

    init(path: String, source: String, layout: NoteLayout) {
        let units = Array(source.utf16)
        let frontmatter = NoteFrontmatter(source)
        let reader = BodyReader(Array(units[frontmatter.bodyOffset...]), path: path, offset: frontmatter.bodyOffset)
        self.path = path
        self.frontmatter = frontmatter
        headings = reader.headings
        kind = layout.kind(of: path, definesTag: frontmatter.definesTag)
        day = layout.daily.day(of: path)

        // Title: `title:`, the first H1, a daily note's day, the file name.
        let firstHeading = reader.headings.first { $0.level == 1 && !$0.text.isEmpty }?.text
        let authored = frontmatter.title ?? firstHeading
        func isNamedByFile(_ heading: String) -> Bool {
            layout.naming.fileNameNamesNote(heading: heading, frontmatterTitle: frontmatter.title, path: path)
        }
        if let authored, !isNamedByFile(authored) { title = authored } else { title = day ?? TextRules.stem(path) }

        let wiki = Self.frontmatterLinks(units, upTo: frontmatter.bodyOffset) + reader.wikiLinks
        links = wiki.map { link in
            let reference = NoteReference.wiki(link.target)
            var link = link
            link.key = reference?.key ?? ""
            link.pathKey = reference?.path.map(TextRules.foldPath)
            return link
        } + reader.links.map { link in
            var link = link
            link.key = TextRules.lowercase(link.target)
            link.pathKey = NoteReference.markdown(link.target, in: path)?.path.map(TextRules.foldPath)
            return link
        }

        var members: Set<String> = []
        var tags: [Tag] = []
        var seen: Set<String> = []
        for name in frontmatter.tags {
            let key = TextRules.lowercase(name)
            members.insert(key)
            if seen.insert(key).inserted { tags.append(Tag(name: name, key: key, isMember: true)) }
        }
        members.formUnion(TagMembership.lineTags(reader.body))
        for name in reader.tags {
            let key = TextRules.lowercase(name)
            if seen.insert(key).inserted { tags.append(Tag(name: name, key: key, isMember: members.contains(key))) }
        }
        self.tags = tags

        aliases = Self.aliases(title: title, authored: frontmatter.aliases)
        var claims: [Claim] = []
        var claimed: Set<String> = []
        func claim(_ key: String, _ tier: Int) {
            if !key.isEmpty, claimed.insert(key).inserted { claims.append(Claim(key: key, tier: tier)) }
        }
        if !layout.isTemplate(path) {
            if let day, DailyLayout.isCalendarDay(day) { claim(day, 1) }
            if let firstHeading, isNamedByFile(firstHeading) { claim(TextRules.fold(firstHeading), 3) } else { claim(TextRules.fold(title), 2) }
            for alias in aliases { claim(TextRules.fold(alias), 3) }
            claim(TextRules.fold(TextRules.stem(path)), 4)
        }
        self.claims = claims

        var attachments: [String] = []
        for file in [frontmatter.coverAttachment].compactMap({ $0 }) + reader.attachments where !attachments.contains(file) { attachments.append(file) }
        self.attachments = attachments
        fileLinks = reader.fileLinks
        tasks = reader.tasks()
        properties = frontmatter.properties
        text = reader.text
        preview = reader.preview
        hasConflict = source.contains("<<<<<<< ") && NoteMerge.hasConflictMarkers(source)
    }

    // MARK: Names

    private static let embeddedLink = UnitPattern("\\[\\[([^\\[\\]\\n]*)\\]\\]")

    /// The authored aliases, the plain spelling of a title that holds links,
    /// and both halves of a `A // B` title (`projectNoteAliases`).
    private static func aliases(title: String, authored: [String]) -> [String] {
        var aliases = authored
        var claimed = Set(authored.map(TextRules.fold))
        for name in [title] + authored {
            let target = linkTarget(name)
            let key = TextRules.fold(target)
            if key.isEmpty || key == TextRules.fold(name) || claimed.contains(key)
                || target.unicodeScalars.contains(where: { "[]|\\\r\n".unicodeScalars.contains($0) }) { continue }
            claimed.insert(key)
            aliases.append(target)
        }
        let halves = subjects(title)
        if halves.count > 1 {
            for half in halves.map(TextRules.trim) where !half.isEmpty && claimed.insert(TextRules.fold(half)).inserted { aliases.append(half) }
        }
        return aliases
    }

    /// What `[[ ]]` has to hold to reach a title written with links in it.
    private static func linkTarget(_ title: String) -> String {
        guard title.utf8.contains(91) else { return title }
        let text = title as NSString
        var out = "", pos = 0, replaced = false
        for match in embeddedLink.all(text) {
            let parts = text.substring(with: match.range(at: 1)).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map { TextRules.trim(String($0)) }
            guard !parts[0].isEmpty else { continue }
            out += text.substring(with: NSRange(location: pos, length: match.range.location - pos))
            out += parts.count > 1 && !parts[1].isEmpty ? parts[1] : parts[0]
            pos = match.range.upperBound
            replaced = true
        }
        guard replaced else { return title }
        out += text.substring(from: pos)
        let safe = TextRules.string(TextRules.collapse(out.utf16.map { [91, 93, 124, 13, 10].contains($0) ? 32 : $0 }))
        return safe.isEmpty ? title : safe
    }

    /// Split at `//`, but not in `https://` or `///`.
    private static func subjects(_ title: String) -> [String] {
        let units = Array(title.utf16)
        var parts: [String] = []
        var start = 0, i = 0
        while i + 1 < units.count {
            if units[i] == 47, units[i + 1] == 47, i == 0 || (units[i - 1] != 58 && units[i - 1] != 47), i + 2 == units.count || units[i + 2] != 47 {
                parts.append(TextRules.string(units[start..<i]))
                i += 2
                start = i
            } else {
                i += 1
            }
        }
        return parts + [TextRules.string(units[start...])]
    }

    // MARK: Links in the frontmatter

    private static let frontmatterLink = UnitPattern("\\[\\[([^\\[\\]|\\r\\n]+)(\\|[^\\[\\]\\r\\n]*)?\\]\\]")

    private static func frontmatterLinks(_ units: [UInt16], upTo end: Int) -> [Link] {
        guard end > 0, units[..<end].contains(91) else { return [] }
        let header = NSString(units: units[..<end])
        let relations = FrontmatterRelations(header)
        return frontmatterLink.all(header).compactMap { match in
            let target = TextRules.trim(header.substring(with: match.range(at: 1)))
            guard !target.isEmpty else { return nil }
            return Link(isWiki: true, target: target, key: "", from: match.range.location, to: match.range.upperBound,
                        relation: relations.key(at: match.range.location))
        }
    }
}

/// Which property each line of a note's frontmatter belongs to
/// (core's `frontmatterKeyAt`): its own, or the one over it for a list's
/// items and indented lines.
private struct FrontmatterRelations {
    private var lines: [(from: Int, key: String?)] = []
    private static let key = UnitPattern("^(?:\"([^\"\\r\\n]+)\"|'([^'\\r\\n]+)'|([^\\s#'\"\\-:][^:\\r\\n]*?))\\s*:(?:\\s|$)")

    init(_ header: NSString) {
        var from = 0
        var current: String?
        for line in header.components(separatedBy: "\n") {
            let words = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let match = Self.key.first(words as NSString) {
                let name = (1...3).map(match.range(at:)).first { $0.location != NSNotFound && $0.length > 0 }
                let key = name.map { TextRules.trim((words as NSString).substring(with: $0)) }
                current = key?.isEmpty == false ? key : nil
            } else if words == "---" || words.first.map({ !" \t-".contains($0) }) == true {
                current = nil
            }
            lines.append((from, current))
            from += line.utf16.count + 1
        }
    }

    func key(at index: Int) -> String? { lines.last { $0.from <= index }?.key }
}

extension MarkdownNode {
    /// `[text](href "title")`; a `[text][reference]` link is left as text.
    static let inlineLink = UnitPattern(
        "^(!?)\\[([^\\]]*)\\]\\(" + UnitPattern.space + "*(<[^>]*>|" + UnitPattern.notSpace + "]+?)(?:" + UnitPattern.space
            + "+(?:\"[^\"]*\"|'[^']*'|\\([^)]*\\)))?" + UnitPattern.space + "*\\)\\z")
}

/// One walk over a note's body that gathers all the index wants of it.
private struct BodyReader {
    let units: [UInt16]
    let path: String
    let offset: Int
    private(set) var headings: [IndexedNote.Heading] = []
    private(set) var wikiLinks: [IndexedNote.Link] = []
    private(set) var links: [IndexedNote.Link] = []
    private(set) var attachments: [String] = []
    private(set) var fileLinks: [IndexedNote.Link] = []
    private(set) var tags: [String] = []
    private(set) var text = ""
    private(set) var preview = ""

    private struct TaskNode {
        var from: Int
        var to: Int
        /// The lines of the items it is nested in, outermost first.
        var depth: Int
    }

    private var taskNodes: [TaskNode] = []
    private var cuts: [TextSpan] = []
    private var literals: [TextSpan] = []
    private var tagless: [TextSpan] = []
    private var embeds: [TextSpan] = []
    private var previewNoise: [TextSpan] = []
    private var previewHeadings: [TextSpan] = []
    private var tables: [MarkdownNode] = []
    private var plain: PlainText

    var body: String { TextRules.string(units) }

    init(_ units: [UInt16], path: String, offset: Int) {
        self.units = units
        self.path = path
        self.offset = offset
        plain = PlainText(units, cuts: [], literals: [])
        let tree = MarkdownNode.parse(units)
        for node in tree.children { visit(node, in: [tree]) }
        tags = TextRules.tags(in: units[...]).filter { tag in !isTagless(tag.from) }.map(\.name)
        cuts += BlockIDs.spans(units)
        plain = PlainText(units, cuts: cuts, literals: literals)
        text = words()
        preview = PreviewText.make(units, noise: cuts + previewNoise, headings: previewHeadings, tables: tables, literals: literals)
    }

    private func isTagless(_ index: Int) -> Bool { tagless.contains { index >= $0.from && index < $0.to } }

    private func slice(_ from: Int, _ to: Int) -> String { TextRules.string(units[from..<to]) }

    private mutating func visit(_ node: MarkdownNode, in ancestors: [MarkdownNode]) {
        let span = TextSpan(from: node.from, to: node.to)
        if let cut = PlainText.markup(node) { cuts.append(cut) }
        if let noise = PreviewText.noise(node, units) { previewNoise.append(noise) }
        switch node.kind {
        case .task: addTask(node, ancestors)
        case .inlineCode, .fencedCode, .codeBlock:
            tagless.append(span)
            literals.append(span)
        case .url: tagless.append(span)
        case .comment:
            if let words = EmbedSnapshot.words(slice(node.from, node.to)) {
                embeds.append(TextSpan(from: node.from, to: node.to, text: Array(words.utf16)))
            }
        case .table: tables.append(node)
        case .wikilink, .wikiEmbed:
            tagless.append(span)
            addWikiLink(node)
            return
        case .link, .image: addLink(node)
        default: break
        }
        if let level = node.kind.headingLevel {
            if level == 1 { previewNoise.append(span) } else { previewHeadings.append(span) }
            // Markdown reads a conflict's first side, over its `=======`, as an underlined heading.
            let text = headingText(node)
            if !(node.kind == .setextHeading1 && text.hasPrefix("<<<<<<< ")) {
                headings.append(.init(level: level, text: text, isTopLevel: ancestors.count == 1, from: node.from + offset))
            }
        }
        if node.children.isEmpty { return }
        let ancestors = ancestors + [node]
        for child in node.children { visit(child, in: ancestors) }
    }

    private func headingText(_ node: MarkdownNode) -> String {
        var raw = units[node.from..<node.to]
        if let newline = raw.firstIndex(of: 10) {
            return TextRules.unescape(TextRules.trim(TextRules.string(raw[..<newline])))
        }
        let blank = { (unit: UInt16) in unit == 32 || unit == 9 }
        let hashes = raw.prefix(6).prefix { $0 == 35 }.count
        if hashes > 0 { raw = raw.dropFirst(hashes).drop(while: blank) }
        while let last = raw.last, blank(last) { raw.removeLast() }
        while raw.last == 35 { raw.removeLast() }
        while let last = raw.last, blank(last) { raw.removeLast() }
        return TextRules.unescape(TextRules.trim(TextRules.string(raw)))
    }

    private mutating func addWikiLink(_ node: MarkdownNode) {
        let start = node.kind == .wikiEmbed ? node.from + 1 : node.from
        let inner = units[(start + 2)..<(node.to - 2)]
        let pipe = inner.firstIndex(of: 124)
        var name = inner[..<(pipe ?? inner.endIndex)]
        if pipe != nil, name.last == 92 { name.removeLast() }
        let target = TextRules.unescape(TextRules.trim(TextRules.string(name)))
        if node.kind == .wikilink { previewNoise += PlainText.hiddenHalf(node, units) }
        let link = IndexedNote.Link(isWiki: true, target: target, key: "", from: start + offset, to: node.to + offset)
        if node.kind == .wikiEmbed, let file = NoteReference.embeddedAttachment(target) {
            attachments.append(file)
            fileLinks.append(link)
        } else {
            wikiLinks.append(link)
        }
    }

    private mutating func addLink(_ node: MarkdownNode) {
        let raw = NSString(units: units[node.from..<node.to])
        guard let match = MarkdownNode.inlineLink.first(raw) else { return }
        var href = raw.substring(with: match.range(at: 3)).unicodeScalars[...]
        if href.first == "<" { href.removeFirst() }
        if href.last == ">" { href.removeLast() }
        let files = NoteReference.attachments(String(href), in: path)
        let link = IndexedNote.Link(isWiki: false, target: String(href), key: "", from: node.from + offset, to: node.to + offset)
        if files.isEmpty {
            links.append(link)
        } else {
            attachments += files
            fileLinks.append(link)
        }
    }

    // MARK: Tasks

    /// A checkbox counts in a bulleted list, not a numbered one.
    private mutating func addTask(_ node: MarkdownNode, _ ancestors: [MarkdownNode]) {
        guard ancestors.count >= 2, let item = ancestors.last, item.kind == .listItem, ancestors[ancestors.count - 2].kind == .bulletList,
              item.children.first?.kind == .listMark else { return }
        let depth = ancestors.dropLast().reduce(0) { $0 + ($1.kind == .listItem ? 1 : 0) }
        taskNodes.append(TaskNode(from: node.from, to: node.to, depth: depth))
    }

    func tasks() -> [IndexedNote.Task] {
        lazy var source = body as NSString
        return taskNodes.compactMap { node in
            let marker = slice(node.from, min(node.from + 3, units.count))
            guard marker.range(of: TaskMarks.box, options: .regularExpression) != nil else { return nil }
            let end = units[node.from...].firstIndex(of: 10) ?? units.count
            let raw = slice(node.from, end), stamps = TaskStamps(raw)
            // Only an agent or the user's answer to one signs a comment.
            let isAgents = stamps.id != nil || stamps.assignee != nil
            return .init(
                offset: node.from + offset, raw: raw, text: plain.string(node.from, end),
                checked: TaskMarks.closed(in: marker), depth: node.depth,
                isShared: stamps.lists(raw),
                update: isAgents ? TaskThread(at: node.from, in: source).comments.last?.text : nil)
        }
    }

    // MARK: Words

    /// The whole body without markup; a saved post reads as its words.
    private func words() -> String {
        if embeds.isEmpty { return plain.string(0, units.count) }
        var parts: [[UInt16]] = []
        var pos = 0
        for embed in embeds {
            parts += [plain(pos, embed.from), embed.text]
            pos = embed.to
        }
        parts.append(plain(pos, units.count))
        return TextRules.string(TextRules.collapse(Array(parts.filter { !$0.isEmpty }.joined(separator: [32]))))
    }
}
