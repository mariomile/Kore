import Foundation

/// Everything the index keeps of one note: the Swift side of `parseNote` and
/// `buildIndexedNote` (packages/core/src/markdown/extract.ts and
/// indexing/indexed-note.ts). VaultIndexTests holds the two to the same
/// answers on one vault, so a rule changed there has to change here.
struct IndexedNote {
    /// Raise when the same file would be read differently: the index rebuilds.
    static let projection = 1

    enum Kind: String, Sendable { case daily, note, template, tag }

    struct Link {
        var isWiki: Bool
        var target: String
        var key: String
        var pathKey: String?
        var alias: String?
        /// The frontmatter key it is written under.
        var relation: String?
        var from: Int
        var to: Int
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
        var breadcrumbs: [String]
        var checked: Bool
        var dueDate: String?
        var dueTime: String?
        var section: String?
        var tags: [String]
        /// How many list items it sits under.
        var depth: Int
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
    let tasks: [Task]
    let properties: [Property]
    let text: String
    let preview: String

    /// The note's first `# ` heading, named or not.
    var heading: String? { headings.first { $0.level == 1 && !$0.text.isEmpty }?.text }

    /// What lists, tasks, links and properties show of the note, all but its
    /// words: two reads with the same shape look the same everywhere else.
    var shape: Int {
        var hasher = Hasher()
        hasher.combine(title)
        hasher.combine(preview)
        hasher.combine(frontmatter.pin.isPinned)
        hasher.combine(aliases)
        hasher.combine(attachments)
        for tag in tags { hasher.combine(tag.key); hasher.combine(tag.isMember) }
        for task in tasks { hasher.combine(task.raw); hasher.combine(task.section); hasher.combine(task.breadcrumbs) }
        for link in links { hasher.combine(link.target); hasher.combine(link.alias); hasher.combine(link.relation) }
        for property in properties { hasher.combine(property.key); hasher.combine(property.value) }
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
        tasks = reader.tasks(links: wiki)
        properties = frontmatter.properties
        text = reader.text
        preview = reader.preview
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
    private static let frontmatterKey = UnitPattern(
        "^(?:\"([^\"\\r\\n]+)\"|'([^'\\r\\n]+)'|(" + UnitPattern.notSpace + "#'\"\\-:][^:\\r\\n]*?))" + UnitPattern.space + "*:(?:" + UnitPattern.space + "|\\z)")

    private static func frontmatterLinks(_ units: [UInt16], upTo end: Int) -> [Link] {
        guard end > 0, units[..<end].contains(91) else { return [] }
        let header = NSString(units: units[..<end])
        return frontmatterLink.all(header).compactMap { match in
            let target = TextRules.trim(header.substring(with: match.range(at: 1)))
            guard !target.isEmpty else { return nil }
            let alias = match.range(at: 2).location == NSNotFound ? nil : String(header.substring(with: match.range(at: 2)).dropFirst())
            return Link(isWiki: true, target: target, key: "", alias: alias, relation: relation(units[..<end], at: match.range.location),
                        from: match.range.location, to: match.range.upperBound)
        }
    }

    /// The key the line at `index` sits under, up through list items.
    private static func relation(_ header: ArraySlice<UInt16>, at index: Int) -> String? {
        var start = index
        while start > 0, header[start - 1] != 10 { start -= 1 }
        while true {
            var end = header[start...].firstIndex(of: 10) ?? header.endIndex
            if end > start, header[end - 1] == 13 { end -= 1 }
            let line = NSString(units: header[start..<end])
            if line == "---" { return nil }
            if let match = frontmatterKey.first(line) {
                let group = (1...3).first { match.range(at: $0).location != NSNotFound } ?? 3
                let key = TextRules.trim(line.substring(with: match.range(at: group)))
                return key.isEmpty ? nil : key
            }
            if end > start, !Unit.isWhite(Int(header[start])), header[start] != 45 { return nil }
            if start == 0 { return nil }
            start -= 1
            while start > 0, header[start - 1] != 10 { start -= 1 }
        }
    }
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
    private(set) var tags: [String] = []
    private(set) var text = ""
    private(set) var preview = ""

    private struct TaskNode {
        var from: Int
        var to: Int
        /// The lines of the items it is nested in, outermost first.
        var leads: [TextSpan]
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
        if node.kind.isMark || node.kind == .url || node.kind == .codeInfo || node.kind == .taskMarker {
            cuts.append(span)
        } else if node.kind == .horizontalRule || node.kind == .tableDelimiter {
            cuts.append(TextSpan(from: node.from, to: node.to, text: [32]))
        }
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
            headings.append(.init(level: level, text: headingText(node), isTopLevel: ancestors.count == 1, from: node.from + offset))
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
        let target = TextRules.unescape(TextRules.trim(TextRules.string(inner[..<(pipe ?? inner.endIndex)])))
        let alias = pipe.map { TextRules.unescape(TextRules.trim(TextRules.string(inner[($0 + 1)...]))) }.flatMap { $0.isEmpty ? nil : $0 }
        if node.kind == .wikilink, alias != nil, let pipe {
            previewNoise.append(TextSpan(from: start, to: pipe + 1))
            previewNoise.append(TextSpan(from: node.to - 2, to: node.to))
        }
        if node.kind == .wikiEmbed, let file = NoteReference.embeddedAttachment(target) {
            attachments.append(file)
        } else {
            wikiLinks.append(.init(isWiki: true, target: target, key: "", alias: alias, from: start + offset, to: node.to + offset))
        }
    }

    private mutating func addLink(_ node: MarkdownNode) {
        let raw = NSString(units: units[node.from..<node.to])
        guard let match = MarkdownNode.inlineLink.first(raw) else { return }
        var href = raw.substring(with: match.range(at: 3)).unicodeScalars[...]
        if href.first == "<" { href.removeFirst() }
        if href.last == ">" { href.removeLast() }
        let files = NoteReference.attachments(String(href), in: path)
        if files.isEmpty {
            links.append(.init(isWiki: false, target: String(href), key: "", from: node.from + offset, to: node.to + offset))
        } else {
            attachments += files
        }
    }

    // MARK: Tasks

    /// A checkbox counts in a bulleted list, not a numbered one.
    private mutating func addTask(_ node: MarkdownNode, _ ancestors: [MarkdownNode]) {
        guard ancestors.count >= 2, let item = ancestors.last, item.kind == .listItem, ancestors[ancestors.count - 2].kind == .bulletList,
              item.children.first?.kind == .listMark else { return }
        let leads = ancestors.dropLast().filter { $0.kind == .listItem }.compactMap { item -> TextSpan? in
            guard let lead = item.children.first(where: { $0.kind != .listMark }), lead.kind == .paragraph || lead.kind == .task else { return nil }
            return TextSpan(from: lead.from, to: lead.to)
        }
        let depth = ancestors.dropLast().reduce(0) { $0 + ($1.kind == .listItem ? 1 : 0) }
        taskNodes.append(TaskNode(from: node.from, to: node.to, leads: leads, depth: depth))
    }

    private static let dueTail = UnitPattern(
        "(?:[ \\t]*@[0-9]{1,2}:[0-9]{2})?(?:[ \\t]+(?:@repeat\\([^)\\n]*\\)|#" + UnitPattern.notSpace + "#]+|\\[\\[[^\\]\\n]+\\]\\]|\\^[A-Za-z0-9-]+))*[ \\t\\r]*\\z")
    private static let dueLead = UnitPattern("(?:^|\\[[ xX]\\])[ \\t]*(?:!{1,2}[ \\t]+)?\\z")

    func tasks(links: [IndexedNote.Link]) -> [IndexedNote.Task] {
        taskNodes.compactMap { node in
            let marker = slice(node.from, min(node.from + 3, units.count))
            guard ["[ ]", "[x]", "[X]"].contains(marker) else { return nil }
            let end = units[node.from...].firstIndex(of: 10) ?? units.count
            var tags: [String] = []
            for tag in TextRules.tags(in: units[node.from..<end]) where !isTagless(tag.from) {
                let key = TextRules.lowercase(tag.name)
                if !tags.contains(key) { tags.append(key) }
            }
            let due = self.due(node, links)
            let heading = headings.last { $0.isTopLevel && $0.from < node.from + offset }
            return .init(
                offset: node.from + offset, raw: slice(node.from, end), text: plain.string(node.from, end),
                breadcrumbs: node.leads.map { plain.string($0.from, $0.to) }.filter { !$0.isEmpty },
                checked: marker != "[ ]", dueDate: due?.date, dueTime: due?.time,
                section: heading.flatMap { $0.level == 1 || $0.text.isEmpty ? nil : $0.text }, tags: tags, depth: node.depth)
        }
    }

    /// The first day linked where a due date stands: after the checkbox, or
    /// last on the line before only times, repeats, tags and block ids.
    private func due(_ node: TaskNode, _ links: [IndexedNote.Link]) -> (date: String, time: String?)? {
        for link in links where link.from >= node.from + offset && link.from < node.to + offset {
            let date = TextRules.trim(link.target)
            guard DailyLayout.isCalendarDay(date) else { continue }
            let from = link.from - offset, to = link.to - offset
            let lineStart = (units[..<from].lastIndex(of: 10) ?? -1) + 1
            let lineEnd = units[to...].firstIndex(of: 10) ?? units.count
            guard time(to, lineEnd) != nil || Self.dueTail.length(in: NSString(units: units[to..<lineEnd]), at: 0) != nil
                || Self.dueLead.matches(NSString(units: units[lineStart..<from])) else { continue }
            return (date, time(to, min(units.count, max(to, node.to))))
        }
        return nil
    }

    /// ` @9:30` at `start`, as `09:30`.
    private func time(_ start: Int, _ end: Int) -> String? {
        var i = start
        while i < end, units[i] == 32 || units[i] == 9 { i += 1 }
        guard i < end, units[i] == 64 else { return nil }
        let digits = { (from: Int) in units[from..<end].prefix { Unit.isDigit(Int($0)) } }
        let hour = digits(i + 1)
        guard (1...2).contains(hour.count), hour.endIndex < end, units[hour.endIndex] == 58 else { return nil }
        let minute = digits(hour.endIndex + 1)
        guard minute.count == 2, let h = Int(TextRules.string(hour)), let m = Int(TextRules.string(minute)), h < 24, m < 60 else { return nil }
        return String(format: "%02d:%02d", h, m)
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

/// The words of a post kept in a comment beside its image
/// (packages/core/src/markdown/embed-snapshot.ts).
private enum EmbedSnapshot {
    static func words(_ comment: String) -> String? {
        guard comment.utf8.starts(with: "<!--".utf8), comment.hasSuffix("-->"), comment.utf8.count >= 7,
              let magic = (try? JSONSerialization.jsonObject(with: Data(comment.dropFirst(4).dropLast(3).utf8))) as? [String: Any],
              let snapshot = magic["snapshot"] as? [String: Any], let data = snapshot["data"] as? [String: Any] else { return nil }
        switch snapshot["kind"] as? String {
        case "x-post": return (post(data) + post(data["quote"] as? [String: Any] ?? [:])).joined(separator: " ")
        case "youtube-video": return [data["title"], data["author_name"]].compactMap(text).joined(separator: " ")
        default: return nil
        }
    }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String, !TextRules.trim(text).isEmpty else { return nil }
        return text
    }

    private static func post(_ post: [String: Any]) -> [String] {
        let author = post["author"] as? [String: Any]
        let body = (post["body"] as? [Any])?.compactMap { text(($0 as? [String: Any])?["text"]) }.joined()
        return [text(author?["name"]), text(author?["handle"]).map { "@" + $0 }, text(body)].compactMap { $0 }
    }
}
