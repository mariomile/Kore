import UIKit

/// The zoom's way back: the path above the block as tappable crumbs, in one
/// glass capsule that scrolls when the path is long (Tauri's breadcrumb).
final class ZoomCrumbBar: UIView {
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scroll = UIScrollView()
    private let stack = UIStackView()

    /// The swipe back, on the zoomed page while its bar is up.
    private let back = UIPanGestureRecognizer()
    private let leave: (() -> Void)?
    /// The swipes of the views around the page, off while it is zoomed.
    private var around: [UIGestureRecognizer] = []

    /// `up` is the swipe back: one level out (the blocks grill, Mario
    /// 2026-12-19), the crumbs' last but one, the note at the top.
    init(crumbs: [(title: String, go: () -> Void)], up: @escaping () -> Void) {
        leave = up
        super.init(frame: .zero)
        back.maximumNumberOfTouches = 1
        back.delegate = self
        back.addTarget(self, action: #selector(swipedBack))
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
        scroll.showsHorizontalScrollIndicator = false
        glass.contentView.addSubview(scroll)
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 0
        scroll.addSubview(stack)
        // The row keeps to its own width as its words change, each piece at its own size.
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: Tokens.space3),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -Tokens.space3),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        let back = UIImageView(image: UIImage.kore("ChevronLeft", size: 18))
        back.tintColor = Tokens.text
        back.setContentHuggingPriority(.required, for: .horizontal)
        back.setContentCompressionResistancePriority(.required, for: .horizontal)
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
    }
}

// MARK: Swipe back

/// Zoomed into a block, a swipe back steps out one level (to the item or
/// section around it, then the whole note); the next one closes the note. The swipes around the page are off meanwhile: a note opened from
/// its row has some of the system's, and no delegate of ours is asked about them.
extension ZoomCrumbBar: UIGestureRecognizerDelegate {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        around.forEach { $0.isEnabled = true }
        around = []
        back.view?.removeGestureRecognizer(back)
        guard window != nil, let page = superview else { return }
        page.addGestureRecognizer(back)
        var host = page.superview
        while let view = host {
            if !(view is UIScrollView) {
                around += (view.gestureRecognizers ?? []).filter { $0 is UIPanGestureRecognizer && $0.isEnabled }
            }
            // What is around the note's own stack (a sheet, a sidebar) keeps its drags.
            host = view.next is UINavigationController ? nil : view.superview
        }
        around.forEach { $0.isEnabled = false }
    }

    @objc private func swipedBack() {
        if back.state == .began { leave?() }
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === back else { return super.gestureRecognizerShouldBegin(g) }
        // Rightward and mostly sideways, as the app's other swipes back.
        let v = back.velocity(in: self)
        return v.x > 0 && abs(v.x) > abs(v.y) * 1.5 && !back.startsOnSidewaysScroller
    }

    /// A sideways drag on a block is the block's.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        g === back && other.delegate is BlockSelector
    }

    /// The daily pager waits for it: the first swipe leaves the zoom, not the day.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard g === back, let page = back.view, let host = (other.view as? UIScrollView), other === host.panGestureRecognizer else { return false }
        return host !== page && page.isDescendant(of: host)
    }
}
