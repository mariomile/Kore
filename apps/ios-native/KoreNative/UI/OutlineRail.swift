import SwiftUI
import UIKit

/// Tauri's note outline rail on the iPhone: a quiet stack of dashes at the
/// page's right edge, one per section heading (shorter for deeper ones, the
/// section on screen in the accent, always in view however many there are).
/// A tap opens it into the jump list (`OutlinePanel`); picking a heading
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
    /// Holds the dashes; slides when they are taller than the rail.
    private let strip = UIView()
    private weak var panel: OutlinePanel?
    private var lit: Int?

    static let width: CGFloat = 28
    private static let gap: CGFloat = 7

    init() {
        super.init(frame: .zero)
        accessibilityLabel = "Show note outline"
        clipsToBounds = true
        strip.isUserInteractionEnabled = false
        addSubview(strip)
        addAction(UIAction { [weak self] _ in
            guard let self, let window = self.window else { return }
            Haptics.selection()
            let panel = OutlinePanel(entries: self.entries, now: self.current?()) { [weak self] in self?.onJump?($0) }
            panel.open(from: self, in: window)
            self.panel = panel
        }, for: .touchUpInside)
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
            strip.addSubview(dash)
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
        accessibilityValue = index.flatMap { entries.indices.contains($0) ? entries[$0].text : nil }
        UIView.animate(withDuration: KoreTokensGen.Motion.fade, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.slide() }
    }

    /// Keeps the lit dash near the middle when not all of them fit.
    private func slide() {
        let all = height(within: .greatestFiniteMagnitude)
        let y = Tokens.space3 + CGFloat(lit ?? 0) * (3 + Self.gap)
        strip.frame = CGRect(x: 0, y: -max(0, min(y - bounds.height / 2, all - bounds.height)), width: bounds.width, height: all)
    }

    /// The note went away: its list goes with it.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { panel?.close() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        slide()
        var y = Tokens.space3
        for dash in dashes {
            // Right-aligned a step inside the screen's edge: at 4pt the
            // display's curve and bezel read it as cut in half.
            dash.frame.origin = CGPoint(x: bounds.width - Tokens.space2 - dash.bounds.width, y: y)
            y += 3 + Self.gap
        }
    }

    /// At least 44pt each way over the narrow rail, also with one dash.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -(44 - bounds.width) / 2, dy: min(0, (bounds.height - 44) / 2)).contains(point)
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

/// The rail opened: the jump list in a glass card that grows out of the
/// dashes, centred on them. A tap outside, or a pick, folds it back.
final class OutlinePanel: UIControl {
    private static let width: CGFloat = 272
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let now: Int?
    private weak var rail: OutlineRail?
    private var opened = CGSize.zero

