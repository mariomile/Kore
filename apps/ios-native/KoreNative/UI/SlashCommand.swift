import Foundation

/// The editor's slash commands (Tauri's slash menu items and v1's blocks),
/// shared by the iPhone's SlashMenu and the Mac's: what each is called, its
/// glyph, the Markdown it writes, the words that find it, and where a `/`
/// query sits on the caret's line. UIKit- and AppKit-free.
enum SlashCommand: Equatable {
    case heading1, heading2, heading3, todo, bullet, numbered, quote, code, link, page, date, now, image, table, divider, embedLink, embedHTML
    /// An Obsidian callout of one kind (`> [!NOTE]`).
    case callout(String)
    /// A note template (its path and name), inserted at the caret.
    case template(String, String)
    /// One of a type's views, or all its notes: a collection block.
    case view(SlashView)
    /// A view made on the spot, and the block that shows it.
    case newView(SlashType)
    /// A type, whose views the menu then shows.
    case type(SlashType)
    #if os(iOS)
    /// A formula block, and a file from Files. The Mac editor has neither yet.
    case math, file
    #endif

    static let allCases: [SlashCommand] = [.heading1, .heading2, .heading3, .quote, .code, .divider, .todo, .bullet, .numbered, .table, .link, .page, .date, .now, .image, .embedLink, .embedHTML]
        + phoneOnly
        + EditorSyntax.calloutKinds.map { .callout($0) }

    #if os(iOS)
    private static let phoneOnly: [SlashCommand] = [.math, .file]
    #else
    private static let phoneOnly: [SlashCommand] = []
    #endif

    var title: String {
        switch self {
        case .callout(let kind): "Callout: " + kind.prefix(1).uppercased() + kind.dropFirst()
        case .template(_, let name): name
        case .view(let view): view.name
        case .newView(let type): "New view of " + type.name
        case .type(let type): type.name
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .todo: "To-do"
        case .bullet: "Bullet list"
        case .numbered: "Numbered list"
        case .quote: "Quote"
        case .code: "Code block"
        case .link: "Link to note"
        case .date: "Today's date"
        case .image: "Image from Photos"
        case .page: "Page"
        case .now: "Current time"
        case .table: "Table"
        case .divider: "Divider"
        case .embedLink: "Embed a link"
        case .embedHTML: "Embed HTML"
        #if os(iOS)
        case .math: "Math"
        case .file: "Attach file"
        #endif
        }
    }

    var icon: String {
        switch self {
        case .heading1, .heading2, .heading3: "Heading"
        case .todo: "Checklist"
        case .bullet: "List"
        case .numbered: "NumberedList"
        case .quote: "Quote"
        case .code: "Code"
        case .link: "WikiLink"
        case .date: "Calendar"
        case .image: "Image"
        case .page: "NotePlus"
        case .now: "History"
        case .table: "LayoutGrid"
        case .divider: "MoreHorizontal"
        case .embedLink: "Globe"
        case .embedHTML: "Layers"
        case .callout(let kind): Self.calloutIcons[kind] ?? "Quote"
        case .template: "Note"
        case .view(let view): view.layout.icon
        case .newView: "Plus"
        case .type: "Layers"
        #if os(iOS)
        case .math: "Sym-calculator"
        case .file: "Paperclip"
        #endif
        }
    }

    /// The Markdown it writes, shown muted on the right.
    var hint: String {
        switch self {
        case .heading1: "#"
        case .heading2: "##"
        case .heading3: "###"
        case .todo: "[ ]"
        case .bullet: "-"
        case .numbered: "1."
        case .quote: ">"
        case .code: "```"
        case .link: "[["
        case .date, .image, .now: ""
        case .page: ""
        case .table: "|"
        case .divider: "---"
        case .embedLink, .embedHTML: "```"
        case .callout: "> [!"
        case .template: "Template"
        case .view, .newView: ""
        case .type: "Type"
        #if os(iOS)
        case .math: "```math"
        case .file: ""
        #endif
        }
    }

    /// Other words that find it.
    private var keywords: [String] {
        switch self {
        case .heading1: ["h1", "title"]
        case .heading2: ["h2", "subtitle"]
        case .heading3: ["h3"]
        case .todo: ["todo", "task", "checkbox", "check"]
        case .bullet: ["ul", "unordered"]
        case .numbered: ["ol", "ordered"]
        case .quote: ["blockquote"]
        case .code: ["fence", "snippet"]
        case .link: ["wiki", "note"]
        case .date: ["today", "daily"]
        case .image: ["photo", "picture"]
        case .page: ["sub", "subpage", "card", "nest", "fold", "new"]
        case .now: ["time", "clock", "now"]
        case .table: ["grid", "columns"]
        case .divider: ["rule", "separator", "line", "hr"]
        case .embedLink: ["embed", "link", "url", "video", "youtube", "preview", "bookmark"]
        case .embedHTML: ["embed", "html", "iframe", "widget", "raw"]
        case .callout(let kind): [kind] + EditorSyntax.calloutAliases.filter { $0.value == kind }.map(\.key)
        case .template: ["template"]
        case .view(let view): view.type.keywords
        case .newView(let type): type.keywords
        case .type: ["type", "collection", "database", "view"]
        #if os(iOS)
        case .math: ["latex"]
        case .file: ["attachment", "file", "upload"]
        #endif
        }
    }

