import AppKit
import SwiftUI

/// The agent's sign after its last line (agent-mark.ts): a caret and a
/// turning arc while it writes; settled, a quiet avatar that opens onto its
/// name and Undo on hover or a click.
struct AgentMark: View, Equatable {
    enum Kind: Equatable { case writing, written(canUndo: Bool), showing }
    /// How wide the mark is now, for its host to pass on every other click.
    final class Drawn { var width: CGFloat = 0 }

    let agent: String
    let kind: Kind
    /// What Undo takes back.
    let writes: [AgentPresence.Write]
    /// The drawer opens to the avatar's left, the line ending near the edge.
    let opensLeft: Bool
    let drawn: Drawn
    @State private var open = false

    nonisolated static func == (one: AgentMark, other: AgentMark) -> Bool {
        one.agent == other.agent && one.kind == other.kind && one.opensLeft == other.opensLeft
            && one.writes.map(\.id) == other.writes.map(\.id)
    }

    private static let avatar: CGFloat = 16
    private static let inset: CGFloat = 2

    /// Its width while closed.
    static func restingWidth(_ kind: Kind) -> CGFloat { avatar + 2 * inset + (kind == .writing ? 6 : 0) }

    private var canUndo: Bool { kind == .written(canUndo: true) }

    private var label: String {
        switch kind {
        case .writing: "\(agent) is writing"
        case .written: "Written by \(agent)"
        case .showing: "\(agent) showed you this"
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if opensLeft { drawer }
            if kind == .writing { AgentPulse(kind: .caret).frame(width: 2, height: 18).padding(.trailing, MacTokens.space1) }
            AgentAvatar(agent: agent, size: Self.avatar, working: kind == .writing)
            if !opensLeft { drawer }
        }
        .padding(Self.inset)
        .background {
            if open && canUndo {
                Capsule().fill(MacTokens.surface).overlay { Capsule().fill(MacTokens.surfaceHover) }.transition(.opacity)
            }
        }
        .contentShape(Capsule())
        .onHover { over in withAnimation(MacTokens.snappy) { open = over } }
        .onTapGesture { withAnimation(MacTokens.snappy) { open = true } }
        .help(label)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("agent.mark")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { drawn.width = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: opensLeft ? .trailing : .leading)
    }

    @ViewBuilder private var drawer: some View {
        if open && canUndo {
            HStack(spacing: 6) {
                Text(agent)
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textSecondary)
                    .lineLimit(1)
                Button { MacSession.current?.agents.undo(writes, of: agent) } label: {
                    Text("Undo")
                        .font(MacTokens.font(MacTokens.text2xs, .medium))
                        .foregroundStyle(MacTokens.text)
                        .padding(.horizontal, MacTokens.space2)
                        .frame(height: 20)
                        .background(Capsule().fill(MacTokens.surface))
                        .overlay { Capsule().strokeBorder(MacTokens.border).allowsHitTesting(false) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Undo what \(agent) wrote here")
                .accessibilityIdentifier("agent.mark.undo")
            }
            .padding(.horizontal, 6)
            .transition(.opacity)
        }
    }
}

/// Holds a mark over the text. Its room for the open drawer lets clicks
/// through to the words under it.
final class AgentMarkHost: NSHostingView<AgentMark> {
    static let size = NSSize(width: 260, height: 24)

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
        fill.anchorPoint = .zero
        fill.cornerRadius = 4
        fill.cornerCurve = .continuous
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
        fill.position = .zero
        fill.bounds = CGRect(origin: .zero, size: bounds.size)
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
        let sweep = CABasicAnimation(keyPath: "bounds.size.width")
        sweep.fromValue = 0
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
