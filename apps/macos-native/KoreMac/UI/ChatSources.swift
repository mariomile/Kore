import SwiftUI

/// The notes that rode along with a question, as one quiet pill above the
/// reply (chat-context-sources.tsx): the first notes fanned out as tiny
/// pages, then the count. Context is provenance, not the answer, so it starts
/// folded; opening it unfolds a soft card with one row per note that opens
/// it (⌘-click: in a split beside the chat).
struct MacChatSources: View {
    let paths: [String]
    @State private var open = false
    /// Pages the folded pill fans out before the count takes over.
    private static let stack = 3

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Button { withAnimation(MacTokens.snappy) { open.toggle() } } label: {
                HStack(spacing: MacTokens.space2) {
                    HStack(spacing: -8) {
                        ForEach(Array(paths.prefix(Self.stack).enumerated()), id: \.element) { index, _ in
                            MiniPage()
                                .scaleEffect(1 - CGFloat(index) * 0.1, anchor: .trailing)
                                .zIndex(Double(Self.stack - index))
                        }
                    }
                    Text(ContextSources.count(paths.count)).font(MacTokens.font(MacTokens.textXs)).lineLimit(1)
                    KoreIcon(name: "ChevronDown", size: 12)
                        .foregroundStyle(MacTokens.textMuted)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.leading, 6)
                .padding(.trailing, 10)
                .frame(height: 28)
                .background(Capsule().fill(MacTokens.surfaceHover))
                .contentShape(Capsule())
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel("Used \(ContextSources.count(paths.count))")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("chat.sources")
            if open {
                VStack(spacing: 0) {
                    ForEach(paths, id: \.self) { ChatContextNoteRow(path: $0) }
                }
                .padding(MacTokens.space1)
                .frame(maxWidth: 512, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover.opacity(0.5)))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Notes used for this reply")
                .transition(.opacity)
            }
        }
    }
}

/// The page in miniature the pill and the rows draw for a note.
private struct MiniPage: View {
    var width: CGFloat = 14
    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(MacTokens.surface)
            .decoration(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach([0.8, 0.55, 0.7], id: \.self) { share in
                        Capsule().fill(MacTokens.borderStrong).frame(width: (width - 6) * share, height: 1.5)
                    }
                }
                .padding(3)
            }
            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
            .frame(width: width, height: width * 1.25)
    }
}

/// One context note: the page in miniature, its title, and where it lives.
/// Click opens it; ⌘-click opens it in a split beside the chat.
struct ChatContextNoteRow: View {
    let path: String
    /// In an answer (`::note{path}`): on a tone of its own.
    var card = false
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let title = store.note(at: path)?.displayTitle ?? NoteNaming.stem(path)
        let crumb = NotePlace.line(path: path, typeName: nil)
        Button {
            session.open(.note(path))
        } label: {
            HStack(spacing: 10) {
                MiniPage(width: 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).lineLimit(1)
                    if let crumb {
                        Text(crumb).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(minHeight: MacTokens.rowDouble)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(fill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .rowFocusRing(radius: MacTokens.radiusLg)
        .onPointer { hovering = $0 }
        .accessibilityLabel("Open note \(title)")
        .accessibilityIdentifier(card ? "chat.note-card" : "chat.source")
    }

    private var fill: Color {
        if card { hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover } else { hovering ? MacTokens.surfaceHover : .clear }
    }
}

/// The header's "Notes in this chat" popover (chat-context-overview.tsx):
/// every note the conversation carried, once each, where each reply's pill
/// only covers that reply.
struct ChatNotesOverview: View {
    let paths: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text("Notes in this chat")
                .font(MacTokens.font(MacTokens.textXs, .medium))
                .foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space2)
            if paths.isEmpty {
                VStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "Note", size: 20).foregroundStyle(MacTokens.textMuted)
                    Text("Notes this chat reads show up here.")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, MacTokens.space6)
            } else {
                PageScroll {
                    VStack(spacing: 0) { ForEach(paths, id: \.self) { ChatContextNoteRow(path: $0) } }
                }
                .frame(maxHeight: 360)
            }
        }
        .menuCard(width: 300)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.notesOverview")
    }
}
