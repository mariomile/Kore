import SwiftUI

// A live page in the iPhone's chat (mock pagine-chat-azioni-2026-12-22): its
// card, the line of a correction with its Undo, and the page being asked about.

/// The page a reply made: its name, what it says now and its first rows
/// small. A tap opens it.
struct ChatPageCard: View {
    let path: String
    let open: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var card: LivePageCard?

    private var entry: LivePageEntry { card?.entry ?? store.pages.pinned(path) }

    var body: some View {
        Button { open(path) } label: {
            LivePageFace(entry: entry, card: card, title: .kore(.control, .semibold))
                .padding(.horizontal, Tokens.cardPadding)
                .padding(.vertical, Tokens.space3)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(card?.isGone == true)
        .reading($card, of: path, in: store)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.name, card?.says].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("chat-page")
    }
}

/// Where the card will be, while the model writes the page.
struct ChatPageCardComing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            Text("Making the live page").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.textSecondary))
            VStack(alignment: .leading, spacing: 9) {
                ForEach([0.46, 0.88, 0.74], id: \.self) { share in
                    Capsule().fill(Color(token: Tokens.surfaceActive)).frame(height: 10)
                        .scaleEffect(x: share, anchor: .leading)
                }
            }
            .phaseAnimator(reduceMotion ? [1] : [1, 0.45]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.8) }
        }
        .padding(.horizontal, Tokens.cardPadding)
        .padding(.vertical, Tokens.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat-page-coming")
    }
}

/// "Changed Quiet projects", with Undo while it is the last one standing.
struct ChatPageStep: View {
    let line: ToolActivity
    let undo: (() -> Void)?

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: line.icon, size: 14).foregroundStyle(Color(token: Tokens.textMuted))
            words.font(.kore(.secondary)).lineLimit(1)
            Spacer(minLength: Tokens.space2)
            if line.undone == true {
                Text("Undone").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
            } else if let undo {
                Button(action: undo) {
                    HStack(spacing: 5) {
                        KoreIcon(name: "Undo", size: 16)
                        Text("Undo").font(.kore(.secondary, .medium))
                    }
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: KoreLayout.target)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.vertical, -Tokens.space2)
                .accessibilityIdentifier("chat-page-undo")
            }
        }
        .foregroundStyle(Color(token: Tokens.textSecondary))
        .frame(minHeight: 28)
    }

    private var words: Text {
        guard let name = line.changedPage else { return Text(line.summary) }
        return Text("Changed \(Text(name).fontWeight(.medium).foregroundStyle(Color(token: Tokens.text)))")
    }
}

/// The page "Ask to change it" came from, over the field.
struct ChatPageChip: View {
    let page: LivePageEntry

    var body: some View {
        HStack(spacing: 7) {
            KoreIcon(name: page.symbol, size: 16).foregroundStyle(Color(token: Tokens.textSecondary))
            Text(page.name).font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
        }
        .padding(.leading, 10)
        .padding(.trailing, Tokens.space3)
        .frame(minHeight: 32)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat-page-chip")
    }
}
