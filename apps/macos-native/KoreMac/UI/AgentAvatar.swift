import AppKit
import SwiftUI

/// The one sign of an agent on the Mac (Tauri's agent-avatar.tsx): its logo
/// on a round tile and, while it works, a thin accent arc turning round it.
/// The arc sits outside the tile, so the logo never shifts.
struct AgentAvatar: View {
    let agent: String
    var size: CGFloat = 20
    var working = false
    /// How much of the tile its logo takes.
    static let symbol = 0.58

    var body: some View {
        ZStack {
            Circle().fill(MacTokens.surfaceApp)
            Circle().strokeBorder(MacTokens.border)
            AgentSymbol(agent: agent, size: size * Self.symbol).foregroundStyle(MacTokens.text)
        }
        .frame(width: size, height: size)
        .overlay {
            if working {
                AgentPulse(kind: .ring).padding(size > 16 ? -3 : -2).transition(.opacity)
            }
        }
        .animation(MacTokens.fade, value: working)
        .accessibilityHidden(true)
    }
}

/// An agent's logo, or its initial when it has none, in the ink around it.
struct AgentSymbol: View {
    let agent: String
    let size: CGFloat
    /// An initial's font size, of a logo's side.
    static let letter = 0.86

    var body: some View {
        if let mark = AgentLook.mark(agent.lowercased()) {
            AgentLogo(mark: mark, size: size)
        } else {
            Text(agent.prefix(1).uppercased()).font(MacTokens.font(size * Self.letter, .semibold))
        }
    }
}

/// A logo from Logos.xcassets as a shape in the ink around it; Kore's own is a
/// little smaller to weigh the same.
struct AgentLogo: View {
    let mark: String
    let size: CGFloat

    static func side(of mark: String, _ size: CGFloat) -> CGFloat { mark == "MarkKore" ? size * 0.84 : size }

    var body: some View {
        let side = Self.side(of: mark, size)
        Image(mark).renderingMode(.template).resizable().scaledToFit().frame(width: side, height: side)
    }
}

/// What moves for as long as an agent works: the arc turning round its
/// avatar and the caret it writes with. Core Animation runs both, so they
/// cost the app nothing while they play; still under Reduce Motion.
struct AgentPulse: NSViewRepresentable {
    enum Kind { case ring, caret }
    let kind: Kind

    func makeNSView(context: Context) -> PulseView { PulseView(kind: kind) }
    func updateNSView(_ view: PulseView, context: Context) { view.needsLayout = true }

    final class PulseView: NSView {
        private let kind: Kind
        private let shape = CAShapeLayer()

        init(kind: Kind) {
            self.kind = kind
            super.init(frame: .zero)
            wantsLayer = true
            layer?.addSublayer(shape)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shape.frame = bounds
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let accent = MacTokens.ns(.accent).cgColor
                switch kind {
                case .ring:
                    let stroke = bounds.width / 18
                    shape.path = CGPath(ellipseIn: bounds.insetBy(dx: stroke / 2, dy: stroke / 2), transform: nil)
                    shape.fillColor = nil
                    shape.strokeColor = accent
                    shape.lineWidth = stroke
                    shape.lineCap = .round
                    shape.strokeEnd = 0.28
                case .caret:
                    shape.path = CGPath(roundedRect: bounds, cornerWidth: bounds.width / 2, cornerHeight: bounds.width / 2, transform: nil)
                    shape.fillColor = accent
                }
            }
            CATransaction.commit()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsLayout = true
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            shape.removeAllAnimations()
            guard window != nil, !MacTokens.reduceMotion else { return }
            shape.add(motion, forKey: "pulse")
        }

        private var motion: CAAnimation {
            switch kind {
            case .ring:
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                turn.byValue = -2 * Double.pi
                turn.duration = 1.1
                turn.repeatCount = .infinity
                turn.isRemovedOnCompletion = false
                return turn
            case .caret:
                // On for half a second, off for half: a caret, not a fade.
                let blink = CAKeyframeAnimation(keyPath: "opacity")
                blink.values = [1, 0]
                blink.keyTimes = [0, 0.5, 1]
                blink.calculationMode = .discrete
                blink.duration = 1
                blink.repeatCount = .infinity
                blink.isRemovedOnCompletion = false
                return blink
            }
        }
    }
}

/// On a pinned note's row while an agent reads that note. A view of its own,
/// so the rows around it are not drawn again as agents move.
struct AgentReadingMark: View {
    let path: String
    @Environment(MacSession.self) private var session

    var body: some View {
        if let agent = session.agents.reading(path) {
            AgentAvatar(agent: agent, size: 16, working: true)
                .help("\(agent) is reading this note")
                .transition(.opacity)
        }
    }
}
