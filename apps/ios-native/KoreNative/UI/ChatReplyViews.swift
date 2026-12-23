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

/// A note a reply changed, as one quiet row under the answer: its name opens
/// it, the count shows what changed, Undo puts it back (#860).
struct ChangedNoteRow: View {
    let note: ActivityRuns.ChangedNote
    let open: () -> Void
    /// nil while the answer is still being written.
    let undo: (() -> Void)?
    @Environment(VaultStore.self) private var store
    @State private var showsLines = false

    var body: some View {
        let title = ActivityRuns.name(note.path, in: store)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Tokens.space3) {
                Button(action: open) {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: "Note", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                        Text(title).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text))
                        if !note.crumb.isEmpty {
                            Text(note.crumb).foregroundStyle(Color(token: Tokens.textMuted)).layoutPriority(-1)
                        }
                    }
                    .lineLimit(1)
                    .frame(minHeight: KoreLayout.target)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Open \(title)")
                .accessibilityIdentifier("chat-changed")
                Spacer(minLength: 0)
                Button { withAnimation(.koreSnappy) { showsLines.toggle() } } label: {
                    Text(note.count).foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(minHeight: KoreLayout.target)
                        .contentShape(Rectangle())
                }
                .fixedSize()
                .accessibilityValue(showsLines ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("chat-changes")
                if note.undone {
                    Text("Undone").foregroundStyle(Color(token: Tokens.textMuted)).fixedSize()
                } else if let undo, !note.undoable.isEmpty {
                    Button(action: undo) {
                        Text("Undo").font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.text))
                            .frame(minWidth: KoreLayout.target, minHeight: KoreLayout.target, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .fixedSize()
                    .accessibilityLabel("Undo changes to \(title)")
                    .accessibilityIdentifier("chat-undo")
                }
            }
            .buttonStyle(.plain)
            .font(.kore(.secondary))
            if showsLines {
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    ForEach(note.lines) { line in
                        Text(line.summary).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                            .strikethrough(line.undone == true)
                        // The hunk as a line diff, as Kore's edit card shows it.
                        ForEach(line.changes ?? [], id: \.path) { change in
                            ChatDiffBlock(rows: ChatDiff.rows(before: change.before ?? "", after: change.after), dimmed: line.undone == true)
                        }
                    }
                }
                .padding(.bottom, Tokens.space2)
                .transition(.opacity)
            }
        }
    }
}
