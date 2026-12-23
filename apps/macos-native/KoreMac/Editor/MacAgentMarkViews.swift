import AppKit
import SwiftUI

/// Whether a mark is open, shared by the mark and the note it lies on.
@MainActor @Observable
final class AgentMarkState {
    var hovering = false
    /// Opened with a click or the keyboard, not by the pointer over it.
    var pinned = false
    /// Its reason in place of its name.
    var reading = false
    /// How wide the mark is now, for its host to pass on every other click.
    @ObservationIgnored var width: CGFloat = 0
    @ObservationIgnored let changed: (Bool) -> Void
    /// Gives the keys back to the note.
    @ObservationIgnored let leave: () -> Void
    var isOpen: Bool { hovering || pinned }

    init(changed: @escaping (Bool) -> Void, leave: @escaping () -> Void) {
        self.changed = changed
        self.leave = leave
    }

    func close() { withAnimation(MacTokens.snappy) { (hovering, pinned) = (false, false) } }
}

/// The agent's sign on what it wrote (agent-mark.ts): after its last line a
/// caret and a turning arc while it writes; settled, its logo alone after the
/// first, in the page's quiet ink, that opens onto its name and what can be
/// done on hover or a click.
struct AgentMark: View, Equatable {
    enum Kind {
        case writing
        /// Settled this sitting: Undo takes back these writes.
        case written([AgentPresence.Write])
        /// A run still inked: when, Keep, Undo and, when it said so, Why.
        case inked(AgentRun, why: String?)
        /// Older than that: who and when.
        case signed(atMs: Int64)
        case showing
    }
    /// Where it opens: on its own line, or on a row under or over it.
    enum Side { case after, below, above }

    let agent: String
    let kind: Kind
    let opens: Side
    let state: AgentMarkState

    nonisolated static func == (one: AgentMark, other: AgentMark) -> Bool {
        guard one.agent == other.agent, one.opens == other.opens, one.state === other.state else { return false }
        return switch (one.kind, other.kind) {
        case (.writing, .writing), (.showing, .showing): true
        case (.written(let mine), .written(let theirs)): mine.map(\.id) == theirs.map(\.id)
        case (.inked(let mine, let why), .inked(let theirs, let theirWhy)):
            mine.id == theirs.id && mine.endMs == theirs.endMs && mine.writes.count == theirs.writes.count && why == theirWhy
        case (.signed(let mine), .signed(let theirs)): mine == theirs
        default: false
        }
    }

    private static let glyph: CGFloat = 16
    private static let inset: CGFloat = 2
    /// How tall it is, open or closed.
    static let row: CGFloat = 24
    /// The room its name and buttons take, and the most a reason gets.
    static let openWidth: CGFloat = 320
    static let widest: CGFloat = 460

    /// Its width while closed.
    static func restingWidth(_ kind: Kind) -> CGFloat { glyph + 2 * inset + (isWriting(kind) ? 6 : 0) }

    private static func isWriting(_ kind: Kind) -> Bool {
        if case .writing = kind { true } else { false }
    }

    /// "Claude \u{00B7} 9:41", or the day once that is over.
    static func who(_ agent: String, _ kind: Kind) -> String {
        let atMs: Int64? = switch kind {
        case .writing, .showing: nil
        case .written(let writes): writes.map(\.atMs).max()
        case .inked(let run, _): run.endMs
        case .signed(let atMs): atMs
        }
        guard let atMs else { return agent }
        let date = Date(timeIntervalSince1970: Double(atMs) / 1000)
        return "\(agent) \u{00B7} \(Calendar.current.isDateInToday(date) ? DatePrefs.time(date) : DatePrefs.shortDate(date))"
    }

    private var isLive: Bool {
        switch kind {
        case .writing, .showing: true
        case .written, .inked, .signed: false
        }
    }
    private var isOpen: Bool { state.isOpen && !isLive }

    private var label: String {
        switch kind {
        case .writing: "\(agent) is writing"
        case .written, .inked, .signed: "Written by \(Self.who(agent, kind))"
        case .showing: "\(agent) showed you this"
        }
    }

