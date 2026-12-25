import SwiftUI

/// The notes a paragraph or a point of an answer rests on, under its words:
/// each one its icon and its title, side by side, wrapping when a line is full.
struct ReplySourcesRow: View {
    let sources: ReplySources
    let size: CGFloat
    let title: (String) -> String
    @Environment(\.openURL) private var openURL
    @State private var open = false

    var body: some View {
        let shown = open ? sources.notes.count : sources.fold
        ChipFlow(spacing: 2) {
            ForEach(sources.notes.prefix(shown), id: \.self) { note in
                let title = self.title(note.target)
                ReplySourceButton(title: title, icon: "Note", size: size) {
                    if let url = URL(string: note.address) { openURL(url) }
                }
                .help(title)
                .accessibilityLabel("Open \(title)")
                .accessibilityIdentifier("chat.source")
            }
            if shown < sources.notes.count {
                ReplySourceButton(title: "\(sources.notes.count - shown) more", icon: nil, size: size) {
                    withAnimation(MacTokens.snappy) { open = true }
                }
                .accessibilityIdentifier("chat.sources.more")
            }
        }
        // The icon stands under the first letter, not the button's edge.
        .padding(.leading, -ReplySourceButton.inset)
        .accessibilityElement(children: .contain)
    }
}

private struct ReplySourceButton: View {
    static let inset: CGFloat = 7
    let title: String
    let icon: String?
    let size: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { KoreIcon(name: icon, size: 16) }
                Text(title).font(MacTokens.font(size)).lineLimit(1).truncationMode(.tail)
            }
            .foregroundStyle(icon == nil ? MacTokens.textSecondary : MacTokens.accent)
            .padding(.leading, Self.inset)
            .padding(.trailing, MacTokens.space2)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceActive : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}
