import QuartzCore
import UIKit

/// The "Tutto istantaneo" bench (bench/instant.md). The frame hook and the
/// launch marks are always on (a display link that fires once); the main
/// thread watch and the scroll and typing drivers only run with
/// `-KorePerfBench YES`, which `scripts/perf-gate.sh` passes.
@MainActor
enum PerfBench {
    static let on = UserDefaults.standard.bool(forKey: "KorePerfBench")

    /// With the bench on and `-KoreBenchLinks <file>`, each `korenative://`
    /// link the harness writes there, one per line, is opened as if tapped.
    /// A simulator asks "Open in Kore Native?" before every `simctl openurl`,
    /// and nothing on a CI runner can answer it. The harness moves a whole
    /// file into place; it is read and removed here.
    static func watchLinks(_ handle: @escaping (URL) -> Void) {
        guard on, linkWatch == nil, let path = UserDefaults.standard.string(forKey: "KoreBenchLinks"), !path.isEmpty else { return }
        linkWatch = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
                try? FileManager.default.removeItem(atPath: path)
                for line in text.split(whereSeparator: \.isNewline) {
                    if let url = URL(string: String(line)) { handle(url) }
                }
            }
        }
    }
    private static var linkWatch: Task<Void, Never>?

    /// Runs `body` on the first display refresh after now: the frame the
    /// current changes were committed for is on its way to the screen.
    static func afterNextFrame(_ body: @escaping () -> Void) {
        FrameOnce(body).start()
    }

    /// Records `name` as the time since the process started, on the next
    /// frame, once per process.
    static func launchMark(_ name: String) {
        guard !marked.contains(name) else { return }
        marked.insert(name)
        afterNextFrame { Perf.shared.record(name, ms: Perf.msSinceProcessStart()) }
    }
    private static var marked: Set<String> = []

    /// With the bench on, `lap_<name> <ms>`: how far into a running
    /// `note_open` this point is (where an open spends its time).
    static func lap(_ name: String, of timer: String = "note_open") {
        guard on, let ms = Perf.shared.elapsed(timer) else { return }
        print(String(format: "[kore-native] lap_%@ %.2f", name, ms))
    }

    /// With the bench on, `at_<name> <ms since the process started>`, once:
    /// where a cold launch spends its time.
    static func stamp(_ name: String) {
        guard on, !stamped.contains(name) else { return }
        stamped.insert(name)
        print(String(format: "[kore-native] at_%@ %.1f", name, Perf.msSinceProcessStart()))
    }
    private static var stamped: Set<String> = []

    static func start() {
        guard on else { return }
        MainThreadWatch.shared.install()
    }

    /// `korenative://bench?do=scroll&secs=4`, `do=type&n=60`, `do=days&n=10`, `do=focus`, `do=control`.
    static func run(_ items: [URLQueryItem]) {
        guard on else { return }
        let value = { (name: String) in items.first(where: { $0.name == name })?.value }
        switch value("do") {
        case "scroll":
            ScrollDriver(seconds: Double(value("secs") ?? "") ?? 4).start()
        case "type":
            TypeDriver(count: Int(value("n") ?? "") ?? 60).start()
        case "days":
            DayDriver(count: Int(value("n") ?? "") ?? 10).start()
        case "focus":
            focus()
        case "control":
            focusControl()
        default:
            break
        }
    }

    /// A tap into the open note, up to the frame that shows its caret:
    /// `focus_ready`; `focus_ours`, the part of it spent in Kore's own code (the
    /// keyboard's bar, the caret's line, the selection); and `focus_layout`,
    /// the part spent laying the note's text view out. The rest is the
    /// system's keyboard and SwiftUI's layout around the note. The first one after a launch is the
    /// first keyboard, which costs the most.
    private static func focus() {
        guard let view = scroller(where: { $0 is NoteTextView }) as? NoteTextView else { print("[kore-native] bench_error no_editor"); return }
        let text = view.textStorage.string as NSString
        let middle = text.lineRange(for: NSRange(location: text.length / 2, length: 0)).location
        ours = 0
        layout = 0
        let asked = CACurrentMediaTime()
        view.selectedRange = NSRange(location: middle, length: 0)
        view.becomeFirstResponder()
        view.scrollRangeToVisible(view.selectedRange)
        afterNextFrame {
            print(String(format: "[kore-native] focus_ready %.2f", (CACurrentMediaTime() - asked) * 1000))
            print(String(format: "[kore-native] focus_ours %.2f", ours * 1000))
            print(String(format: "[kore-native] focus_layout %.2f", layout))
            view.resignFirstResponder()
            print("[kore-native] bench_done focus")
        }
    }

    /// The same tap with none of Kore in it, `focus_control`: a plain text
    /// view alone in the window. What a tap into a note takes over this one
    /// is Kore's. It replaces the app's pages, so it is a launch's last step.
    private static func focusControl() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) else { print("[kore-native] bench_error no_window"); return }
        let page = UIViewController()
        let text = UITextView(usingTextLayoutManager: true)
        text.frame = window.bounds
        page.view.addSubview(text)
        window.rootViewController = page
        window.layoutIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let asked = CACurrentMediaTime()
            text.becomeFirstResponder()
            afterNextFrame {
                print(String(format: "[kore-native] focus_control %.2f", (CACurrentMediaTime() - asked) * 1000))
                print("[kore-native] bench_done control")
            }
        }
    }

    /// Milliseconds the note's text view took to lay out since the last focus
    /// bench, outside what `ours` counts.
    private static var layout: Double = 0

    static func laidOut(ms: Double) {
        Perf.shared.record("view_layout", ms: ms)
        if depth == 0 { layout += ms }
    }

    /// Seconds spent between `enter` and its `leave` since the last focus bench.
    private static var ours: CFTimeInterval = 0
    private static var depth = 0
    private static var entered: CFTimeInterval = 0

    /// Marks Kore's own code on the way to a caret; the inner of two counts once.
    static func enter() {
        guard on else { return }
        if depth == 0 { entered = CACurrentMediaTime() }
        depth += 1
    }

    static func leave() {
        guard on else { return }
        depth -= 1
        if depth == 0 { ours += CACurrentMediaTime() - entered }
    }

    /// The tallest scroll view on screen: the open note's text, or the list.
    static func mainScroller() -> UIScrollView? {
        scroller { $0.contentSize.height > $0.bounds.height * 2 }
    }

    static func scroller(where fits: (UIScrollView) -> Bool) -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var best: UIScrollView?
        func walk(_ view: UIView) {
            if view.isHidden || view.alpha < 0.01 { return }
            if let scroll = view as? UIScrollView, let window = scroll.window,
               window.bounds.intersects(scroll.convert(scroll.bounds, to: window)), fits(scroll),
               scroll.bounds.height > (best?.bounds.height ?? 200) || (scroll is NoteTextView && !(best is NoteTextView)) {
                best = scroll
            }
            view.subviews.forEach(walk)
        }
        windows.filter(\.isKeyWindow).forEach(walk)
        return best
    }
}

