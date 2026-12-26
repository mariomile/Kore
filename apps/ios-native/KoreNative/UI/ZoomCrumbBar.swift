import UIKit

/// The zoom's way back: the path above the block as tappable crumbs, in one
/// glass capsule that scrolls when the path is long (Tauri's breadcrumb).
final class ZoomCrumbBar: UIView {
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let scroll = UIScrollView()
    /// The arrow, then the crumbs with a mark between them.
    private var pieces: [UIView] = []
    /// Their widths, measured once: the page asks for the bar's size on every
    /// frame of a scroll, and a title can be a whole paragraph.
    private lazy var widths = ownWidths()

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
        let back = UIImageView(image: UIImage.kore("ChevronLeft", size: 18))
        back.tintColor = Tokens.text
        back.contentMode = .center
        pieces.append(back)
        for (index, crumb) in crumbs.enumerated() {
            if index > 0 {
                let sep = UILabel()
                sep.text = "\u{203A}"
                sep.font = .systemFont(ofSize: 15)
                sep.textColor = Tokens.textMuted
                pieces.append(sep)
            }
            var config = UIButton.Configuration.plain()
            config.title = crumb.title
            config.titleLineBreakMode = .byTruncatingTail
            config.baseForegroundColor = Tokens.text
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Tokens.space2, bottom: 0, trailing: Tokens.space2)
            let button = UIButton(configuration: config)
            button.accessibilityLabel = "Back to \(crumb.title)"
            button.addAction(UIAction { _ in crumb.go() }, for: .touchUpInside)
            pieces.append(button)
        }
        for piece in pieces { scroll.addSubview(piece) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (bar: ZoomCrumbBar, _: UITraitCollection) in
            bar.widths = bar.ownWidths()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func ownWidths() -> [CGFloat] {
        pieces.map { $0.intrinsicContentSize.width.rounded(.up) }
    }

    /// The pieces side by side, each at its own width: a stack gave the room
    /// of a long path to its first pieces. Titles too long for `size` share
    /// what the others leave and end in "…".
    private func frames(in size: CGSize) -> [CGRect] {
        let titles = zip(pieces, widths).filter { $0.0 is UIButton }.map(\.1)
        let around = 2 * Tokens.space3 + Tokens.space1 + widths.reduce(0, +) - titles.reduce(0, +)
        let longest = Self.longestTitle(of: titles, in: size.width - around)
        var next = Tokens.space3
        return zip(pieces, widths).enumerated().map { index, piece in
            let width = piece.0 is UIButton ? min(piece.1, longest) : piece.1
            let frame = CGRect(x: next, y: 0, width: width, height: size.height)
            next = frame.maxX + (index == 0 ? Tokens.space1 : 0)
            return frame
        }
    }

    /// The width no title may pass for all to fit in `room`: the short ones
    /// keep theirs, the long ones share the rest. A path that would leave
    /// them too narrow to read scrolls instead.
    private static func longestTitle(of titles: [CGFloat], in room: CGFloat) -> CGFloat {
        var left = room
        for (index, width) in titles.sorted().enumerated() {
            let share = (left / CGFloat(titles.count - index)).rounded(.down)
            if width > share { return max(share, 88) }
            left -= width
        }
        return .infinity
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: (frames(in: size).last?.maxX ?? 0) + Tokens.space3, height: 40)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        scroll.frame = glass.bounds
        let places = frames(in: bounds.size)
        for (piece, place) in zip(pieces, places) { piece.frame = place }
        scroll.contentSize = CGSize(width: (places.last?.maxX ?? 0) + Tokens.space3, height: bounds.height)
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
