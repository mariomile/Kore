import AppKit
import SwiftUI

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
        let x = line.marked ? start + AgentQuietMark.width : start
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
            context.duration = MacTokens.reduceMotion ? 0 : KoreTokensGen.Motion.fade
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
            if let agent { AgentQuietMark(agent: agent) }
            Text(words).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1).fixedSize()
                .padding(.leading, MacTokens.space1)
        }
        .padding(.leading, floats ? MacTokens.space1 : 0)
        .padding(.trailing, floats ? MacTokens.space2 : 0)
        .frame(height: AgentMark.row)
        .background { if floats { BorderedCapsule() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Written by \(words)")
        .accessibilityIdentifier("agent.line")
    }
}

/// Lets the pointer through to the line it names.
private final class AgentLineNameHost: NSHostingView<AgentLineName> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
