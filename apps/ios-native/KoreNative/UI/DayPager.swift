import SwiftUI
import UIKit

/// Daily's days side by side: a sideways drag on the page pulls the day before
/// or after in under the finger and snaps to it, unless it is a block's
/// (`BlockSelector`): one to the left on it, or any while typing. A swipe only
/// moves pages that are already there. The two days either side of the one
/// shown are built ahead, one at a time, while nothing moves: building one
/// (an editor, its header and footer, the note styled) takes several frames.
struct DayPager<Page: View>: UIViewControllerRepresentable {
    /// The day on show.
    let day: Date
    /// A day picked elsewhere (the strip, the month) slides in when it is beside this one.
    var slides = true
    /// The day the pages are heading to, while they move.
    let onHeading: (Date) -> Void
    /// A swipe came to rest on a day.
    let onRest: (Date) -> Void
    @ViewBuilder let page: (Date) -> Page

    func makeUIViewController(context: Context) -> DayPagerController {
        let controller = DayPagerController(day: day)
        update(controller, context)
        return controller
    }

    func updateUIViewController(_ controller: DayPagerController, context: Context) {
        update(controller, context)
        controller.show(day, slides: slides)
    }

    private func update(_ controller: DayPagerController, _ context: Context) {
        // Each page is hosted on its own: what it reads of the screen around
        // it goes along, again when it changes (the tab bar leaves for the
        // keyboard). It runs on to the bottom edge, under the bar: what is
        // pinned to its foot stands clear of the home indicator's strip too.
        let tabFront = context.environment.tabFront
        controller.makePage = { day, foot in
            AnyView(page(day).environment(\.tabBarClearance, foot).environment(\.tabFront, tabFront)
                .ignoresSafeArea(.container, edges: .bottom))
        }
        controller.keepClear(of: context.environment.tabBarClearance, keyboardIsDown: context.environment.keyboardIsDown)
        controller.onHeading = onHeading
        controller.onRest = onRest
    }
}

final class DayPagerController: UIViewController, UIScrollViewDelegate {
    var makePage: (Date, CGFloat) -> AnyView = { _, _ in AnyView(EmptyView()) }
    /// What covers the foot of a page, which the page reads: the tab bar over
    /// the home indicator's strip, and neither while the keyboard is up.
    private var foot: CGFloat = 0 {
        didSet {
            guard foot != oldValue else { return }
            for (index, host) in pages { host.rootView = makePage(day(index), foot) }
        }
    }
    private var clearance: CGFloat = 0
    private var keyboardIsDown = false
    private var homeStrip: CGFloat = 0
    var onHeading: (Date) -> Void = { _ in }
    var onRest: (Date) -> Void = { _ in }

    /// Days kept ready on each side.
    private static let reach = 2
    /// Pages the scroll view has room for on each side of `anchor`: more
    /// than anyone swipes in one go, and the page starts over from a day
    /// jumped to.
    private static let room = 400

    private let scroll = UIScrollView()
    private var pages: [Int: UIHostingController<AnyView>] = [:]
    /// The day at offset 0 of the pages' numbers.
    private var anchor: Date
    /// The page at rest, by its distance from `anchor` in days.
    private var current = 0
    private var sliding = false
    private var upkeep: DispatchWorkItem?

    init(day: Date) {
        anchor = day
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scroll.isPagingEnabled = true
        scroll.isScrollEnabled = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.scrollsToTop = false
        scroll.delegate = self
        view.addSubview(scroll)
    }

    func keepClear(of clearance: CGFloat, keyboardIsDown: Bool) {
        (self.clearance, self.keyboardIsDown) = (clearance, keyboardIsDown)
        measureFoot()
    }

    private func measureFoot() {
        // Off screen the strip is as it was; the first layout reads it, before any page is built.
        if let window = viewIfLoaded?.window { homeStrip = window.safeAreaInsets.bottom }
        foot = keyboardIsDown ? clearance + homeStrip : clearance
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        measureFoot()
        guard view.bounds.width > 0, scroll.frame != view.bounds else { return }
        let resized = scroll.frame.width != view.bounds.width
        scroll.frame = view.bounds
        scroll.contentSize = CGSize(width: view.bounds.width * CGFloat(2 * Self.room + 1), height: view.bounds.height)
        if resized { scroll.contentOffset = CGPoint(x: x(current), y: 0) }
        build(current)
        // The days beside it take the new size (the keyboard's, each frame
        // of its way up) once nothing moves.
        pages[current]?.view.frame = frame(current)
        tidyLater()
    }