    init(entries: [OutlineEntry], now: Int?, onPick: @escaping (Int) -> Void) {
        self.now = now
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        glass.accessibilityIdentifier = "outline-panel"
        glass.cornerConfiguration = .uniformCorners(radius: .fixed(22))
        addSubview(glass)
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        glass.contentView.addSubview(scroll)
        stack.axis = .vertical
        scroll.addSubview(stack)
        let shallowest = entries.map(\.level).min() ?? 1
        for (index, entry) in entries.enumerated() {
            let depth = CGFloat(min(entry.level - shallowest, 3))
            var row = UIButton.Configuration.plain()
            row.title = entry.text.isEmpty ? "Untitled heading" : entry.text
            row.titleAlignment = .leading
            row.baseForegroundColor = index == now ? Tokens.accent : depth == 0 ? Tokens.text : Tokens.textSecondary
            row.titleTextAttributesTransformer = .init { var new = $0; new.font = Tokens.inter(15, index == now ? .semibold : .regular); return new }
            row.contentInsets = .init(top: Tokens.space2, leading: Tokens.space3 + depth * Tokens.space3, bottom: Tokens.space2, trailing: Tokens.space3)
            row.background.cornerRadius = Tokens.radiusXl
            let button = UIButton(configuration: row, primaryAction: UIAction { [weak self] _ in
                Haptics.selection()
                self?.close()
                onPick(entry.location)
            })
            button.configurationUpdateHandler = { button in
                button.configuration?.background.backgroundColor = button.isHighlighted ? Tokens.surfaceActive : .clear
            }
            button.contentHorizontalAlignment = .leading
            button.titleLabel?.numberOfLines = 2
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            if index == now { button.accessibilityTraits.insert(.selected) }
            stack.addArrangedSubview(button)
        }
        addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func open(from rail: OutlineRail, in window: UIWindow) {
        self.rail = rail
        frame = window.bounds
        opened = bounds.size
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(self)
        let safe = window.safeAreaInsets, inset = Tokens.space1 + 2
        let width = min(Self.width, window.bounds.width - 2 * Tokens.space4)
        let fit = stack.systemLayoutSizeFitting(CGSize(width: width - 2 * inset, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let height = min(fit + 2 * inset, (window.bounds.height - safe.top - safe.bottom) * 0.6)
        let dashes = rail.convert(rail.bounds, to: window)
        let y = min(max(dashes.midY - height / 2, safe.top + Tokens.space2), window.bounds.height - safe.bottom - Tokens.space2 - height)
        // Scaled about its right edge, at the dashes' own height.
        glass.layer.anchorPoint = CGPoint(x: 1, y: 0.5)
        glass.frame = CGRect(x: dashes.maxX - Tokens.space2 - width, y: y, width: width, height: height)
        scroll.frame = CGRect(x: 0, y: 0, width: width, height: height)
        stack.frame = CGRect(x: inset, y: inset, width: width - 2 * inset, height: fit)
        scroll.contentSize = CGSize(width: width, height: fit + 2 * inset)
        layoutIfNeeded()
        if let now, stack.arrangedSubviews.indices.contains(now) {
            let row = stack.arrangedSubviews[now].frame.midY + inset
            scroll.contentOffset.y = max(0, min(row - height / 2, scroll.contentSize.height - height))
        }
        glass.alpha = 0
        glass.transform = folded(to: dashes)
        let spring = KoreTokensGen.Motion.arrive
        UIView.animate(springDuration: spring.duration, bounce: 1 - spring.damping) {
            self.glass.alpha = 1
            self.glass.transform = .identity
            rail.alpha = 0
        }
        UIAccessibility.post(notification: .screenChanged, argument: now.flatMap { stack.arrangedSubviews[$0] } ?? stack.arrangedSubviews.first)
    }

    /// The card as small as the dashes it comes from.
    private func folded(to dashes: CGRect) -> CGAffineTransform {
        guard !UIAccessibility.isReduceMotionEnabled, glass.bounds.width > 0, glass.bounds.height > 0 else { return .identity }
        return CGAffineTransform(scaleX: dashes.width / glass.bounds.width, y: min(1, dashes.height / glass.bounds.height))
    }

    fileprivate func close() {
        isUserInteractionEnabled = false
        let to = rail.map { folded(to: $0.bounds) } ?? .identity
        let spring = KoreTokensGen.Motion.leave
        UIView.animate(springDuration: spring.duration, bounce: 1 - spring.damping) {
            self.glass.alpha = 0
            self.glass.transform = to
            self.rail?.alpha = 1
        } completion: { _ in
            self.removeFromSuperview()
            if let rail = self.rail, rail.window != nil { UIAccessibility.post(notification: .layoutChanged, argument: rail) }
        }
    }

    /// Placed once, for this window: another size folds it back.
    override func layoutSubviews() {
        super.layoutSubviews()
        if isUserInteractionEnabled, bounds.size != opened { close() }
    }

    /// The card's own padding is not "outside".
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        !glass.frame.contains(touch.location(in: self))
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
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
