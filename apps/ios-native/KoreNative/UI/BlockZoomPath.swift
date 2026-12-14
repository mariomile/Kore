import UIKit

/// What a block zoom shows and where it leads back to (Tauri's
/// block-zoom-target): the lines of a block, and the path of enclosing
/// sections and list items above it, outermost first.
enum BlockZoomPath {
    struct Crumb: Equatable {
        let label: String
        /// The zoom this crumb leads to; nil is the whole note.
        let range: NSRange?
    }

    private static let heading = #"^#{1,6}(?= )"#
    private static let listItem = #"^\s*([-*+]|\d+\.) "#

    private static func level(_ line: String) -> Int? {
        line.range(of: heading, options: .regularExpression).map { line[$0].count }
    }

    private static func indent(_ line: String) -> Int { line.prefix { $0 == " " || $0 == "\t" }.count }

    /// The lines a zoom into the block at `location` shows: a heading's
    /// section, a list item with what is nested under it, else the line.
    static func zoomRange(in text: NSString, at location: Int) -> NSRange? {
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        let head = text.substring(with: line)
        var end = NSMaxRange(line)
        if let hashes = head.range(of: heading, options: .regularExpression) {
            let depth = head[hashes].count
            while end < text.length {
                let next = text.lineRange(for: NSRange(location: end, length: 0))
                if let l = level(text.substring(with: next)), l <= depth { break }
                end = NSMaxRange(next)
            }
        } else if head.range(of: listItem, options: .regularExpression) != nil {
            while end < text.length {
                let next = text.lineRange(for: NSRange(location: end, length: 0))
                let nextText = text.substring(with: next)
                guard !nextText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, indent(nextText) > indent(head) else { break }
                end = NSMaxRange(next)
            }
        }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// A crumb's words: the line without its markers, ids, links and tags.
    static func label(_ line: String) -> String {
        var title = EmbedSyntax.pageTitle(line.trimmingCharacters(in: .newlines))
        if let m = title.range(of: #"^#{1,6} "#, options: .regularExpression) { title = String(title[m.upperBound...]) }
        title = title.replacingOccurrences(of: #"(^|\s)#\p{L}[\p{L}\p{N}/_-]*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? "Untitled" : String(title.prefix(28))
    }

    /// The note, the headings and then the list items above the block that
    /// starts at `start`. The first crumb is the note's `# ` title, or "Note".
    static func crumbs(in text: NSString, above start: Int, titleLine: NSRange?) -> [Crumb] {
        var out = [Crumb(label: titleLine.map { label(text.substring(with: $0)) } ?? "Note", range: nil)]
        let target = text.lineRange(for: NSRange(location: min(start, max(0, text.length - 1)), length: 0))
        let targetText = text.substring(with: target)
        // Forward scan: headings and list items before the block, fences skipped.
        var headings: [(line: NSRange, level: Int)] = []
        var items: [(line: NSRange, indent: Int)] = []
        var fenced = false
        var location = 0
        while location < target.location {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(line)
            let raw = text.substring(with: line)
            if raw.hasPrefix("```") { fenced.toggle(); continue }
            guard !fenced else { continue }
            if let l = level(raw) {
                if line.location != titleLine?.location { headings.append((line, l)) }
            } else if raw.range(of: listItem, options: .regularExpression) != nil {
                items.append((line, indent(raw)))
            }
        }
        var current = level(targetText) ?? 7
        var enclosing: [Crumb] = []
        for h in headings.reversed() where h.level < current {
            enclosing.insert(Crumb(label: label(text.substring(with: h.line)), range: zoomRange(in: text, at: h.line.location)), at: 0)
            current = h.level
        }
        out += enclosing
        if targetText.range(of: listItem, options: .regularExpression) != nil {
            var width = indent(targetText)
            var parents: [Crumb] = []
            // The nearest heading above bounds the list.
            let floor = headings.last.map { NSMaxRange($0.line) } ?? 0
            for item in items.reversed() where item.line.location >= floor && item.indent < width {
                parents.insert(Crumb(label: label(text.substring(with: item.line)), range: zoomRange(in: text, at: item.line.location)), at: 0)
                width = item.indent
            }
            out += parents
        }
        return out
    }
}

/// The zoom's way back: the path above the block as tappable crumbs, in one
/// glass capsule that scrolls when the path is long (Tauri's breadcrumb).
final class ZoomCrumbBar: UIView {
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scroll = UIScrollView()
    private let stack = UIStackView()

    init(crumbs: [(title: String, go: () -> Void)]) {
        super.init(frame: .zero)
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
        scroll.showsHorizontalScrollIndicator = false
        glass.contentView.addSubview(scroll)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 0
        scroll.addSubview(stack)
        let back = UIImageView(image: UIImage.kore("ChevronLeft", size: 18))
        back.tintColor = Tokens.text
        stack.addArrangedSubview(back)
        stack.setCustomSpacing(Tokens.space1, after: back)
        for (index, crumb) in crumbs.enumerated() {
            if index > 0 {
                let sep = UILabel()
                sep.text = "\u{203A}"
                sep.font = .systemFont(ofSize: 15)
                sep.textColor = Tokens.textMuted
                stack.addArrangedSubview(sep)
            }
            var config = UIButton.Configuration.plain()
            config.title = crumb.title
            config.baseForegroundColor = Tokens.text
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Tokens.space2, bottom: 0, trailing: Tokens.space2)
            let button = UIButton(configuration: config)
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.accessibilityLabel = "Back to \(crumb.title)"
            button.addAction(UIAction { _ in crumb.go() }, for: .touchUpInside)
            stack.addArrangedSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var contentWidth: CGFloat {
        stack.systemLayoutSizeFitting(CGSize(width: UIView.layoutFittingCompressedSize.width, height: 40)).width + 2 * Tokens.space3
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: contentWidth, height: 40) }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        scroll.frame = glass.bounds
        let width = stack.systemLayoutSizeFitting(CGSize(width: UIView.layoutFittingCompressedSize.width, height: 40)).width
        stack.frame = CGRect(x: Tokens.space3, y: 0, width: width, height: bounds.height)
        scroll.contentSize = CGSize(width: width + 2 * Tokens.space3, height: bounds.height)
    }
}
