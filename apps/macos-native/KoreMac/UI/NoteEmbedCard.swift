import SwiftUI

/// A `![[Note]]` line drawn in place, as the iPhone draws it (EmbedBlocks
/// `.note`): the embedded note's title with an open button, then its
/// Markdown (the whole note, its section, or its block) read as the editor
/// reads it, live. The Markdown line stays the source: a click on the card
/// puts the caret on it, which shows the line as typed over the card.
/// The card reports its height; the line keeps exactly that room.
struct MacNoteEmbedCard: View {
    let embed: EmbedSyntax.NoteEmbed
    /// The note holding the embed: it never shows itself.
    let sourcePath: String
    let actions: EmbedActions
    /// The card's laid-out height, each time it changes.
    let onHeight: (CGFloat) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var shown: Shown = .loading
    @State private var bodyHeight: CGFloat = 0

    enum Shown: Equatable { case loading, missing, itself, noHeading(String), body(String) }

    /// The room a card takes before it has measured itself.
    static let startHeight: CGFloat = 120
    /// The body shows this much, then fades out (the iPhone's card).
    static let maxBody: CGFloat = 240
    private static let header: CGFloat = 40

    var body: some View {
        let note = session.linkedNote(embed.target)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Note", size: 16).foregroundStyle(MacTokens.textSecondary)
                Text(note?.displayTitle ?? label)
                    .font(MacTokens.font(MacTokens.textSm, .semibold))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                if let folder = note?.folder, !folder.isEmpty {
                    Text(folder)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1)
                }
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
            .frame(height: Self.header)
            content
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command), let note, note.path != sourcePath { session.go(.note(note.path)) } else { actions.edit() }
        }
        .contextMenu {
            if let note, note.path != sourcePath { Button("Open \(label)") { session.go(.note(note.path)) } }
            Button("Edit as typed") { actions.edit() }
            Divider()
            Button("Remove from note", role: .destructive) { actions.remove() }
        }
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { onHeight($0) }
        .frame(maxHeight: .infinity, alignment: .top)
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
        case .body(let markdown) where markdown.isEmpty: message("This note is empty.")
        case .body(let markdown):
            // Short notes take their own height; a long one shows its top
            // and fades out: the open button reads the rest.
            text(markdown)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
                .frame(height: bodyHeight > 0 ? min(bodyHeight, Self.maxBody) : nil, alignment: .top)
                .clipped()
                .overlay(alignment: .bottom) {
                    if bodyHeight > Self.maxBody {
                        LinearGradient(colors: [MacTokens.surfaceHover.opacity(0), MacTokens.surfaceHover], startPoint: .top, endPoint: .bottom)
                            .frame(height: 36)
                            .allowsHitTesting(false)
                    }
                }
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
            .padding(.bottom, MacTokens.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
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
            return .body(NoteMarks.reading(lines.joined(separator: "\n")).trimmingCharacters(in: .whitespacesAndNewlines))
        }.value
        set(next)
    }

    private func set(_ next: Shown) { if shown != next { shown = next } }
}