/// One display refresh, then `body`.
@MainActor
private final class FrameOnce: NSObject {
    private var body: (() -> Void)?
    private var link: CADisplayLink?
    private var me: FrameOnce?

    init(_ body: @escaping () -> Void) { self.body = body }

    func start() {
        me = self
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        link?.invalidate()
        link = nil
        body?()
        body = nil
        me = nil
    }
}

/// The longest stretch the main thread went without returning to its run
/// loop: from waking up to going back to sleep. Every stretch over 50 ms is
/// logged as `main_stall`, and the drivers read the longest of their run.
@MainActor
final class MainThreadWatch {
    static let shared = MainThreadWatch()
    private var observer: CFRunLoopObserver?
    private var woke: UInt64 = 0
    private(set) var longest: Double = 0

    func install() {
        guard observer == nil else { return }
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, Int.max) { _, activity in
            MainActor.assumeIsolated { MainThreadWatch.shared.heard(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        woke = DispatchTime.now().uptimeNanoseconds
    }

    private func heard(_ activity: CFRunLoopActivity) {
        let now = DispatchTime.now().uptimeNanoseconds
        if activity == .afterWaiting { woke = now; return }
        guard woke > 0 else { return }
        let ms = Double(now - woke) / 1_000_000
        woke = 0
        longest = max(longest, ms)
        if ms > 50 { print(String(format: "[kore-native] main_stall %.2f at %.0f", ms, Perf.msSinceProcessStart())) }
    }

    /// A stretch under way starts again from here: what came before (the
    /// keyboard opening, say) is not the next driver's.
    func reset() {
        longest = 0
        if woke > 0 { woke = DispatchTime.now().uptimeNanoseconds }
    }
}

/// Frame intervals while a driver runs: frames per second, the 95th
/// percentile interval and the longest one.
@MainActor
private final class FrameLog {
    private var last: CFTimeInterval = 0
    private(set) var intervals: [Double] = []
    /// Refreshes the screen had and the app missed.
    private var dropped = 0

    func tick(_ link: CADisplayLink) {
        if last > 0 {
            intervals.append((link.timestamp - last) * 1000)
            let missed = max(0, Int(((link.timestamp - last) / link.duration).rounded()) - 1)
            dropped += missed
            // Where in the run it fell, and whether the main thread was busy.
            if missed > 0 {
                print(String(format: "[kore-native] missed %d after %d frames, longest stall %.1f", missed, intervals.count, MainThreadWatch.shared.longest))
            }
        }
        last = link.timestamp
    }

    /// The next tick starts a new stretch.
    func pause() { last = 0 }

    func report(_ prefix: String) {
        let sorted = intervals.sorted()
        guard !sorted.isEmpty else { return }
        let total = intervals.reduce(0, +)
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        Perf.shared.record("\(prefix)_fps", ms: Double(intervals.count) / (total / 1000))
        Perf.shared.record("\(prefix)_frame_p95", ms: p95)
        Perf.shared.record("\(prefix)_frame_max", ms: sorted.last!)
        Perf.shared.record("\(prefix)_dropped", ms: Double(dropped))
        Perf.shared.record("\(prefix)_stall_max", ms: MainThreadWatch.shared.longest)
    }
}

private func benchLink(_ target: Any, _ selector: Selector) -> CADisplayLink {
    let link = CADisplayLink(target: target, selector: selector)
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    link.add(to: .main, forMode: .common)
    return link
}

/// Scrolls the main scroller down for half the time and back up, a fixed
/// distance per frame, as a steady fling does.
@MainActor
private final class ScrollDriver: NSObject {
    private let seconds: Double
    private var link: CADisplayLink?
    private var me: ScrollDriver?
    private weak var scroll: UIScrollView?
    private let frames = FrameLog()
    private var started: CFTimeInterval = 0

    init(seconds: Double) { self.seconds = seconds }

    func start() {
        guard let scroll = PerfBench.mainScroller() else { print("[kore-native] bench_error no_scroller"); return }
        self.scroll = scroll
        me = self
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
        MainThreadWatch.shared.reset()
        link = benchLink(self, #selector(tick))
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let scroll else { finish(); return }
        if started == 0 { started = link.timestamp; MainThreadWatch.shared.reset() }
        frames.tick(link)
        let elapsed = link.timestamp - started
        guard elapsed < seconds else { finish(); return }
        let step: CGFloat = 40 // points a frame: 4,800 pt/s at 120 Hz
        let top = -scroll.adjustedContentInset.top
        let bottom = max(top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
        let down = elapsed < seconds / 2
        let y = min(bottom, max(top, scroll.contentOffset.y + (down ? step : -step)))
        scroll.contentOffset = CGPoint(x: scroll.contentOffset.x, y: y)
    }

    private func finish() {
        link?.invalidate()
        link = nil
        frames.report("scroll")
        print("[kore-native] bench_done scroll")
        me = nil
    }
}

/// Swipes Daily a day back every 0.7 s, then forward again, through the
/// pager as a finger does: the strip moves as it lifts, the page slides for
/// 0.35 s and rests. Frames count while the page moves; what is got ready at
/// rest, between two swipes, shows only in the longest stall.
@MainActor
private final class DayDriver: NSObject {
    private let count: Int
    private var link: CADisplayLink?
    private var me: DayDriver?
    private let frames = FrameLog()
    private var pager: UIScrollView?
    private var started: CFTimeInterval = 0
    private var swipes = 0
    private var from: CGFloat = 0
    private var moving = false

    init(count: Int) { self.count = count }

    func start() {
        pager = PerfBench.scroller { $0.isPagingEnabled }
        guard pager != nil else { print("[kore-native] bench_error no_pager"); return }
        me = self
        MainThreadWatch.shared.reset()
        link = benchLink(self, #selector(tick))
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let pager else { return }
        if moving {
            frames.tick(link)
            let t = min(1, (link.timestamp - started) / 0.35), width = pager.bounds.width
            let by = swipes <= count / 2 ? -width : width
            pager.contentOffset.x = from + by * (1 - pow(1 - t, 3))
            guard t == 1 else { return }
            moving = false
            frames.pause()
            pager.delegate?.scrollViewDidEndDecelerating?(pager)
        } else if link.timestamp - started >= 0.7 {
            guard swipes < count else { finish(); return }
            swipes += 1
            started = link.timestamp
            moving = true
            from = pager.contentOffset.x
            frames.tick(link)
            var target = CGPoint(x: from + (swipes <= count / 2 ? -1 : 1) * pager.bounds.width, y: 0)
            pager.delegate?.scrollViewWillEndDragging?(pager, withVelocity: .zero, targetContentOffset: &target)
        }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        frames.report("days")
        print("[kore-native] bench_done days")
        me = nil
    }
}

/// Types into the open note one character a frame through UIKeyInput, the
/// path the keyboard takes, then deletes them the same way.
@MainActor
private final class TypeDriver: NSObject {
    private let count: Int
    private var link: CADisplayLink?
    private var me: TypeDriver?
    private weak var view: UITextView?
    private let frames = FrameLog()
    private var sent = 0
    private let words = Array("the quick brown fox jumps over the lazy dog ")

    init(count: Int) { self.count = count }

    func start() {
        guard let view = PerfBench.mainScroller() as? UITextView else { print("[kore-native] bench_error no_editor"); return }
        self.view = view
        me = self
        // Entering the note, in its two parts: the keyboard and its bar, then
        // the jump to the caret.
        MainThreadWatch.shared.reset()
        let asked = CACurrentMediaTime()
        view.becomeFirstResponder()
        let focused = CACurrentMediaTime()
        // Into the middle of the note, at the start of a line.
        let text = view.textStorage.string as NSString
        let middle = text.lineRange(for: NSRange(location: text.length / 2, length: 0)).location
        view.selectedRange = NSRange(location: middle, length: 0)
        view.scrollRangeToVisible(view.selectedRange)
        let jumped = CACurrentMediaTime()
        // Two frames to settle the caret's scroll before the clock starts.
        PerfBench.afterNextFrame { PerfBench.afterNextFrame { [self] in
            print(String(format: "[kore-native] type_focus %.2f", (focused - asked) * 1000))
            print(String(format: "[kore-native] type_jump %.2f", (jumped - focused) * 1000))
            print(String(format: "[kore-native] type_enter_stall %.2f", MainThreadWatch.shared.longest))
            MainThreadWatch.shared.reset()
            link = benchLink(self, #selector(tick))
        } }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let view else { finish(); return }
        frames.tick(link)
        guard sent < count * 2 else { finish(); return }
        // As UIKit hands a key to the editor: asked first, then changed.
        let typing = sent < count
        let caret = view.selectedRange
        let range = typing ? caret : NSRange(location: max(0, caret.location - 1), length: caret.location > 0 ? 1 : 0)
        let key = typing ? String(words[sent % words.count]) : ""
        if view.delegate?.textView?(view, shouldChangeTextIn: range, replacementText: key) ?? true {
            if typing { view.insertText(key) } else { view.deleteBackward() }
            view.delegate?.textViewDidChange?(view)
        }
        sent += 1
    }

    private func finish() {
        link?.invalidate()
        link = nil
        frames.report("type")
        view?.resignFirstResponder()
        print("[kore-native] bench_done type")
        me = nil
    }
}
