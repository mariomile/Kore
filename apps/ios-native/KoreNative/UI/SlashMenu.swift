import UIKit

/// The editor's slash menu: typing `/` at the start of a line or after a
/// space opens a Liquid Glass card above the caret with the blocks a note can
/// hold. The card narrows as you type after the slash and a tap picks a row;
/// deleting the slash or Esc closes it.
final class SlashMenu: UIView {
    enum Command: Equatable {
        case heading1, heading2, heading3, todo, bullet, numbered, quote, code, link, page, date, now, image, table, divider, embedLink, embedHTML
        /// An Obsidian callout of one kind (`> [!NOTE]`).
        case callout(String)
        /// A note template (its path and name), inserted at the caret.
        case template(String, String)
        /// A live view of a type's notes (its tag and name): a collection fence.
        case collection(String, String)

        static let allCases: [Command] = [.heading1, .heading2, .heading3, .todo, .bullet, .numbered, .quote, .code, .link, .page, .date, .now, .image, .table, .divider, .embedLink, .embedHTML]
            + EditorSyntax.calloutKinds.map { .callout($0) }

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
            case .callout(let kind): MarkdownStyler.calloutIcons[kind] ?? "Quote"
            case .template: "Note"
            case .collection: "TableView"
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
            case .page: "[["
            case .table: "|"
            case .divider: "---"
            case .embedLink, .embedHTML: "```"
            case .callout: "> [!"
            case .template: "Template"
            case .collection: "View"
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
            case .page: ["new", "subpage", "note"]
            case .now: ["time", "clock", "now"]
            case .table: ["grid", "columns"]
            case .divider: ["rule", "separator", "line", "hr"]
            case .embedLink: ["embed", "link", "url", "video", "youtube", "preview", "bookmark"]
            case .embedHTML: ["embed", "html", "iframe", "widget", "raw"]
            case .callout(let kind): [kind] + EditorSyntax.calloutAliases.filter { $0.value == kind }.map(\.key)
            case .template: ["template"]
            case .collection(let tag, let name): ["type", "collection", "database", "view", tag.lowercased(), name.lowercased()]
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

    static let width: CGFloat = 264
    private static let rowHeight: CGFloat = 44
    private static let maxRows: CGFloat = 6

    private let onPick: (Command) -> Void
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private(set) var commands: [Command] = []

    init(onPick: @escaping (Command) -> Void) {
        self.onPick = onPick
        super.init(frame: .zero)
        glass.cornerConfiguration = .uniformCorners(radius: .fixed(22))
        glass.frame = bounds
        glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(glass)
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.frame = glass.contentView.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        glass.contentView.addSubview(scroll)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let inset = Tokens.space1 + 2
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -inset),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * inset),
        ])
        accessibilityViewIsModal = false
    }

    /// The height for the commands shown now: up to six rows, then it scrolls.
    var preferredHeight: CGFloat {
        CGFloat(min(CGFloat(commands.count), Self.maxRows)) * Self.rowHeight + 2 * (Tokens.space1 + 2)
            + (CGFloat(commands.count) > Self.maxRows ? Self.rowHeight / 2 : 0)
    }

    func show(_ commands: [Command]) {
        guard commands != self.commands else { return }
        self.commands = commands
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for command in commands {
            let row = SlashRow(command: command)
            row.addAction(UIAction { [weak self] _ in
                Haptics.selection()
                self?.onPick(command)
            }, for: .touchUpInside)
            row.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
            stack.addArrangedSubview(row)
        }
        scroll.contentOffset = .zero
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// One row: the block's icon, its name, and the Markdown it writes.
private final class SlashRow: UIControl {
    private let fill = UIView()

    init(command: SlashMenu.Command) {
        super.init(frame: .zero)
        fill.backgroundColor = Tokens.surfaceActive
        fill.layer.cornerRadius = Tokens.radiusXl
        fill.layer.cornerCurve = .continuous
        fill.alpha = 0
        fill.isUserInteractionEnabled = false
        fill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fill)

        let icon = UIImageView(image: UIImage.kore(command.icon, size: 22))
        icon.tintColor = Tokens.textSecondary
        icon.contentMode = .center
        let title = UILabel()
        title.text = command.title
        title.font = Tokens.inter(16, .medium)
        title.textColor = Tokens.text
        let hint = UILabel()
        hint.text = command.hint
        hint.font = Tokens.mono(13)
        hint.textColor = Tokens.textMuted
        hint.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, title, hint])
        row.spacing = Tokens.space3
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            fill.leadingAnchor.constraint(equalTo: leadingAnchor),
            fill.trailingAnchor.constraint(equalTo: trailingAnchor),
            fill.topAnchor.constraint(equalTo: topAnchor),
            fill.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.widthAnchor.constraint(equalToConstant: 24),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Tokens.space3),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Tokens.space3),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = command.title
        accessibilityIdentifier = "slash.\(command)"
    }

    /// Pressed is a step in the surface ramp, never a colour.
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: isHighlighted ? 0.08 : 0.2) { self.fill.alpha = self.isHighlighted ? 1 : 0 }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
