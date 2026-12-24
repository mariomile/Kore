import SwiftUI

/// The notes a paragraph or a point of an answer rests on, under its words:
/// one a line, each its icon and its title, a full touch target tall.
struct ReplySourcesList: View {
    let sources: ReplySources
    let title: (String) -> String
    @Environment(\.openURL) private var openURL
    @State private var open = false
    /// The icon stands under the first letter, not the button's edge.
    private static let inset: CGFloat = 7
    private static let icon: CGFloat = 17
    private static let gap: CGFloat = 6

    var body: some View {
        let shown = open ? sources.notes.count : sources.fold
        VStack(alignment: .leading, spacing: 0) {
            ForEach(sources.notes.prefix(shown), id: \.self) { note in
                let title = self.title(note.target)
                Button {
                    if let url = URL(string: note.address) { openURL(url) }
                } label: {
                    HStack(spacing: Self.gap) {
                        KoreIcon(name: "Note", size: Self.icon)
                        Text(title).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(Color(token: Tokens.accent))
                    .modifier(SourceLine(inset: Self.inset))
                }
                .accessibilityLabel("Open \(title)")
                .accessibilityIdentifier("chat.source")
            }
            if shown < sources.notes.count {
                Button { withAnimation(.koreSnappy) { open = true } } label: {
                    Text("\(sources.notes.count - shown) more")
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.leading, Self.icon + Self.gap)
                        .modifier(SourceLine(inset: Self.inset))
                }
                .accessibilityIdentifier("chat.sources.more")
            }
        }
        .buttonStyle(KorePressStyle(shape: AnyShape(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous))))
        .font(.kore(.control))
        .padding(.leading, -Self.inset)
        .accessibilityElement(children: .contain)
    }
}

private struct SourceLine: ViewModifier {
    let inset: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(.leading, inset)
            .padding(.trailing, Tokens.space2)
            .padding(.vertical, Tokens.space2)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}
