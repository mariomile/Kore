import SwiftUI
import UIKit

/// Tauri's note outline rail on the iPhone: a quiet stack of dashes at the
/// page's right edge, one per section heading (shorter for deeper ones, the
/// section on screen darker). A tap opens the jump list; picking a heading
/// scrolls to it. For any note with a section (as Tauri), and it steps
/// aside while the keyboard is up.
final class OutlineRail: UIButton {
    typealias Entry = OutlineEntry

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
            Haptics.selection()
            done(self?.items() ?? [])
        }])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The rail's headings; it shows from one.
    func show(_ entries: [Entry]) {
        guard entries != self.entries else { return }
        self.entries = entries
        dashes.forEach { $0.removeFromSuperview() }
        let shallowest = entries.map(\.level).min() ?? 1
        dashes = entries.map { entry in
            let dash = UIView()
            dash.isUserInteractionEnabled = false
            dash.layer.cornerRadius = 1.5
            dash.backgroundColor = Tokens.textMuted
            // A phone's margin is narrow: short dashes, a step shorter per level.
            let depth = CGFloat(min(entry.level - shallowest, 3))
            dash.bounds.size = CGSize(width: 16 - depth * 3, height: 3)
            addSubview(dash)
            return dash
        }
        lit = nil
        setNeedsLayout()
    }

    /// The height its dashes need, at most `limit`.
    func height(within limit: CGFloat) -> CGFloat {
        min(CGFloat(entries.count) * (3 + Self.gap) + 2 * Tokens.space3, limit)
    }

    /// Darkens the dash of the section on screen.
    func highlight(_ index: Int?) {
        // Asked on every frame of a scroll: only the two that change are painted.
        guard index != lit else { return }
        for (i, color) in [(lit, Tokens.textMuted), (index, Tokens.accent)] {
            if let i, dashes.indices.contains(i) { dashes[i].backgroundColor = color }
        }
        lit = index
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var y = Tokens.space3
        for dash in dashes {
            dash.isHidden = y + 3 > bounds.height - Tokens.space3
            dash.frame.origin = CGPoint(x: bounds.width - Tokens.space1 - dash.bounds.width, y: y)
            y += 3 + Self.gap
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
        var start = 0, fence = false
        // Frontmatter: skipped whole.
        if text.hasPrefix("---\n") {
            let close = ns.range(of: "\n---", options: .literal, range: NSRange(location: 4, length: ns.length - 4))
            if close.location != NSNotFound { start = NSMaxRange(ns.lineRange(for: NSRange(location: close.location + 1, length: 0))) }
        }
        // The title: a first line with words that is a level 1 heading.
        let first = ns.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: [], range: NSRange(location: start, length: ns.length - start)).location
        for line in NoteScan(ns).lines where line.location >= start {
            let raw = ns.substring(with: line).trimmingCharacters(in: .newlines)
            if raw.hasPrefix("```") { fence.toggle(); continue }
            if fence { continue }
            guard let m = raw.range(of: #"^#{1,6}\s"#, options: .regularExpression) else { continue }
            let level = raw[m].filter { $0 == "#" }.count
            if line.location == first, level == 1 { continue }
            // As a reader sees it: no `[[ ]]`, link syntax or marks.
            entries.append(Entry(level: level, text: EmbedSyntax.plain(String(raw[m.upperBound...])), location: line.location))
        }
        return entries
    }
}

/// The note's outline from the bar: every section heading, indented by
/// level, the one on screen marked; a tap scrolls the page to it.
struct OutlineSheet: View {
    let model: NoteChromeModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = model.headings()
        let now = model.currentSection()
        let shallowest = entries.map(\.level).min() ?? 1
        NavigationStack {
            ScrollViewReader { reader in
            List {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    let depth = min(entry.level - shallowest, 3)
                    Button {
                        Haptics.selection()
                        dismiss()
                        // Scroll once the sheet is on its way down.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { model.jump(entry.location) }
                    } label: {
                        HStack(spacing: Tokens.space2) {
                            Text(entry.text.isEmpty ? "Untitled heading" : entry.text)
                                .font(.inter(depth == 0 ? 16 : 15, depth == 0 ? .semibold : .regular))
                                .foregroundStyle(Color(token: index == now ? Tokens.accent : depth == 0 ? Tokens.text : Tokens.textSecondary))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, CGFloat(depth) * Tokens.space4)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color(token: index == now ? Tokens.surfaceHover : Tokens.surface))
                    .listRowSeparator(.hidden)
                    // Rows as tall as a touch, not the system's roomy default:
                    // a long note's sections fit on the half sheet.
                    .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space4, bottom: 0, trailing: Tokens.space4))
                    .accessibilityAddTraits(index == now ? .isSelected : [])
                    .id(index)
                }
            }
            .koreList()
            .environment(\.defaultMinListRowHeight, 44)
            .onAppear { if let now { reader.scrollTo(now, anchor: .center) } }
            }
            .overlay {
                if entries.isEmpty {
                    EmptyState(title: "No sections", icon: "List", message: "Headings you write show here.")
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Outline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(token: Tokens.surfaceApp))
    }
}
