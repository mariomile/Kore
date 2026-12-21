import SwiftUI

/// The note's `![[Note]]` embeds, drawn under the editor as Tauri's note pane
/// does (components/notes/embedded-note.tsx): the Markdown stays the source,
/// each card shows the embedded note, its section, or its block, live.
struct NoteEmbeds: View {
    let embeds: [EmbedSyntax.NoteEmbed]
    /// The note holding the embeds: it never shows itself.
    let path: String

    var body: some View {
        if embeds.isEmpty {
            Color.clear.frame(height: 0)
        } else {
            VStack(alignment: .leading, spacing: MacTokens.space6) {
                ForEach(Array(embeds.enumerated()), id: \.offset) { _, embed in
                    EmbeddedNoteCard(embed: embed, sourcePath: path)
                }
            }
        }
    }
}

/// One embed: the note's title with an open button, then its Markdown read
/// as the editor reads it, scrolling past 28rem as Tauri's card does.
struct EmbeddedNoteCard: View {
    let embed: EmbedSyntax.NoteEmbed
    let sourcePath: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var shown: Shown = .loading

    enum Shown: Equatable { case loading, missing, itself, noHeading(String), body(String) }

    /// Tauri's `max-h-[min(28rem,70vh)]`.
    static let maxBody: CGFloat = 448

    var body: some View {
        let note = session.linkedNote(embed.target)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MacTokens.space3) {
                Text(note?.displayTitle ?? label)
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let note, note.path != sourcePath {
                    Button { session.go(.note(note.path)) } label: {
                        KoreIcon(name: "ExternalLink", size: 14).foregroundStyle(MacTokens.textMuted)
                            .frame(width: 28, height: 28).contentShape(Circle())
                    }
                    .buttonStyle(.korePlain)
                    .help("Open \(label)")
                    .accessibilityLabel("Open \(label)")
                }
            }
            .padding(.leading, MacTokens.space3)
            .padding(.trailing, MacTokens.space1)
            .frame(height: 40)
            content
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        }
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceApp))
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "kore-note" else {
                session.openWeb(url, flip: NSEvent.modifierFlags.contains(.option))
                return .handled
            }
            session.openLink(url.host(percentEncoded: false).map { $0 + url.path(percentEncoded: false) } ?? url.path(percentEncoded: false))
            return .handled
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Embed \(label)")
        .task(id: "\(note?.path ?? "")#\(embed.heading ?? "")#\(store.revision)") { await load(note) }
    }

    private var label: String { embed.heading.map { "\(embed.target) #\($0)" } ?? embed.target }

    @ViewBuilder private var content: some View {
        switch shown {
        case .loading: message("Loading note…")
        case .missing: message("[[\(embed.target)]] doesn’t match a note in this vault.")
        case .itself: message("This note can’t embed itself.")
        case .noHeading(let title): message("No heading “\(embed.heading ?? "")” in \(title).")
        case .body(let markdown):
            // Short notes take their own height; long ones scroll inside the card.
            ViewThatFits(in: .vertical) {
                text(markdown)
                ScrollView { text(markdown) }.scrollIndicators(.automatic)
            }
            .frame(maxHeight: Self.maxBody, alignment: .top)
        }
    }

    private func text(_ markdown: String) -> some View {
        MacMarkdownText(markdown: markdown, size: MacTokens.textSm)
            .padding(.horizontal, MacTokens.space3)
            .padding(.bottom, MacTokens.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func message(_ words: String) -> some View {
        Text(words)
            .font(MacTokens.font(MacTokens.textSm))
            .foregroundStyle(MacTokens.textMuted)
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space6)
    }

    private func load(_ note: NoteSummary?) async {
        guard let note else { return set(.missing) }
        guard note.path != sourcePath else { return set(.itself) }
        let vault = store.vault, heading = embed.heading, title = note.displayTitle
        let next = await Task.detached(priority: .userInitiated) { () -> Shown in
            guard let source = try? vault.read(note.path) else { return .missing }
            guard let markdown = EmbedSyntax.transclusion(source, heading: heading) else { return .noHeading(title) }
            // The card's header names the note: its own `# Title` would say it twice.
            var lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
            if heading == nil, let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "# " + note.title {
                lines.removeFirst()
            }
            return .body(lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
        set(next)
    }

    private func set(_ next: Shown) { if shown != next { shown = next } }
}
