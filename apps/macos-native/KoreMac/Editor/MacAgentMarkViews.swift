import AppKit
import SwiftUI

/// Whether a mark is open, what can be done from it, and where it stands:
/// shared by the mark and the note it lies on.
@MainActor @Observable
final class AgentMarkState {
    /// Opened by the pointer over it.
    fileprivate(set) var hovering = false
    /// Opened with a click or the keyboard.
    fileprivate(set) var pinned = false
    /// Its reason in place of its name.
    fileprivate(set) var reading = false
    /// Where the logo and the open pill are in the host's room, which is
    /// wider and lets the page through.
    @ObservationIgnored fileprivate var sign = CGRect.zero
    @ObservationIgnored fileprivate var pill = CGRect.zero

    @ObservationIgnored fileprivate let changed: (Bool) -> Void
    /// Gives the keys back to the note.
    @ObservationIgnored fileprivate let leave: () -> Void
    @ObservationIgnored fileprivate let keep: () -> Void
    @ObservationIgnored fileprivate let undo: () -> Void

    var isOpen: Bool { hovering || pinned }

    init(changed: @escaping (Bool) -> Void, leave: @escaping () -> Void, keep: @escaping () -> Void, undo: @escaping () -> Void) {
        (self.changed, self.leave, self.keep, self.undo) = (changed, leave, keep, undo)
    }

    func close() { withAnimation(MacTokens.snappy) { (hovering, pinned) = (false, false) } }

    fileprivate func holds(_ point: CGPoint) -> Bool { sign.contains(point) || isOpen && pill.contains(point) }

    fileprivate func pointer(at point: CGPoint?) {
        let over = point.map { holds($0) } ?? false
        if over != hovering { withAnimation(MacTokens.snappy) { (hovering, pinned) = (over, false) } }
    }
}

/// The agent's sign on what it wrote (agent-mark.ts): after its last line a
/// caret and a turning arc while it writes; settled, its logo alone after the
/// first, in the page's quiet ink, that opens onto its name and what can be
/// done on hover or a click.
struct AgentMark: View, Equatable {
    enum Kind: Equatable {
        case writing, showing
        case settled(Settled)
    }

    /// Lines written for good, and what can still be done about them.
    struct Settled: Equatable {
        let who: String
        let why: String?
        let keeps: Bool
        let undoes: Bool
    }

    /// Where it opens: on its own line, or on a row under or over it.
    enum Side { case after, below, above }

    let agent: String
    let kind: Kind
    let opens: Side
    /// The room its host has past the logo, for a pill that opens on a row.
    let inset: CGFloat
    let state: AgentMarkState

    nonisolated static func == (one: AgentMark, other: AgentMark) -> Bool {
        one.agent == other.agent && one.kind == other.kind && one.opens == other.opens && one.inset == other.inset && one.state === other.state
    }

    /// How tall it is, open or closed.
    static let row: CGFloat = 24
    /// The most a reason gets.
    static let widest: CGFloat = 460
    private static let space = "agent.mark"

    /// Its width while closed.
    static func restingWidth(_ kind: Kind) -> CGFloat {
        AgentQuietMark.width + (kind == .writing ? caretWidth + MacTokens.space1 : 0)
    }
    private static let caretWidth: CGFloat = 2

    /// The room it needs to open on its own line.
    static func openWidth(_ kind: Kind) -> CGFloat {
        guard case .settled(let settled) = kind else { return restingWidth(kind) }
        return settled.keeps || settled.undoes || settled.why != nil ? 320 : 170
    }

    private var settled: Settled? {
        if case .settled(let settled) = kind { settled } else { nil }
    }
    private var isOpen: Bool { state.isOpen && settled != nil }

    private var label: String {
        switch kind {
        case .writing: "\(agent) is writing"
        case .showing: "\(agent) showed you this"
        case .settled(let settled): "Written by \(settled.who)"
        }
    }