    var body: some View {
        Group {
            switch opens {
            case .after:
                HStack(spacing: 0) {
                    sign
                    if isOpen { words }
                }
                .background { if isOpen { pill } }
            case .below, .above:
                VStack(alignment: .trailing, spacing: 0) {
                    if opens == .above { row }
                    sign
                    if opens == .below { row }
                }
            }
        }
        .contentShape(Rectangle())
        .onPointer { over in withAnimation(MacTokens.snappy) { (state.hovering, state.pinned) = (over, false) } }
        .onChange(of: isOpen) {
            if !isOpen { state.reading = false }
            state.changed(isOpen)
        }
        .onExitCommand {
            state.close()
            state.leave()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("agent.mark")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { state.width = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    private var alignment: Alignment {
        switch opens {
        case .after: .leading
        case .below: .topTrailing
        case .above: .bottomTrailing
        }
    }

    /// The logo itself: a button, so the keyboard and VoiceOver open it too.
    private var sign: some View {
        HStack(spacing: 0) {
            if Self.isWriting(kind) { AgentPulse(kind: .caret).frame(width: 2, height: 18).padding(.trailing, MacTokens.space1) }
            Button { withAnimation(MacTokens.snappy) { state.pinned.toggle() } } label: {
                if isLive {
                    AgentAvatar(agent: agent, size: Self.glyph, working: Self.isWriting(kind))
                } else {
                    AgentSymbol(agent: agent, size: 12).foregroundStyle(MacTokens.textSecondary).frame(width: Self.glyph, height: Self.glyph)
                }
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel(label)
        }
        .padding(Self.inset)
        .frame(height: Self.row)
    }

    private var pill: some View {
        Capsule().fill(MacTokens.surface).overlay { Capsule().strokeBorder(MacTokens.border) }.transition(.opacity)
    }

    /// The words on a row of their own.
    @ViewBuilder private var row: some View {
        if isOpen { words.padding(.leading, MacTokens.space1).background { pill } }
    }

    private var words: some View {
        HStack(spacing: 6) {
            switch kind {
            case .writing, .showing: EmptyView()
            case .signed: text(Self.who(agent, kind))
            case .written(let writes):
                text(Self.who(agent, kind))
                if writes.contains(where: { $0.undo != nil }) {
                    undoButton("Undo what \(agent) wrote here") { MacSession.current?.agents.undo(writes, of: agent) }
                }
            case .inked(let run, let why):
                if state.reading, let why {
                    // Never narrower than the name was: the pill would
                    // slide out from under the pointer and close.
                    ZStack(alignment: .leading) {
                        text(Self.who(agent, kind)).hidden()
                        text("\u{201C}\(why)\u{201D}").help(why)
                    }
                } else {
                    text(Self.who(agent, kind))
                }
                AgentButton(title: "Keep", says: "Keep what \(agent) wrote", id: "agent.mark.keep") { AgentInk.shared.keep([run.id]) }
                undoButton("Undo \(agent)\u{2019}s changes") { MacSession.current?.undo([run]) }
                if why != nil {
                    AgentButton(title: "Why", says: "Why \(agent) wrote this", id: "agent.mark.why", isOn: state.reading) {
                        withAnimation(MacTokens.snappy) { state.reading.toggle() }
                    }
                }
            }
        }
        .padding(.leading, MacTokens.space1)
        .padding(.trailing, MacTokens.space2)
        .frame(height: Self.row)
        .transition(.opacity)
    }

    private func text(_ words: String) -> some View {
        Text(words)
            .font(MacTokens.meta)
            .foregroundStyle(MacTokens.textSecondary)
            .lineLimit(1)
            .accessibilityIdentifier("agent.mark.words")
    }

    private func undoButton(_ says: String, _ undo: @escaping () -> Void) -> some View {
        AgentButton(title: "Undo", says: says, id: "agent.mark.undo", action: undo)
    }
}

/// Holds a mark over the text. Its room for the open pill lets clicks
/// through to the words under it.
final class AgentMarkHost: NSHostingView<AgentMark> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let at = convert(point, from: superview)
        let mark = rootView
        let sign: Bool = switch mark.opens {
        case .after: at.x <= mark.state.width
        case .below: at.x >= bounds.maxX - (at.y < AgentMark.row ? AgentMark.restingWidth(mark.kind) : mark.state.isOpen ? mark.state.width : 0)
        case .above: at.x >= bounds.maxX - (at.y >= AgentMark.row ? AgentMark.restingWidth(mark.kind) : mark.state.isOpen ? mark.state.width : 0)
        }
        return sign ? super.hitTest(point) : nil
    }
}

/// The pen under one line an agent shows: a highlight swept in from the
/// left, the words staying on top of it.
final class AgentPenStroke: NSView {
    static let sweep: TimeInterval = 0.7
    private let fill = CALayer()

    init(agent: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.addSublayer(fill)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(agent) is showing you this")
        setAccessibilityIdentifier("agent.pen")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            fill.backgroundColor = MacTokens.ns(.accent).withAlphaComponent(dark ? 0.32 : 0.20).cgColor
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    func sweepIn() {
        layoutSubtreeIfNeeded()
        let sweep = CABasicAnimation(keyPath: "transform.translation.x")
        sweep.fromValue = -bounds.width
        sweep.toValue = 0
        sweep.duration = Self.sweep
        sweep.timingFunction = MacTokens.easeSwift
        fill.add(sweep, forKey: "sweep")
    }
}

/// Fresh ink over one line an agent just wrote: a cover in the page's colour
/// slides off to the right and leaves the letters in the accent, which then
/// dry into the text's own colour under them.
final class AgentInkView: NSView {
    static let duration: TimeInterval = 2.2
    private let ink = CALayer()
    private let cover = CALayer()

    /// Nil where the line has no letters to draw: folded away, or not laid out.
    init?(of range: NSRange, in view: MacNoteTextView) {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let fragment = layout.textLayoutFragment(for: start), !(fragment is MacFoldedFragment) else { return nil }
        let surface = fragment.renderingSurfaceBounds.integral
        let scale = view.window?.backingScaleFactor ?? 2
        guard surface.width >= 1, surface.height >= 1,
              let letters = Self.letters(of: fragment, surface: surface, scale: scale, appearance: view.effectiveAppearance) else { return nil }
        let origin = view.textContainerOrigin
        super.init(frame: surface.offsetBy(dx: fragment.layoutFragmentFrame.minX + origin.x, dy: fragment.layoutFragmentFrame.minY + origin.y))
        wantsLayer = true
        layer?.zPosition = 1
        layer?.masksToBounds = true
        let mask = CALayer()
        mask.contents = letters
        mask.contentsScale = scale
        ink.mask = mask
        for part in [mask, ink, cover] { part.frame = CGRect(origin: .zero, size: surface.size) }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            ink.backgroundColor = MacTokens.ns(.accent).cgColor
            cover.backgroundColor = MacTokens.ns(.surface).cgColor
        }
        ink.opacity = 0
        cover.transform = CATransform3DMakeTranslation(surface.width, 0, 0)
        layer?.addSublayer(ink)
        layer?.addSublayer(cover)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The line as its fragment draws it, to cut the ink to its letters.
    private static func letters(of fragment: NSTextLayoutFragment, surface: CGRect, scale: CGFloat, appearance: NSAppearance) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(surface.width * scale), height: Int(surface.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: surface.height * scale)
        context.scaleBy(x: scale, y: -scale)
        appearance.performAsCurrentDrawingAppearance {
            fragment.draw(at: CGPoint(x: -surface.minX, y: -surface.minY), in: context)
        }
        return context.makeImage()
    }

    func play(_ done: @escaping () -> Void) {
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        let wipe = CAKeyframeAnimation(keyPath: "transform.translation.x")
        wipe.values = [0, bounds.width, bounds.width]
        let dry = CAKeyframeAnimation(keyPath: "opacity")
        dry.values = [1, 1, 0]
        for part in [wipe, dry] {
            part.keyTimes = [0, 0.3, 1]
            part.timingFunctions = [MacTokens.easeSwift, MacTokens.easeSwift]
            part.duration = Self.duration
        }
        cover.add(wipe, forKey: "wipe")
        ink.add(dry, forKey: "dry")
        CATransaction.commit()
    }
}

/// A cover in the page's colour over all but the lines an open mark is about.
final class AgentDim: NSView {
    private static let strength: Float = 0.68
    private let cover = CAShapeLayer()
    /// The lit stretches, top to bottom, in the note's coordinates.
    var bands: [ClosedRange<CGFloat>] = [] { didSet { needsLayout = true } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        cover.fillRule = .evenOdd
        cover.opacity = Self.strength
        layer?.addSublayer(cover)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let path = CGMutablePath()
        // Top to bottom between the bands: two that meet never cancel out.
        var top = bounds.minY
        for band in bands.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let (low, high) = (band.lowerBound - frame.minY, band.upperBound - frame.minY)
            if low > top { path.addRect(CGRect(x: 0, y: top, width: bounds.width, height: min(low, bounds.maxY) - top)) }
            top = max(top, high)
        }
        if top < bounds.maxY { path.addRect(CGRect(x: 0, y: top, width: bounds.width, height: bounds.maxY - top)) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.frame = bounds
        cover.path = path
        effectiveAppearance.performAsCurrentDrawingAppearance { cover.fillColor = MacTokens.ns(.surface).cgColor }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    /// Comes over the page, or leaves it and is gone.
    func fade(in shown: Bool) {
        if shown { alphaValue = 0 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MacTokens.reduceMotion ? 0 : 0.15
            animator().alphaValue = shown ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { if !shown { self?.removeFromSuperview() } }
        }
    }
}

/// Who wrote the line the pointer rests on, at that line's end.
@MainActor
final class MacAgentLineName {
    struct Line {
        let agent: String
        let words: String
        /// The last words of the line.
        let after: NSRect
        /// The line wears the agent's mark already.
        let marked: Bool
        let page: NSView
    }

    /// A pointer passing by names nobody.
    private static let rest: TimeInterval = 0.25
    private var line: NSRange?
    private var due: DispatchWorkItem?
    private(set) var view: NSView?

    /// Names `line` in a moment, unless the pointer leaves it.
    func rest(on line: NSRange, _ read: @escaping () -> Line?) {
        guard line != self.line else { return }
        hide()
        self.line = line
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { if let line = read() { self?.show(line) } }
        }
        due = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.rest, execute: work)
    }

    func hide() {
        due?.cancel()
        view?.removeFromSuperview()
        (line, due, view) = (nil, nil, nil)
    }

    private func show(_ line: Line) {
        let start = line.after.maxX + MacTokens.space1
        let after = AgentLineNameHost(rootView: AgentLineName(agent: line.marked ? nil : line.agent, words: line.words, floats: false))
        var size = after.fittingSize
        // The mark's own room, and the words where its pill has them.
        let x = line.marked ? start + AgentMark.restingWidth(.signed(atMs: 0)) : start
        var host = after
        var origin = NSPoint(x: x, y: line.after.midY - size.height / 2)
        if x + size.width > line.page.bounds.maxX {
            host = AgentLineNameHost(rootView: AgentLineName(agent: line.agent, words: line.words, floats: true))
            size = host.fittingSize
            origin = NSPoint(x: min(line.after.maxX, line.page.bounds.maxX) - size.width, y: line.after.maxY + 2)
        }
        host.frame = NSRect(origin: origin, size: size)
        host.alphaValue = 0
        line.page.addSubview(host)
        view = host
        NSAnimationContext.runAnimationGroup { context in
            context.duration = MacTokens.reduceMotion ? 0 : 0.12
            host.animator().alphaValue = 1
        }
    }
}

private struct AgentLineName: View {
    /// Nil where its mark is there to say it.
    let agent: String?
    let words: String
    /// Over other words, so on a ground of its own.
    let floats: Bool

    var body: some View {
        HStack(spacing: 0) {
            if let agent { AgentSymbol(agent: agent, size: 12).foregroundStyle(MacTokens.textSecondary).frame(width: 20, height: 20) }
            Text(words).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1).fixedSize()
                .padding(.leading, MacTokens.space1)
        }
        .padding(.leading, floats ? MacTokens.space1 : 0)
        .padding(.trailing, floats ? MacTokens.space2 : 0)
        .frame(height: AgentMark.row)
        .background { if floats { Capsule().fill(MacTokens.surface).overlay { Capsule().strokeBorder(MacTokens.border) } } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Written by \(words)")
        .accessibilityIdentifier("agent.line")
    }
}

/// Lets the pointer through to the line it names.
private final class AgentLineNameHost: NSHostingView<AgentLineName> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
