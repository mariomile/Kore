import SwiftUI

/// What the chat reads, as a sheet (Kore's chat-focus-drawer.tsx): All notes,
/// or up to five picked notes. Picks apply on Done; closing the sheet any
/// other way leaves the chat as it was.
struct ChatFocusSheet: View {
    let initial: [NoteSummary]
    let done: ([NoteSummary]) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [NoteSummary]
    @State private var query = ""

    init(initial: [NoteSummary], done: @escaping ([NoteSummary]) -> Void) {
        self.initial = initial
        self.done = done
        _picked = State(initialValue: initial)
    }

    private var full: Bool { picked.count >= ChatScope.maxNotes }

    var body: some View {
        let pickedPaths = Set(picked.map(\.path))
        let notes = Array((query.isEmpty ? store.notes : store.filtered(query)).prefix(60))
            .filter { !query.isEmpty || !pickedPaths.contains($0.path) }
        NavigationStack {
            List {
                if query.isEmpty {
                    row(icon: "Notebook", name: "All notes", detail: store.vault.root.lastPathComponent, checked: picked.isEmpty) { picked = [] }
                        .accessibilityIdentifier("chat-focus-all")
                    ForEach(picked) { note in
                        row(icon: "Note", name: note.displayTitle, detail: NotePickerRows.detail(path: note.path, typeName: nil), checked: true) { toggle(note) }
                    }
                }
                Section {
                    ForEach(notes) { note in
                        row(icon: "Note", name: note.displayTitle, detail: NotePickerRows.detail(path: note.path, typeName: nil), checked: pickedPaths.contains(note.path)) { toggle(note) }
                    }
                } header: {
                    Text(full ? "Up to \(ChatScope.maxNotes) notes" : query.isEmpty ? "Recent notes" : "Notes")
                        .font(.inter(13, .medium)).foregroundStyle(Color(token: Tokens.textMuted)).textCase(nil)
                }
            }
            .koreList()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find notes…")
            .navigationTitle("Chat about")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { Haptics.notify(.success); done(picked); dismiss() }
                        .font(.inter(17, .semibold)).foregroundStyle(Color(token: Tokens.accent))
                        .accessibilityIdentifier("chat-focus-done")
                }
            }
        }
        .presentationDetents([.large])
    }

    private func toggle(_ note: NoteSummary) {
        Haptics.selection()
        if let at = picked.firstIndex(where: { $0.path == note.path }) { picked.remove(at: at) }
        else if !full { picked.append(note) }
    }

    private func row(icon: String, name: String, detail: String?, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if checked { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowSeparator(.hidden)
        .accessibilityValue(checked ? "Selected" : "")
    }
}
