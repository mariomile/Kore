import SwiftUI

/// ⌘K: Kore's command palette for notes. Type to search the vault (the
/// index's full text when there is one), arrows to move, Return to open,
/// or make a note of that name.
struct QuickOpen: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [NoteSummary] = []
    @State private var selected = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "Search", size: 18).foregroundStyle(MacTokens.textMuted)
                TextField("Search or create a note", text: $query)
                    .textFieldStyle(.plain)
                    .font(MacTokens.font(MacTokens.textLg))
                    .focused($focused)
                    .onSubmit(open)
            }
            .padding(.horizontal, MacTokens.space4)
            .frame(height: 52)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                            QuickRow(row: row, selected: i == selected)
                                .id(i)
                                .onTapGesture { selected = i; open() }
                        }
                    }
                    .padding(MacTokens.space1)
                }
                .frame(height: 360)
                .onChange(of: selected) { _, i in proxy.scrollTo(i) }
            }
        }
        .frame(width: 620)
        .background(MacTokens.surface)
        .onAppear { focused = true; refresh() }
        .onChange(of: query) { _, _ in selected = 0; refresh() }
        .onKeyPress(.downArrow) { selected = min(selected + 1, max(0, rows.count - 1)); return .handled }
        .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
        .onKeyPress(.escape) { dismiss(); return .handled }
    }

    enum Row: Hashable {
        case note(NoteSummary)
        case create(String)
    }

    private var rows: [Row] {
        let q = query.trimmingCharacters(in: .whitespaces)
        var list = results.map(Row.note)
        if !q.isEmpty && !results.contains(where: { $0.title.caseInsensitiveCompare(q) == .orderedSame }) {
            list.append(.create(q))
        }
        return list
    }

    private func refresh() {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            results = Array(store.notes.sorted { (store.opens[$0.path] ?? $0.modified) > (store.opens[$1.path] ?? $1.modified) }.prefix(30))
            return
        }
        Task {
            let found = await store.lookup(q)
            if query.trimmingCharacters(in: .whitespaces) == q { results = Array(found.notes.prefix(50)) }
        }
    }

    private func open() {
        guard rows.indices.contains(selected) else { return }
        switch rows[selected] {
        case .note(let note): session.go(.note(note.path))
        case .create(let title):
            if let note = store.createLinkedNote(title) { session.go(.note(note.path)) }
        }
        dismiss()
    }
}

private struct QuickRow: View {
    let row: QuickOpen.Row
    let selected: Bool

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            switch row {
            case .note(let note):
                KoreIcon(name: "Note").foregroundStyle(MacTokens.textSecondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(note.displayTitle).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
                    if !note.preview.isEmpty {
                        Text(note.preview).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                    }
                }
                Spacer(minLength: MacTokens.space3)
                if !note.folder.isEmpty {
                    Text((note.folder as NSString).lastPathComponent).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                }
            case .create(let title):
                KoreIcon(name: "NotePlus").foregroundStyle(MacTokens.accent)
                Text("Create “\(title)”").font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Spacer()
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(selected ? MacTokens.surfaceActive : .clear))
        .contentShape(Rectangle())
    }
}
