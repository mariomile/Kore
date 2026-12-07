import UIKit

/// Tauri's note outline rail on the iPhone: a quiet stack of dashes at the
/// page's right edge, one per section heading (shorter for deeper ones, the
/// section on screen darker). A tap opens the jump list; picking a heading
/// scrolls to it. Only for notes with three or more sections, and it steps
/// aside while the keyboard is up.
final class OutlineRail: UIButton {
    struct Entry: Equatable {
        let level: Int
        let text: String
        /// Where its line starts in the note.
        let location: Int
    }

    /// Scrolls the page to the heading starting at this offset.
    var onJump: ((Int) -> Void)?
    /// The section on screen (an index into the entries), asked as the list opens.
    var current: (() -> Int?)?

    private(set) var entries: [Entry] = []
    private var dashes: [UIView] = []
    private var lit: Int?

    static let width: CGFloat = 28
    private static let gap: CGFloat = 7

    init() {
        super.init(frame: .zero)
        showsMenuAsPrimaryAction = true
        accessibilityLabel = "Show note outline"
        menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            UISelectionFeedbackGenerator().selectionChanged()
            done(self?.items() ?? [])
        }])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The rail's headings; it shows only with three or more.
    func show(_ entries: [Entry]) {
        guard entries != self.entries else { return }
        self.entries = entries
        dashes.forEach { $0.removeFromSuperview() }
        let shallowest = entries.map(\.level).min() ?? 1
        dashes = entries.map { entry in
            let dash = UIView()
            dash.isUserInteractionEnabled = false
            dash.layer.cornerRadius = 1
            // A phone's margin is narrow: short dashes, a step shorter per level.
            let depth = CGFloat(min(entry.level - shallowest, 3))
            dash.bounds.size = CGSize(width: 14 - depth * 3, height: 2)
            addSubview(dash)
            return dash
        }
        lit = nil
        highlight(nil)
        setNeedsLayout()
    }

    /// The height its dashes need, at most `limit`.
    func height(within limit: CGFloat) -> CGFloat {
        min(CGFloat(entries.count) * (2 + Self.gap) + 2 * Tokens.space3, limit)
    }

    /// Darkens the dash of the section on screen.
    func highlight(_ index: Int?) {
        lit = index
        for (i, dash) in dashes.enumerated() {
            dash.backgroundColor = i == index ? Tokens.textMuted : Tokens.rule
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var y = Tokens.space3
        for dash in dashes {
            dash.isHidden = y + 2 > bounds.height - Tokens.space3
            dash.frame.origin = CGPoint(x: bounds.width - Tokens.space1 - dash.bounds.width, y: y)
            y += 2 + Self.gap
        }
    }

    /// A 44pt-wide hit area over the narrow rail.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -(44 - bounds.width) / 2, dy: 0).contains(point)
    }

    private func items() -> [UIMenuElement] {
        let now = current?()
        let shallowest = entries.map(\.level).min() ?? 1
        return entries.enumerated().map { index, entry in
            // The menu has no indent: deeper sections step in with spaces.
            let indent = String(repeating: "    ", count: min(entry.level - shallowest, 3))
            let action = UIAction(title: indent + (entry.text.isEmpty ? "Untitled heading" : entry.text)) { [weak self] _ in
                self?.onJump?(entry.location)
            }
            if index == now { action.state = .on }
            return action
        }
    }

    // MARK: Headings

    /// The note's section headings: every `#` heading outside code fences
    /// and frontmatter, less the title (a first line `# Title`).
    static func headings(in text: String) -> [Entry] {
        let ns = text as NSString
        var entries: [Entry] = []
        var location = 0, fence = false, first = true
        // Frontmatter: skipped whole.
        if text.hasPrefix("---\n"), let close = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) {
            location = NSMaxRange(ns.lineRange(for: NSRange(close, in: text)))
        }
        while location < ns.length {
            let line = ns.lineRange(for: NSRange(location: location, length: 0))
            let raw = ns.substring(with: line).trimmingCharacters(in: .newlines)
            location = NSMaxRange(line)
            if raw.hasPrefix("```") { fence.toggle(); first = false; continue }
            if fence || raw.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            defer { first = false }
            guard let m = raw.range(of: #"^#{1,6}\s"#, options: .regularExpression) else { continue }
            let level = raw[m].filter { $0 == "#" }.count
            if first, level == 1 { continue }
            entries.append(Entry(level: level, text: String(raw[m.upperBound...]).trimmingCharacters(in: .whitespaces), location: line.location))
        }
        return entries
    }
}
