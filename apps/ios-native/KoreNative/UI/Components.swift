import SwiftUI

// Shared pieces, so every screen speaks the same language: Kore's tokens on
// Apple's own materials and motion (Liquid Glass, symbol effects, springs).

/// A transient message on Liquid Glass at the bottom of the screen, with an
/// optional action (Undo). The way Apple's own apps confirm an action.
struct GlassToast: View {
    let text: String
    var symbol: String? = nil
    var action: (label: String, run: () -> Void)? = nil

    var body: some View {
        HStack(spacing: Tokens.space2) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .symbolEffect(.bounce, value: text)
            }
            Text(text)
                .font(.inter(14, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(2)
            if let action {
                Button(action.label, action: action.run)
                    .font(.inter(14, .semibold))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, action == nil ? Tokens.space4 : Tokens.space2)
        .frame(minHeight: 48)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space3)
        .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.92, anchor: .bottom)))
    }
}

/// An empty screen: Apple's ContentUnavailableView in Kore's type and inks.
struct EmptyState: View {
    let title: String
    let symbol: String
    var message: String? = nil

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
                    .font(.inter(17, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
            } icon: {
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .symbolEffect(.bounce, options: .nonRepeating)
            }
        } description: {
            if let message {
                Text(message)
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
    }
}

/// A note row that opens the note, grows into it (zoom transition) and,
/// on a long press, shows the note itself with quick actions.
struct NoteRowButton: View {
    let note: NoteSummary
    let zoom: Namespace.ID
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        Button {
            Perf.shared.begin("note_open")
            open(note)
        } label: {
            NoteRow(note: note)
        }
        .buttonStyle(RowPressStyle())
        .matchedTransitionSource(id: note.id, in: zoom)
        .contextMenu {
            Button("Open", systemImage: "arrow.up.right") {
                Perf.shared.begin("note_open")
                open(note)
            }
            NoteActions(note: note)
        } preview: {
            NotePreview(note: note)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space1, bottom: 0, trailing: Tokens.space1))
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
    }
}

/// What you can do with a note from anywhere: the long-press menu on a row
/// and the ••• menu on the note page share these.
struct NoteActions: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store

    var body: some View {
        Button("Copy Link", systemImage: "link") {
            UIPasteboard.general.string = "[[\(((note.path as NSString).lastPathComponent as NSString).deletingPathExtension)]]"
        }
        ShareLink(item: store.vault.url(for: note.path)) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }
}

/// The long-press preview: the note's first lines as a page, read from disk.
struct NotePreview: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store

    var body: some View {
        let body = (try? store.vault.read(note.path)).map { String(NoteText.splitFrontmatter(String($0.prefix(1200))).1) } ?? note.preview
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text(note.title)
                .font(.inter(22, .bold))
                .kerning(-0.02 * 22)
                .foregroundStyle(Color(token: Tokens.text))
            Text(Self.readable(body, title: note.title))
                .font(.inter(15))
                .lineSpacing(4)
                .foregroundStyle(Color(token: Tokens.textSecondary))
        }
        .padding(Tokens.space5)
        .frame(width: 340, height: 420, alignment: .topLeading)
        .background(Color(token: Tokens.surface))
    }

    /// Markdown marks off, the title line dropped (it is already above).
    private static func readable(_ markdown: String, title: String) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                var s = String(line)
                for prefix in ["# ", "## ", "### ", "- [ ] ", "- [x] ", "- ", "> "] where s.hasPrefix(prefix) {
                    s = (prefix.hasPrefix("- [") ? (prefix == "- [x] " ? "✓ " : "○ ") : prefix == "- " ? "• " : "") + s.dropFirst(prefix.count)
                    break
                }
                return TaskText.plain(s)
            }
            .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty || $0 == title })
            .joined(separator: "\n")
    }
}

extension View {
    /// Kore's list: inset rounded groups on the app surface, no separators,
    /// space between groups (Craft, not the system's grey table).
    func koreList() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(Tokens.space4)
            .scrollContentBackground(.hidden)
            .background(Color(token: Tokens.surfaceApp))
    }
}
