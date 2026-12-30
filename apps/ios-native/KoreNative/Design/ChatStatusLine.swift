import SwiftUI

/// How each app dresses the line over an answer.
struct ChatStatusStyle {
    let font: Font
    let ink: Color
    let quiet: Color
    /// Under the light that passes while the AI works.
    let live: Color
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
    @State private var phrase = ChatPhrase()

    private static var gap: CGFloat { CGFloat(KoreTokensGen.Space.s2) }

    var body: some View {
        let steps = progress == nil ? ActivityRuns.steps(message.activity) : message.activity.filter { $0.page == nil }
        // The end shows at once; a phrase waits for the one before it.
        if let status = progress.map({ phrase.shown ?? $0.now.status(name: name) }) ?? finished {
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
            .task(id: progress) { if let progress { await phrase.follow(progress, name: name) } }
        }
    }

    private var reasoning: String { (message.thinking?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private func name(_ note: String) -> String { ActivityRuns.name(note, in: store) }

    private var finished: ChatStatus? {
        ActivityRuns.finished(message).map { ChatStatus(icon: nil, words: $0) }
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
            let (verb, rest) = status.parts
            HStack(spacing: 0) {
                if let icon = status.icon {
                    ToolGlyph(icon: icon, logo: status.logo, size: style.icon).padding(.trailing, Self.gap).id(status.logo ?? icon).transition(roll)
                }
                Text(verb).fixedSize().id(verb).transition(roll)
                if !rest.isEmpty {
                    // A word's space, which a Text alone would lose.
                    Text(rest).padding(.leading, style.icon / 4).id(rest).transition(roll)
                }
            }
            .font(style.font)
            .lineLimit(1)
            .foregroundStyle(progress == nil ? style.ink : style.live)
            .frame(minHeight: style.target)
            .workingLight(progress != nil && !reduceMotion)
            if opens {
                KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(style.quiet)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .transition(.opacity)
            }
        }
        .animation(.koreSmooth.reduced(reduceMotion), value: status)
        .contentShape(Rectangle())
    }

    /// The old words roll up and out as the new ones come from below. Under
    /// Reduce Motion they only fade, one after the other.
    private var roll: AnyTransition {
        if reduceMotion {
            return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.12)), removal: .opacity.animation(.easeIn(duration: 0.12)))
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 15)).animation(.smooth(duration: 0.36).delay(0.09)),
            removal: .opacity.combined(with: .offset(y: -15)).animation(.easeIn(duration: 0.2)))
    }

    private func styled(_ text: String) -> AttributedString {
        let text = progress == nil ? text : ReplyMarks.arriving(text)
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

extension View {
    /// A soft light that keeps crossing the words while the AI works.
    fileprivate func workingLight(_ on: Bool) -> some View {
        mask { if on { WorkingLight() } else { Rectangle() } }
    }
}

/// The words at rest, and the band of light over them. Its place comes from
/// the clock, so a phrase that changes under it doesn't start it again.
private struct WorkingLight: View {
    /// One pass and the pause after it, in seconds.
    private static let period = 2.0, pass = 1.6
    private static let around: CGFloat = 16

    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period)
            let middle = -0.3 + 1.6 * min(1, time / Self.pass)
            ZStack {
                // Past the edges too: words on their way out can be longer than
                // the ones that take their place.
                Rectangle().opacity(0.6).padding(.vertical, -Self.around).padding(.trailing, -1000)
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.5), .init(color: .clear, location: 1)],
                               startPoint: UnitPoint(x: middle - 0.2, y: 0.4), endPoint: UnitPoint(x: middle + 0.2, y: 0.6))
                    .padding(.vertical, -Self.around)
            }
        }
    }
}

/// Dims under a press; a line with nothing to open keeps its full ink.
private struct StatusPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
