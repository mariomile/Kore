import SwiftUI

/// The thinking line above a reply (Kore's chat-thinking.tsx): while the
/// model works the newest summary heading or "Thinking", then "Thought for
/// 12s". With a summary it folds open on a tap.
struct ChatThinkingLine: View {
    let thinking: ChatThinking
    let live: Bool
    @State private var open = false
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let summary = thinking.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let working = live && thinking.durationMs == nil
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Button {
                withAnimation(.koreSnappy) { open.toggle() }
            } label: {
                HStack(spacing: Tokens.space1) {
                    Text(thinking.line(live: live)).font(.inter(13)).lineLimit(1)
                        .opacity(working && dim ? 0.45 : 1)
                    if !summary.isEmpty { KoreIcon(name: open ? "ChevronDown" : "ChevronRight", size: 14) }
                }
                .foregroundStyle(Color(token: Tokens.textMuted))
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(summary.isEmpty)
            .accessibilityIdentifier("chat-thinking")
            .accessibilityValue(summary.isEmpty ? "" : open ? "Expanded" : "Collapsed")
            if open, !summary.isEmpty {
                Text(Self.styled(summary)).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .onAppear { if working, !reduceMotion { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true } } }
        .onChange(of: working) { _, now in if !now { withAnimation(.default) { dim = false } } }
    }

    private static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// The notes that rode along with a question, collapsed to one pill above
/// the reply (Kore's chat-context-sources.tsx); a row opens the note.
struct ChatContextSources: View {
    let paths: [String]
    let openNote: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Button {
                withAnimation(.koreSnappy) { open.toggle() }
            } label: {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Note", size: 14)
                    Text(ContextSources.count(paths.count)).font(.inter(12)).lineLimit(1)
                    KoreIcon(name: "ChevronDown", size: 12).rotationEffect(.degrees(open ? 180 : 0))
                }
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .padding(.horizontal, Tokens.space3)
                .frame(minHeight: 28)
                .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .padding(.vertical, -8)
            .accessibilityLabel("Used \(ContextSources.count(paths.count))")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("chat-sources")
            if open {
                VStack(spacing: 0) {
                    ForEach(paths, id: \.self) { path in
                        let title = store.vault.summary(of: path)?.displayTitle
                            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                        let crumb = NotePlace.crumbs(path).joined(separator: " › ")
                        Button { openNote(path) } label: {
                            HStack(spacing: Tokens.space3) {
                                KoreIcon(name: "Note", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(title).font(.inter(15)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                    if !crumb.isEmpty {
                                        Text(crumb).font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, Tokens.space3)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityLabel("Open note \(title)")
                    }
                }
                .padding(Tokens.space1)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover).opacity(0.5)))
                .transition(.opacity)
            }
        }
    }
}

/// An edit as a line diff (Kore's chat-note-patch-card.tsx): added lines on
/// a soft accent wash, removed ones on a soft destructive wash, mono type.
struct ChatDiffBlock: View {
    let rows: [DiffRow]
    var dimmed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                        Text(row.kind == .added ? "+" : row.kind == .removed ? "\u{2212}" : " ")
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .frame(width: 10)
                        Text(row.text.isEmpty ? " " : row.text)
                            .foregroundStyle(Color(token: Self.ink(row.kind)))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(Font(Tokens.mono(12)))
                    .padding(.horizontal, Tokens.space1)
                    .padding(.vertical, 1)
                    .background(Self.wash(row.kind))
                }
            }
        }
        .frame(maxHeight: 256)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surface)))
        .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous))
        .opacity(dimmed ? 0.6 : 1)
        .accessibilityIdentifier("chat-diff")
    }

    private static func ink(_ kind: DiffRow.Kind) -> UIColor {
        switch kind {
        case .added: Tokens.text
        case .removed: Tokens.destructive
        case .same: Tokens.textSecondary
        }
    }

    private static func wash(_ kind: DiffRow.Kind) -> Color {
        switch kind {
        case .added: Color(token: Tokens.accent).opacity(0.1)
        case .removed: Color(token: Tokens.destructive).opacity(0.1)
        case .same: .clear
        }
    }
}

/// The notes a reply read or changed, as small page cards under its steps
/// (ActivityRuns.touched): title, a page's first lines drawn as bars, its
/// folder; a note the reply changed says so. A tap opens the note.
struct TouchedNoteCards: View {
    let notes: [ActivityRuns.TouchedNote]
    let openNote: (String) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Tokens.space2) {
                ForEach(notes) { note in card(note) }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func card(_ note: ActivityRuns.TouchedNote) -> some View {
        let title = store.note(at: note.path)?.displayTitle
            ?? ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let crumb = NotePlace.crumbs(note.path).joined(separator: " / ")
        return Button { openNote(note.path) } label: {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Note", size: 14).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(title).font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Spacer(minLength: 0)
                    if note.edited {
                        Text("Edited").font(.kore(.meta, .medium)).foregroundStyle(Color(token: Tokens.success))
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach([0.9, 0.65, 0.8], id: \.self) { share in
                        Capsule().fill(Color(token: Tokens.border)).frame(width: 140 * share, height: 4)
                    }
                }
                if !crumb.isEmpty {
                    Text(crumb).font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                }
            }
            .padding(.horizontal, Tokens.space3)
            .padding(.vertical, Tokens.space3)
            .frame(width: 176, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(note.edited ? "Edited \(title), open" : "Open \(title)")
        .accessibilityIdentifier("chat-touched-note")
    }
}

/// A step's icon on a small round tile, so every action of the reply reads
/// by its shape (search, read, edit) before its words.
struct StepGlyph: View {
    let icon: String

    var body: some View {
        KoreIcon(name: icon, size: 14)
            .frame(width: 24, height: 24)
            .background(Circle().fill(Color(token: Tokens.surface)))
    }
}
