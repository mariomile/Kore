import UIKit

/// The jump list the bar's title and the note's menu open: a glass card that drops from under
/// the bar. A tap outside, or a pick, folds it back.
final class OutlinePanel: UIControl {
    private static let width: CGFloat = 272
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let now: Int?
    private var opened = CGSize.zero

    init(entries: [NoteHeading], now: Int?, onPick: @escaping (Int) -> Void) {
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
            row.title = entry.name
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

    /// `top`: the middle of the bar's lower edge, in the window.
    func open(from top: CGPoint, in window: UIWindow) {
        frame = window.bounds
        opened = bounds.size
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        window.addSubview(self)
        let safe = window.safeAreaInsets, inset = Tokens.space1 + 2
        let width = min(Self.width, window.bounds.width - 2 * Tokens.space4)
        let fit = stack.systemLayoutSizeFitting(CGSize(width: width - 2 * inset, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let height = min(fit + 2 * inset, (window.bounds.height - safe.top - safe.bottom) * 0.6)
        // Scaled about its top edge, where the title it comes from is.
        glass.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        glass.frame = CGRect(x: top.x - width / 2, y: top.y + Tokens.space1, width: width, height: height)
        scroll.frame = CGRect(x: 0, y: 0, width: width, height: height)
        stack.frame = CGRect(x: inset, y: inset, width: width - 2 * inset, height: fit)
        scroll.contentSize = CGSize(width: width, height: fit + 2 * inset)
        layoutIfNeeded()
        if let now, stack.arrangedSubviews.indices.contains(now) {
            let row = stack.arrangedSubviews[now].frame.midY + inset
            scroll.contentOffset.y = max(0, min(row - height / 2, scroll.contentSize.height - height))
        }
        glass.alpha = 0
        glass.transform = folded
        let spring = KoreTokensGen.Motion.arrive
        UIView.koreAnimate(springDuration: spring.duration, bounce: 1 - spring.damping) {
            self.glass.alpha = 1
            self.glass.transform = .identity
        }
        UIAccessibility.post(notification: .screenChanged, argument: now.flatMap { stack.arrangedSubviews[$0] } ?? stack.arrangedSubviews.first)
    }

    private var folded: CGAffineTransform {
        ReduceMotion.isOn ? .identity : CGAffineTransform(scaleX: 0.92, y: 0.92)
    }

    func close() {
        isUserInteractionEnabled = false
        let spring = KoreTokensGen.Motion.leave
        UIView.koreAnimate(springDuration: spring.duration, bounce: 1 - spring.damping) {
            self.glass.alpha = 0
            self.glass.transform = self.folded
        } completion: { _ in
            self.removeFromSuperview()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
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

extension NoteTextView {
    func followOutline() {
        guard let sections, !sections.isEmpty, !isFirstResponder else {
            picked = nil
            onSection?(nil)
            return
        }
        onSection?(currentSection().map { sections[$0].name } ?? "Outline")
    }

    /// The jump list, under the bar. It is for reading: the keyboard goes
    /// down first, and what was typed is in the list.
    func openOutline() {
        _ = resignFirstResponder()
        guard let window, let sections, !sections.isEmpty else { return }
        Haptics.selection()
        let panel = OutlinePanel(entries: sections, now: currentSection()) { [weak self] in self?.reveal($0) }
        panel.open(from: convert(CGPoint(x: bounds.midX, y: bounds.minY + adjustedContentInset.top), to: window), in: window)
        outlinePanel = panel
    }

    /// The section on screen: the last heading above the top third of the
    /// page, a line that goes down to the page's foot over the last screen,
    /// so the short sections at the end light up too.
    /// Read from the line drawn there, never by placing each heading: that
    /// lays out the whole note, which TextKit then renumbers on every key.
    func currentSection() -> Int? {
        if isTracking { picked = nil }
        guard let sections else { return nil }
        if let picked { return sections.lastIndex { $0.location <= picked } }
        let page = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        let top = contentOffset.y + adjustedContentInset.top, last = max(0, contentSize.height - page)
        let end = last > 0 ? min(1, max(0, 1 - (last - top) / min(last, page))) : 0
        let line = top + page * (1 + 2 * end) / 3
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        // The lines on screen are laid out; a point lookup can land on
        // TextKit's estimate for the text above them.
        guard let viewport = layout.textViewportLayoutController.viewportRange else { return nil }
        let y = line - textContainerInset.top
        var offset: Int?
        layout.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            return fragment.layoutFragmentFrame.maxY < y && fragment.rangeInElement.endLocation.compare(viewport.endLocation) == .orderedAscending
        }
        guard let offset else { return nil }
        return sections.lastIndex { $0.location <= offset }
    }
}