    var body: some View {
        Group {
            if opens == .after {
                HStack(spacing: 0) {
                    sign
                    if isOpen, let settled { words(settled).transition(.opacity) }
                }
                .background { if isOpen { BorderedCapsule().transition(.opacity) } }
            } else {
                VStack(alignment: .trailing, spacing: 0) {
                    if opens == .above { row }
                    sign.padding(.trailing, inset)
                    if opens == .below { row }
                }
            }
        }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .coordinateSpace(.named(Self.space))
        .onPointerMove { state.pointer(at: $0) }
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
            if kind == .writing { AgentPulse(kind: .caret).frame(width: Self.caretWidth, height: 18).padding(.trailing, MacTokens.space1) }
            Button { withAnimation(MacTokens.snappy) { state.pinned.toggle() } } label: {
                if settled == nil {
                    AgentAvatar(agent: agent, size: AgentQuietMark.side, working: kind == .writing).padding(.horizontal, AgentQuietMark.inset)
                } else {
                    AgentQuietMark(agent: agent)
                }
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel(label)
        }
        .frame(height: Self.row)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { state.sign = $0 }
    }

    /// The words on a row of their own: they end where the logo does, or run
    /// on past it when the page is too narrow for them.
    @ViewBuilder private var row: some View {
        if isOpen, let settled {
            HStack(spacing: 0) {
                words(settled).padding(.leading, MacTokens.space1).background { BorderedCapsule() }.layoutPriority(1)
                Color.clear.frame(maxWidth: inset, maxHeight: 0)
            }
            .transition(.opacity)
        }
    }

    private func words(_ settled: Settled) -> some View {
        HStack(spacing: 6) {
            if state.reading, let why = settled.why {
                // Never narrower than the name was: the pill would slide out
                // from under the pointer and close.
                ZStack(alignment: .leading) {
                    text(settled.who).hidden()
                    text("\u{201C}\(why)\u{201D}").help(why)
                }
            } else {
                text(settled.who)
            }
            if settled.keeps { AgentButton(title: "Keep", says: "Keep what \(agent) wrote", id: "agent.mark.keep", action: state.keep) }
            if settled.undoes { AgentButton(title: "Undo", says: "Undo what \(agent) wrote", id: "agent.mark.undo", action: state.undo) }
            if settled.why != nil {
                AgentButton(title: "Why", says: "Why \(agent) wrote this", id: "agent.mark.why", isOn: state.reading) {
                    withAnimation(MacTokens.snappy) { state.reading.toggle() }
                }
            }
        }
        .padding(.leading, MacTokens.space1)
        .padding(.trailing, MacTokens.space2)
        .frame(height: Self.row)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { state.pill = $0 }
    }

    private func text(_ words: String) -> some View {
        Text(words)
            .font(MacTokens.meta)
            .foregroundStyle(MacTokens.textSecondary)
            .lineLimit(1)
            .accessibilityIdentifier("agent.mark.words")
    }
}

/// An agent's logo at rest beside a line, in the page's quiet ink.
struct AgentQuietMark: View {
    static let side: CGFloat = 16
    static let inset: CGFloat = 2
    static let width = side + 2 * inset

    let agent: String

    var body: some View {
        AgentSymbol(agent: agent, size: Self.side * 0.75)
            .foregroundStyle(MacTokens.textSecondary)
            .frame(width: Self.width, height: AgentMark.row)
            .contentShape(Rectangle())
    }
}

/// Holds a mark over the text. Its room for the open pill lets clicks
/// through to the words under it.
final class AgentMarkHost: NSHostingView<AgentMark> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        rootView.state.holds(convert(point, from: superview)) ? super.hitTest(point) : nil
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
              let fragment = layout.textLayoutFragment(for: start), !(fragment is MacUnseenFragment) else { return nil }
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
            let row = fragment as? MacMarkerFragment
            row?.isPicture = true
            fragment.draw(at: CGPoint(x: -surface.minX, y: -surface.minY), in: context)
            row?.isPicture = false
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
