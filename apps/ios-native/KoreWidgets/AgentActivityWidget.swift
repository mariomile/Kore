import ActivityKit
import SwiftUI
import WidgetKit

/// An agent writing in the vault from outside Kore, in the Dynamic Island and
/// on the Lock Screen: its mark, the note it is in and the last words it
/// wrote. A tap opens the note. With no news for a while it says it is done.
struct AgentActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            AgentCard(state: context.state, isDone: context.isStale)
                .activityBackgroundTint(Color(token: Tokens.surface))
                .widgetURL(context.state.link)
        } dynamicIsland: { context in
            let inks = AgentInks.island
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    AgentSign(agent: context.state.agent, inks: inks, size: 28).padding(.leading, Tokens.space2)
                }
                DynamicIslandExpandedRegion(.center) {
                    AgentHeading(state: context.state, isDone: context.isStale, inks: inks, alignment: .center)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AgentState(isDone: context.isStale, inks: inks, size: 24).padding(.trailing, Tokens.space2)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let words = context.state.words { AgentWords(words: words, inks: inks, alignment: .center).padding(.top, Tokens.space1).padding(.horizontal, Tokens.space3) }
                }
            } compactLeading: {
                AgentSign(agent: context.state.agent, inks: inks, size: 20)
            } compactTrailing: {
                AgentState(isDone: context.isStale, inks: inks, size: 18)
            } minimal: {
                AgentSign(agent: context.state.agent, inks: inks, size: 18)
            }
            .widgetURL(context.state.link)
        }
    }
}

/// The Lock Screen's card follows the app's theme; the island is black in all of them.
private struct AgentInks {
    let text: Color
    let quiet: Color
    let accent: Color

    static let page = AgentInks(text: Color(token: Tokens.text), quiet: Color(token: Tokens.textSecondary), accent: Color(token: Tokens.accent))
    static var island: AgentInks {
        let dark = Palette.palette(UITraitCollection(userInterfaceStyle: .dark), theme: .system)
        return AgentInks(text: Color(token: Palette.ui(dark.text)), quiet: Color(token: Palette.ui(dark.textSecondary)), accent: Color(token: Palette.ui(dark.accent)))
    }
}

private extension AgentActivityAttributes.ContentState {
    /// The slug its look goes by: Kore Cloud gives the agent's own name.
    var slug: String { agent.lowercased().replacingOccurrences(of: " ", with: "-") }

    /// The note, or today while its name is not known here.
    var link: URL? {
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+"))
        guard let path = path?.addingPercentEncoding(withAllowedCharacters: allowed) else { return URL(string: "korenative://today") }
        return URL(string: "korenative://open?path=\(path)")
    }
}

/// The agent's own mark, in the ink of the surface.
private struct AgentSign: View {
    let agent: String
    var inks = AgentInks.page
    let size: CGFloat

    var body: some View {
        Group {
            if let mark = AgentLook.mark(agent.lowercased()) {
                Image(mark).resizable().scaledToFit()
            } else {
                KoreIcon(name: "Bot", size: size)
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(inks.text)
        .accessibilityLabel(agent)
    }
}

/// A pencil while it writes, a check once it is done.
private struct AgentState: View {
    let isDone: Bool
    var inks = AgentInks.page
    let size: CGFloat

    var body: some View {
        KoreIcon(name: isDone ? "Check" : "Pencil", size: size)
            .foregroundStyle(isDone ? inks.quiet : inks.accent)
            .accessibilityLabel(isDone ? "Done" : "Writing")
    }
}

/// Who writes, and where.
private struct AgentHeading: View {
    let state: AgentActivityAttributes.ContentState
    let isDone: Bool
    var inks = AgentInks.page
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(AgentLook.name(state.slug))
                .font(.inter(16, .semibold))
                .foregroundStyle(inks.text)
            Group {
                if let title = state.title {
                    // The Lock Screen can be set to hide it.
                    Text(isDone ? "Wrote in \(title)" : "Writing in \(title)").privacySensitive()
                } else {
                    Text(isDone ? "Wrote in your notes" : "Writing in your notes")
                }
            }
            .font(.inter(13))
            .foregroundStyle(inks.quiet)
        }
        .lineLimit(1)
    }
}

/// The last words it wrote, on one line.
private struct AgentWords: View {
    let words: String
    var inks = AgentInks.page
    var alignment = Alignment.leading

    var body: some View {
        Text(words)
            .font(.inter(14))
            .foregroundStyle(inks.quiet)
            .lineLimit(1)
            .id(words)
            .transition(.opacity)
            .frame(maxWidth: .infinity, alignment: alignment)
            .privacySensitive()
    }
}

/// The Lock Screen's card.
private struct AgentCard: View {
    let state: AgentActivityAttributes.ContentState
    let isDone: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            HStack(spacing: Tokens.space3) {
                AgentSign(agent: state.agent, size: 28)
                AgentHeading(state: state, isDone: isDone, alignment: .leading)
                Spacer(minLength: 0)
                AgentState(isDone: isDone, size: 22)
            }
            if let words = state.words { AgentWords(words: words) }
        }
        .padding(Tokens.space4)
    }
}
