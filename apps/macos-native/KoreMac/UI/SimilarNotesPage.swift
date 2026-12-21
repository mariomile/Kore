import AppKit
import SwiftUI

/// ••• > Similar notes, ⌥⌘S (similar-notes-section.tsx as a page, Mario
/// 2026-12-21: in a split of its own beside the note, like the chat): the
/// notes closest in meaning to what a note or a day says, each with its
/// folder. Search by meaning is Apple's own model on this Mac; the page says
/// so when it is off. Neighbours are found again after each save.
struct SimilarNotesPage: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var found: [NoteSummary]?
    static let limit = 8

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            PageTitle("Similar notes", count: found.map { $0.isEmpty ? nil : ContextSources.count($0.count) } ?? nil)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            Text(store.note(at: path)?.displayTitle ?? (path as NSString).lastPathComponent)
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.textMuted)
                .lineLimit(1)
            content
        }
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, MacTokens.space6)
        .padding(.top, MacTokens.space3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: "\(path)-\(store.revision)") { await load() }
    }

    @ViewBuilder private var content: some View {
        if !SemanticPrefs.enabled {
            EmptyState(icon: "Search", title: "Search by meaning is off",
                       detail: "Turn on Semantic search in Settings → Search to see notes close to this one.")
            SettingsButton(title: "Open Settings", kind: .link) { session.showsSettings = true }
                .frame(maxWidth: .infinity)
        } else if let found {
            if found.isEmpty {
                EmptyState(icon: "Notes", title: "Nothing close yet",
                           detail: "Notes that talk about the same things show up here as you write.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(found) { SimilarNoteRow(note: $0) }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("similar.content")
            }
        }
    }

    /// The note's words as the query, the note itself left out of the answer.
    private func load() async {
        guard SemanticPrefs.enabled else { return }
        let path = path, vault = store.vault
        let words = await Task.detached(priority: .utility) { () -> String in
            guard let text = try? vault.read(path) else { return "" }
            return String(LatestDecision.plainInline(String(NoteText.splitFrontmatter(text).1)).prefix(600))
        }.value
        guard !Task.isCancelled else { return }
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { found = []; return }
        let paths = await SemanticIndex.shared.search(words, limit: Self.limit + 1)
        guard !Task.isCancelled else { return }
        found = paths.filter { $0 != path }.prefix(Self.limit).compactMap { store.note(at: $0) }
    }
}

/// One neighbour: its title over its folder; a click opens it in this pane,
/// ⌘-click beside it.
private struct SimilarNoteRow: View {
    let note: NoteSummary
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button {
            if NSEvent.modifierFlags.contains(.command) { session.split(.right, route: .note(note.path)) } else { session.go(.note(note.path)) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(note.displayTitle)
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                if !note.folder.isEmpty {
                    Text(NotePlace.crumbs(note.path).joined(separator: " › "))
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, MacTokens.space2)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .accessibilityLabel(note.displayTitle)
        .accessibilityIdentifier("similar.row")
    }
}
