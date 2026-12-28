import SwiftUI

/// What a note's block adds to the options of the view it shows.
struct BlockViewActions {
    /// The type's view it shows; nil when the block has settings of its own.
    let saved: SavedView?
    /// The view was just made here: the options ask for its name first.
    let isNew: Bool
    /// "Change only here" for a saved view, "Save as a view" for the block's own.
    /// Nil for a reusable collection, which no type can hold as a view.
    let keep: (() -> Void)?
    /// The options have left the screen.
    let closed: () -> Void
}

/// The top of a block's options: the name of a view just made, where a change
/// shows, and the layout.
struct BlockViewSection: View {
    let type: NoteType
    let view: SavedView
    let layout: SavedView.Layout
    let block: BlockViewActions
    @Binding var name: String
    let rename: (String) -> Void
    let openLayouts: () -> Void
    @Environment(VaultStore.self) private var store
    /// The notes that hold a block of the view, once counted.
    @State private var notes: Int?

    var body: some View {
        if block.isNew {
            Section { ViewNameField(name: view.name, isNew: true, draft: $name, save: rename) } header: { SectionTitle(text: "Name") }
        }
        Section {
            SheetPageRow(label: "Layout", icon: layout.icon, detail: layout.label, action: openLayouts)
        } header: {
            Text(block.saved == nil ? "Only this note changes." : view.reach(of: type, notes: notes))
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .textCase(nil)
                .accessibilityIdentifier("view.reach")
        }
        .task {
            guard let saved = block.saved else { return }
            // This note counts, also while its block is not on disk yet.
            notes = max(1, await store.notesShowing(saved, of: type))
        }
    }
}

/// A view's name and Save. A view just made starts with an empty field over
/// the name it has, and what was typed is kept without Save too.
struct ViewNameField: View {
    let name: String
    var isNew = false
    /// What is typed: the page empties it when the view is not to be named.
    @Binding var draft: String
    let save: (String) -> Void
    @FocusState private var focused: Bool

    /// The name typed; nil when it is empty or the one the view has.
    static func typed(_ draft: String, over name: String) -> String? {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty || typed == name ? nil : typed
    }

    private var typed: String? { Self.typed(draft, over: name) }

    var body: some View {
        HStack(spacing: Tokens.space2) {
            TextField(isNew ? name : "View name", text: $draft)
                .font(.kore(.row))
                .submitLabel(.done)
                .focused($focused)
                .onSubmit(commit)
                .accessibilityLabel("View name")
                .accessibilityIdentifier("view-name")
            KoreTextButton(title: "Save", action: commit).disabled(typed == nil)
        }
        .padding(.leading, Tokens.rowPadding)
        .frame(minHeight: KoreLayout.rowSingle)
        .sheetRow(trailing: Tokens.rowPadding)
        .onAppear {
            guard draft.isEmpty else { return }
            if isNew { focused = true } else { draft = name }
        }
        .onDisappear { if isNew, let typed { save(typed) } }
    }

    private func commit() {
        focused = false
        if let typed { save(typed) }
    }
}

/// "Views of Project": the view a block shows, picked among the type's.
struct BlockViewsSheet: View {
    let type: NoteType
    let current: String?
    /// The block shows all the notes, with settings of its own.
    let isAll: Bool
    let show: (SavedView?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row(CollectionFence.allNotes, .table, chosen: isAll, nil)
                    ForEach(type.views) { row($0.name, $0.noteLayout, chosen: $0.id == current, $0) }
                }
            }
            .koreList()
            .navigationTitle("Views of \(type.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetDoneButton(dismiss: dismiss) }
        }
    }

    private func row(_ name: String, _ layout: SavedView.Layout, chosen: Bool, _ view: SavedView?) -> some View {
        ChoiceRow(label: name, icon: layout.icon, chosen: chosen) {
            dismiss()
            if !chosen { show(view) }
        }
    }
}
