import AppKit
import SwiftUI

/// The agent's sign after its last line (agent-mark.ts): a caret and a
/// turning arc while it writes; settled, a quiet avatar that opens onto its
/// name and what can be done on hover or a click.
struct AgentMark: View, Equatable {
    enum Kind {
        case writing
        /// Settled this sitting: Undo takes back these writes.
        case written([AgentPresence.Write])
        /// A run still inked: when, Keep, Undo and, when it said so, Why.
        case inked(AgentRun, why: String?)
        case showing
    }
    /// How wide the mark is now, for its host to pass on every other click.
    final class Drawn { var width: CGFloat = 0 }

    let agent: String
    let kind: Kind
    /// The drawer opens to the avatar's left, the line ending near the edge.
    let opensLeft: Bool
    let drawn: Drawn
    @State private var hovering = false
    /// Opened with a click or the keyboard, not by the pointer over it.
    @State private var pinned = false
    /// Its reason in place of its name.
    @State private var reading = false
    private var open: Bool { hovering || pinned }

    nonisolated static func == (one: AgentMark, other: AgentMark) -> Bool {
        guard one.agent == other.agent, one.opensLeft == other.opensLeft else { return false }
        return switch (one.kind, other.kind) {
        case (.writing, .writing), (.showing, .showing): true
        case (.written(let mine), .written(let theirs)): mine.map(\.id) == theirs.map(\.id)
        case (.inked(let mine, let why), .inked(let theirs, let theirWhy)):
            mine.id == theirs.id && mine.endMs == theirs.endMs && mine.writes.count == theirs.writes.count && why == theirWhy
        default: false
        }
    }

    private static let avatar: CGFloat = 16
    private static let inset: CGFloat = 2

    /// Its width while closed.
    static func restingWidth(_ kind: Kind) -> CGFloat { avatar + 2 * inset + (isWriting(kind) ? 6 : 0) }

    /// The room its drawer opens into when the page has it.
    static func openWidth(_ kind: Kind) -> CGFloat {
        if case .inked = kind { 460 } else { 260 }
    }

    private static func isWriting(_ kind: Kind) -> Bool {
        if case .writing = kind { true } else { false }
    }

    private var opens: Bool {
        switch kind {
        case .writing, .showing: false
        case .written(let writes): writes.contains { $0.undo != nil }
        case .inked: true
        }
    }

    private var label: String {
        switch kind {
        case .writing: "\(agent) is writing"
        case .written, .inked: "Written by \(agent)"
        case .showing: "\(agent) showed you this"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if opensLeft { drawer }
            if Self.isWriting(kind) { AgentPulse(kind: .caret).frame(width: 2, height: 18).padding(.trailing, MacTokens.space1) }
            // A button, so the keyboard and VoiceOver open it too.
            Button { withAnimation(MacTokens.snappy) { pinned.toggle() } } label: {
                AgentAvatar(agent: agent, size: Self.avatar, working: Self.isWriting(kind))
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel(label)
            if !opensLeft { drawer }
        }
        .padding(Self.inset)
        .background {
            if open && opens {
                Capsule().fill(MacTokens.surface).overlay { Capsule().strokeBorder(MacTokens.border) }.transition(.opacity)
            }
        }
        .contentShape(Capsule())
        .onPointer { over in withAnimation(MacTokens.snappy) { (hovering, pinned) = (over, false) } }
        .onChange(of: open) { if !open { reading = false } }
        .help(label)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("agent.mark")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { drawn.width = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: opensLeft ? .trailing : .leading)
    }

    @ViewBuilder private var drawer: some View {
        if open && opens {
            HStack(spacing: 6) {
                switch kind {
                case .writing, .showing: EmptyView()
                case .written(let writes):
                    words(agent)
                    undoButton("Undo what \(agent) wrote here") { MacSession.current?.agents.undo(writes, of: agent) }
                case .inked(let run, let why):
                    let who = "\(agent) · \(DatePrefs.time(Date(timeIntervalSince1970: Double(run.endMs) / 1000)))"
                    if reading, let why {
                        // Never narrower than the name was: the drawer would
                        // slide out from under the pointer and close.
                        ZStack(alignment: .leading) {
                            words(who).hidden()
                            words("\u{201C}\(why)\u{201D}").help(why)
                        }
                    } else {
                        words(who)
                    }
                    AgentButton(title: "Keep", says: "Keep what \(agent) wrote", id: "agent.mark.keep") { AgentInk.shared.keep([run.id]) }
                    undoButton("Undo \(agent)\u{2019}s changes") { MacSession.current?.undo([run]) }
                    if why != nil {
                        AgentButton(title: "Why", says: "Why \(agent) wrote this", id: "agent.mark.why", isOn: reading) {
                            withAnimation(MacTokens.snappy) { reading.toggle() }
                        }
                    }
                }
            }
            .padding(.leading, opensLeft ? 0 : MacTokens.space2)
            .padding(.trailing, opensLeft ? MacTokens.space2 : 0)
            .transition(.opacity)
        }
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(MacTokens.meta)
            .foregroundStyle(MacTokens.textSecondary)
            .lineLimit(1)
            .accessibilityIdentifier("agent.mark.words")
    }

    private func undoButton(_ says: String, _ undo: @escaping () -> Void) -> some View {
        AgentButton(title: "Undo", says: says, id: "agent.mark.undo", action: undo)
    }
}

/// Holds a mark over the text. Its room for the open drawer lets clicks
/// through to the words under it.
final class AgentMarkHost: NSHostingView<AgentMark> {
    static let height: CGFloat = 24

    override func hitTest(_ point: NSPoint) -> NSView? {
        let x = convert(point, from: superview).x
        let width = rootView.drawn.width
        return (rootView.opensLeft ? x >= bounds.maxX - width : x <= width) ? super.hitTest(point) : nil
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
