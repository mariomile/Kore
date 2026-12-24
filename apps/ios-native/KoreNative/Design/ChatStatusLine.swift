import SwiftUI

/// How each app dresses the line over an answer.
struct ChatStatusStyle {
    let font: Font
    let ink: Color
    let quiet: Color
    let icon: CGFloat
    /// The line's height, which is what a tap needs.
    let target: CGFloat
}

/// The one line over an answer, on both apps: while the AI works it says what
/// it does now, changing in place, and it ends on what the answer read. A tap
/// opens the reasoning and the steps.
struct ChatStatusLine<Row: View>: View {
    let message: ChatMessage
    /// What the AI does now; nil once the answer has ended.
    let progress: ChatProgress?
    let style: ChatStatusStyle
    @ViewBuilder let row: (ToolActivity) -> Row
    @Environment(VaultStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = false
    /// The phrase on the line and when it came.
    @State private var shown: ChatStatus?
    @State private var since = Date.distantPast
    /// The tools the line has said, or skipped for a newer one.
    @State private var said = 0

    private static var gap: CGFloat { CGFloat(KoreTokensGen.Space.s2) }

    var body: some View {
        let steps = progress == nil ? ActivityRuns.steps(message.activity) : message.activity
        // The end shows at once; a phrase waits for the one before it.
        if let status = progress.map({ shown ?? phrase($0.now) }) ?? finished {
            VStack(alignment: .leading, spacing: 0) {
                let opens = !steps.isEmpty || !reasoning.isEmpty
                Button { withAnimation(.koreSnappy.reduced(reduceMotion)) { open.toggle() } } label: { line(status, opens: opens) }
                    .buttonStyle(StatusPress())
                    .disabled(!opens)
                    .accessibilityLabel(status.words)
                    .accessibilityValue(!opens ? "" : open ? "Expanded" : "Collapsed")
                    .accessibilityAddTraits(progress == nil ? [] : .updatesFrequently)
                    .accessibilityIdentifier("chat.status")
                if open, opens { details(steps) }
            }
            .task(id: progress) { await follow() }
        }
    }

    /// Says a tool not yet said, then what goes on now, each in its turn.
    private func follow() async {
        guard let progress else { return }
        while true {
            try? await Task.sleep(for: .seconds(ChatStatus.wait(since: since, now: Date())))
            guard !Task.isCancelled else { return }
            let next = phrase(progress.next(said: said))
            if next != shown { (shown, since) = (next, Date()) }
            guard said != progress.begun else { return }
            said = progress.begun
        }
    }

    private var reasoning: String { (message.thinking?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private func phrase(_ now: ChatNow) -> ChatStatus { now.status { ActivityRuns.name($0, in: store) } }

    private var finished: ChatStatus? {
        ActivityRuns.finished(message) { ActivityRuns.name($0, in: store) }.map { ChatStatus(icon: nil, words: $0) }
    }

    /// The reasoning, then every step so far.
    private func details(_ steps: [ToolActivity]) -> some View {
        VStack(alignment: .leading, spacing: CGFloat(KoreTokensGen.Space.s1)) {
            if !reasoning.isEmpty {
                Text(styled(reasoning)).font(style.font).foregroundStyle(style.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(steps) { row($0) }
        }
        .padding(.leading, style.icon + Self.gap)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.steps")
        .transition(.opacity)
    }

    private func line(_ status: ChatStatus, opens: Bool) -> some View {
        HStack(spacing: Self.gap) {
            if let icon = status.icon {
                KoreIcon(name: icon, size: style.icon).id(icon).transition(swap(rise: 0))
            }
            Text(status.words).font(style.font).lineLimit(1).id(status.words).transition(swap(rise: 4))
            if opens {
                KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(style.quiet)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .transition(.opacity)
            }
        }
        .foregroundStyle(style.ink)
        .animation(.koreSnappy.reduced(reduceMotion), value: status)
        .frame(minHeight: style.target)
        .contentShape(Rectangle())
    }

    /// The old words leave before the new ones come in, so the two never cross.
    private func swap(rise: CGFloat) -> AnyTransition {
        let rise = reduceMotion ? 0 : rise
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: rise)).animation(.easeOut(duration: 0.18).delay(0.12)),
            removal: .opacity.combined(with: .offset(y: -rise)).animation(.easeIn(duration: 0.12)))
    }

    private func styled(_ text: String) -> AttributedString {
        let text = progress == nil ? text : ReplyMarks.arriving(text)
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// Dims under a press; a line with nothing to open keeps its full ink.
private struct StatusPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