    /// Shows `target`: the day beside this one slides in as a swipe would,
    /// any other takes the page's place.
    func show(_ target: Date, slides: Bool) {
        let index = index(of: target)
        guard index != current else { return }
        guard view.bounds.width > 0 else { anchor = target; current = 0; return }
        let beside = abs(index - current) == 1, far = abs(index) > Self.room / 2
        current = index
        // A drag or a glide still under way ends here, and not where it was going.
        sliding = true
        scroll.panGestureRecognizer.isEnabled = false
        scroll.panGestureRecognizer.isEnabled = true
        guard slides, beside, !far else {
            if far { start(from: target) }
            build(current)
            scroll.setContentOffset(CGPoint(x: x(current), y: 0), animated: false)
            sliding = false
            front()
            tidyLater()
            return
        }
        build(index)
        front()
        UIView.animate(springDuration: 0.35, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.scroll.contentOffset = CGPoint(x: self.x(index), y: 0)
        } completion: { _ in
            self.sliding = false
            self.tidyLater()
        }
    }

    // MARK: Pages

    private func index(of day: Date) -> Int { Calendar.current.dateComponents([.day], from: anchor, to: day).day ?? 0 }
    private func day(_ index: Int) -> Date { Calendar.current.date(byAdding: .day, value: index, to: anchor) ?? anchor }
    private func x(_ index: Int) -> CGFloat { CGFloat(Self.room + index) * view.bounds.width }
    private func frame(_ index: Int) -> CGRect { CGRect(origin: CGPoint(x: x(index), y: 0), size: view.bounds.size) }

    private func start(from day: Date) {
        pages.keys.forEach(drop)
        anchor = day
        current = 0
    }

    private func build(_ index: Int) {
        guard pages[index] == nil else { return }
        let host = UIHostingController(rootView: makePage(day(index), foot))
        host.view.backgroundColor = .clear
        // The screen already shrinks for the keyboard.
        host.safeAreaRegions = .container
        pages[index] = host
        addChild(host)
        host.view.frame = frame(index)
        scroll.addSubview(host.view)
        host.didMove(toParent: self)
        front()
    }

    /// Only the day on show is there for VoiceOver and for a tap on the
    /// status bar, which scrolls to the top when one view answers.
    private func front() {
        func mark(_ view: UIView, _ shown: Bool) {
            (view as? UIScrollView)?.scrollsToTop = shown
            view.subviews.forEach { mark($0, shown) }
        }
        for (index, host) in pages {
            host.view.accessibilityElementsHidden = index != current
            mark(host.view, index == current)
        }
    }

    private func drop(_ index: Int) {
        guard let host = pages.removeValue(forKey: index) else { return }
        // Emptied first: the editor leaves the page as any screen it is on
        // does, and saves what was typed.
        host.rootView = AnyView(EmptyView())
        host.view.layoutIfNeeded()
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
    }

    /// The days either side got ready and the far ones let go, one page at a
    /// time, once nothing has moved for a moment.
    private func tidyLater(after delay: TimeInterval = 0.1) {
        upkeep?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.tidy() }
        upkeep = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func tidy() {
        guard !sliding, !scroll.isTracking, !scroll.isDecelerating else { tidyLater(); return }
        for (index, host) in pages where host.view.frame != frame(index) { host.view.frame = frame(index) }
        let wanted = (1...Self.reach).flatMap { [current - $0, current + $0] }
        if let next = wanted.first(where: { pages[$0] == nil }) {
            build(next)
            pages[next]?.view.layoutIfNeeded()
            front()
        } else if let far = pages.keys.first(where: { abs($0 - current) > Self.reach }) {
            drop(far)
        } else {
            return
        }
        tidyLater(after: 0.05)
    }

    // MARK: Scrolling

    private func rest() {
        guard !sliding else { return }
        current = Int((scroll.contentOffset.x / max(1, view.bounds.width)).rounded()) - Self.room
        front()
        onRest(day(current))
        tidyLater()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard view.bounds.width > 0, !sliding else { return }
        let page = scroll.contentOffset.x / view.bounds.width - CGFloat(Self.room)
        // Swiped further than the days got ready.
        build(Int(page.rounded(.down)))
        build(Int(page.rounded(.up)))
        // Past halfway under the finger, the strip moves on.
        if scroll.isTracking { onHeading(day(Int(page.rounded()))) }
    }

    /// Where a flick will land, the moment the finger lifts: the strip moves
    /// before the page does.
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        onHeading(day(Int((targetContentOffset.pointee.x / max(1, view.bounds.width)).rounded()) - Self.room))
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { rest() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { rest() }

    /// VoiceOver's own page turn.
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { rest() }

    /// A finger took over from the slide.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { sliding = false }
}
