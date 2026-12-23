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
    /// A live view of a type's notes (its tag and name): a collection fence.
    case collection(String, String)
    #if os(iOS)
    /// A formula block, and a file from Files. The Mac editor has neither yet.
    case math, file
    #endif

    static let allCases: [SlashCommand] = [.heading1, .heading2, .heading3, .todo, .bullet, .numbered, .quote, .code, .link, .page, .date, .now, .image, .table, .divider, .embedLink, .embedHTML]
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
        case .collection(let tag, _): "Type: #" + tag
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
        case .collection: "TableView"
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
        case .collection: "View"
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
        case .collection(let tag, let name): ["type", "collection", "database", "view", tag.lowercased(), name.lowercased()]
        #if os(iOS)
        case .math: ["latex"]
        case .file: ["attachment", "file", "upload"]
        #endif
        }
    }

    /// Matches when a word of the title or a keyword starts with the query.
    /// The thirteen callouts and the templates wait for a query, so the bare `/` list stays short.
    func matches(_ query: String) -> Bool {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        if q.isEmpty { switch self { case .callout, .template, .collection: return false; default: break } }
        guard !q.isEmpty else { return true }
        let title = title.lowercased()
        if title.hasPrefix(q) { return true }
        let words = title.split(separator: " ").map(String.init) + keywords
        return words.contains { $0.hasPrefix(q) }
    }
}

extension SlashCommand {
    /// The Solar glyph each callout kind's title shows (callouts.css).
    static let calloutIcons = [
        "note": "Pencil", "abstract": "Notes", "info": "Info", "todo": "CheckCircle", "tip": "Sym-flame", "success": "Check",
        "question": "Chat", "warning": "AlertTriangle", "failure": "Close", "danger": "AlertTriangle", "bug": "Flag",
        "example": "List", "quote": "Quote",
    ]

    /// The `/query` the caret is typing on its line: a slash at the line's
    /// start or after a space, then up to 24 letters and digits (one space
    /// allowed). Its range runs from the slash to the caret.
    static func query(in text: NSString, caret: Int) -> (range: NSRange, query: String)? {
        let line = text.lineRange(for: NSRange(location: min(caret, max(0, text.length - 1)), length: 0))
        guard caret >= line.location, caret - line.location <= 400 else { return nil }
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location)) as NSString
        let slash = before.range(of: "/", options: .backwards)
        guard slash.location != NSNotFound else { return nil }
        if slash.location > 0, before.character(at: slash.location - 1) != 0x20 { return nil }
        let query = before.substring(from: slash.location + 1)
        guard query.count <= 24, query.range(of: #"^([A-Za-z0-9]+ ?[A-Za-z0-9]*)?$"#, options: .regularExpression) != nil else { return nil }
        return (NSRange(location: line.location + slash.location, length: caret - line.location - slash.location), query)
    }
}