    /// Matches when a word of the title or a keyword starts with the query.
    /// The bare `/` shows all there is; a type's views wait for its name, or
    /// for its own row, so the list stays one to read.
    func matches(_ query: String) -> Bool {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        if q.isEmpty { switch self { case .view, .newView: return false; default: return true } }
        if group.words.contains(q) { return true }
        switch self {
        // By their type's words, or a view's own: "New" and "All" are nobody's.
        case .newView, .type: return keywords.contains { $0.hasPrefix(q) }
        case .view(let view) where view.id == nil: return keywords.contains { $0.hasPrefix(q) }
        default: break
        }
        let title = title.lowercased()
        if title.hasPrefix(q) { return true }
        let words = title.split(separator: " ").map(String.init) + keywords
        return words.contains { $0.hasPrefix(q) }
    }
}

extension SlashCommand {
    /// What it writes, `today` and `now` as a note names them; nil for what
    /// the app itself has to fetch or make first: a picture, a file, a
    /// template, a page, a new view, a type's views.
    func pick(today: String, now: String) -> NotePick? {
        switch self {
        case .heading1: .marker("# ")
        case .heading2: .marker("## ")
        case .heading3: .marker("### ")
        case .todo: .marker("- [ ] ")
        case .bullet: .marker("- ")
        case .numbered: .number
        case .quote: .marker("> ")
        case .link: .words("[[]]", caret: 2)
        case .date: Self.words("[[\(today)]] ")
        case .now: Self.words("\(now) ")
        case .code: .block(.init(text: "```\n\n```", caret: .at(4), isApart: false))
        // The caret on its body line, as Tauri's formatCalloutBlock.
        case .callout(let kind): .block(.init(text: "> [!\(kind.uppercased())]\n> ", caret: .at(kind.count + 8), isApart: false))
        case .table: .block(.init(text: "| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n|  |  |\n|  |  |", caret: .selecting(NSRange(location: 2, length: 8))))
        case .divider: .block(.init(text: "---", caret: .under))
        case .embedLink: .block(.init(text: EmbedSyntax.urlFence, caret: .at(17), isCard: true))
        case .embedHTML: .block(.init(text: EmbedSyntax.htmlFence, caret: .at(22), isCard: true))
        case .view(let view): Self.block(of: CollectionFence(selection: .tag(view.type.tag), saved: view.id))
        #if os(iOS)
        case .math: .block(.init(text: "```math\n\n```", caret: .at(8), isApart: false))
        case .file: nil
        #endif
        case .page, .image, .template, .newView, .type: nil
        }
    }

    /// A collection block, the caret on the line under it.
    static func block(of fence: CollectionFence) -> NotePick { .block(.init(text: fence.block, caret: .under)) }

    private static func words(_ words: String) -> NotePick { .words(words, caret: (words as NSString).length) }

    /// Whether it writes words in the line, all that a table's row can take.
    private var isInline: Bool {
        switch self {
        case .link, .date, .now, .image: true
        default: false
        }
    }

    /// The commands of `all` that `query` finds with the caret where it
    /// stands, each group in its place: in a table only the ones that write in the row.
    static func found(_ all: [SlashCommand], by query: String, at caret: Int, in text: NSString) -> [SlashCommand] {
        let isInTable = EditorSyntax.table(text, BlockModel.line(at: caret, in: text)) != nil
        let found = all.filter { $0.matches(query) && (!isInTable || $0.isInline) }
        return found.enumerated().sorted { ($0.element.group.rank, $0.offset) < ($1.element.group.rank, $1.offset) }.map(\.element)
    }

    /// The Solar glyph each callout kind's title shows (callouts.css).
    static let calloutIcons = [
        "note": "Pencil", "abstract": "Notes", "info": "Info", "todo": "CheckCircle", "tip": "Sym-flame", "success": "Check",
        "question": "Chat", "warning": "AlertTriangle", "failure": "Close", "danger": "AlertTriangle", "bug": "Flag",
        "example": "List", "quote": "Quote",
    ]

    /// The most characters a query holds.
    static let queryLimit = 24

    /// Whether a query takes the character: letters and digits, with the
    /// marks some scripts put on them.
    static func isQueryCharacter(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    /// Letters and digits, with at most one space after the first of them.
    private static func isQuery(_ words: String) -> Bool {
        let parts = words.split(separator: " ", omittingEmptySubsequences: false)
        return words.isEmpty || parts.count <= 2 && !parts[0].isEmpty && parts.allSatisfy { $0.allSatisfy(isQueryCharacter) }
    }

    /// The `/query` the caret is typing on its line: a slash at the line's
    /// start or after a space, then up to 24 letters and digits (one space
    /// allowed). Its range runs from the slash to the caret. Never in code or
    /// in the properties, where a slash is only a character.
    static func query(in text: NSString, caret: Int) -> (range: NSRange, query: String)? {
        let line = text.lineRange(for: NSRange(location: min(caret, max(0, text.length - 1)), length: 0))
        guard caret >= line.location, caret - line.location <= 400 else { return nil }
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location)) as NSString
        let slash = before.range(of: "/", options: .backwards)
        guard slash.location != NSNotFound else { return nil }
        if slash.location > 0, before.character(at: slash.location - 1) != 0x20 { return nil }
        let query = before.substring(from: slash.location + 1)
        guard query.count <= queryLimit, isQuery(query),
              !NoteLine(at: caret, in: text).isLiteral else { return nil }
        return (NSRange(location: line.location + slash.location, length: caret - line.location - slash.location), query)
    }
}
