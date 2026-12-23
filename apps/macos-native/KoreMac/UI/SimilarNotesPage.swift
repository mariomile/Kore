import SwiftUI

/// ••• > Similar notes, ⌥⌘S (similar-notes-section.tsx as a page, Mario
/// 2026-12-21: in a split of its own beside the note, like the chat): the
/// notes closest in meaning to what a note or a day says, each with its
/// folder. Search by meaning is Apple's own model on this Mac; the page says
/// so when it is off. Private notes never show as a neighbour (core
/// retrieve.ts relatedNotes). Neighbours are found again after each save.
struct SimilarNotesPage: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    /// Observed, so turning the switch on in Settings fills an open page.
    @AppStorage(SemanticPrefs.key) private var semantic = true
    @State private var found: [NoteSummary]?
    /// No vector is ready yet: the vault's first read takes minutes.
    @State private var reading = false
    static let limit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            PageTitle("Similar notes", count: found.map { $0.isEmpty ? nil : ContextSources.count($0.count) } ?? nil)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            Text(store.note(at: path)?.displayTitle ?? NoteNaming.stem(path))
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.textMuted)
                .lineLimit(1)
            content
        }
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, MacTokens.space6)
        .padding(.top, MacTokens.space3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: "\(path)-\(semantic)-\(store.revision)") { await load() }
    }

    @ViewBuilder private var content: some View {
        if !semantic {
            EmptyState(icon: "Search", title: "Search by meaning is off",
                       detail: "Turn on Find notes by meaning in Settings, Vault, to see notes close to this one.")
            SettingsButton(title: "Open Settings", kind: .link) { session.showsSettings = true }
                .frame(maxWidth: .infinity)
        } else if let found {
            if found.isEmpty {
                EmptyState(icon: "Notes", title: "Nothing close yet",
                           detail: "Notes that talk about the same things show up here as you write.")
            } else {
                PageScroll {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(found) { SimilarNoteRow(note: $0) }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("similar.content")
            }
        } else if reading {
            EmptyState(icon: "Search", title: "Reading your notes",
                       detail: "The first time takes a few minutes. Close notes show up here on their own.")
        }
    }

    /// What the index knows at once, then again once it has read the notes
    /// changed since: it is otherwise only brought up to date at launch.
    private func load() async {
        guard semantic else { return }
        await find()
        await MacSemantic.update(store).value
        await find()
        while !Task.isCancelled, await SemanticIndex.shared.status().building {
            try? await Task.sleep(for: .seconds(2))
            await find()
        }
        if !Task.isCancelled, found == nil { found = [] }
    }

    private func find() async {
        // A note with no words yet, as a new day, is close to nothing.
        guard let note = store.note(at: path), !note.preview.isEmpty else {
            if !Task.isCancelled { found = [] }
            return
        }
        let vault = store.vault
        let read = await Task.detached(priority: .utility) { () -> (body: String, hidden: Set<String>)? in
            guard let hidden = vault.privatePaths(), let text = try? vault.read(note.path) else { return nil }
            return (String(NoteText.splitFrontmatter(text).1), hidden)
        }.value
        guard let read, !Task.isCancelled else { return }
        let paths = await SemanticIndex.shared.neighbours(of: note, body: read.body, hiding: read.hidden, limit: Self.limit)
        guard !Task.isCancelled else { return }
        guard let paths else { reading = true; return }
        let next = paths.compactMap { store.note(at: $0) }
        if next != found { found = next }
    }
}

/// One neighbour: its title, how it opens, its folder; a click opens it in this pane,
/// ⌘-click beside it.
private struct SimilarNoteRow: View {
    let note: NoteSummary
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button {
            session.open(.note(note.path))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(note.displayTitle)
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                if !note.preview.isEmpty {
                    Text(note.preview)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(2)
                }
                if let folder = NotePlace.line(path: note.path, typeName: nil) {
                    Text(folder)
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
        .onPointer { hovering = $0 }
        .accessibilityLabel(note.displayTitle)
        .accessibilityIdentifier("similar.row")
    }
}
