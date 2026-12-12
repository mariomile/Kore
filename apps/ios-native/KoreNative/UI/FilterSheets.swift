import SwiftUI

/// The sheets behind All notes' sort button, its Updated chip and a folder
/// page's ••• button, after Kore's all-notes-sort-drawer, updated-filter-drawer
/// and folder-actions-drawer.

/// A tappable row of a sheet's list: the label, a check when chosen.
struct ChoiceRow: View {
    let label: String
    var icon: String?
    var detail: String?
    let chosen: Bool
    /// An icon in place of the check (a sort's direction arrow).
    var trailing: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                if let icon {
                    KoreIcon(name: icon, size: 20).foregroundStyle(Color(token: chosen ? Tokens.accent : Tokens.textSecondary))
                }
                Text(label).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                Spacer(minLength: Tokens.space2)
                if let detail {
                    Text(detail).font(.inter(14, .medium)).foregroundStyle(Color(token: Tokens.textMuted)).monospacedDigit()
                }
                if chosen, detail == nil {
                    KoreIcon(name: trailing ?? "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A 44 pt row, as Tauri's sheet rows: no extra inset above or below.
        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.space5, bottom: 0, trailing: Tokens.space5))
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: chosen ? Tokens.accentSoft : Tokens.surface))
    }
}

/// Sort by Last updated, Last opened or Title, then the direction (Last
/// opened has none: recent first). Choices apply at once
/// and the sheet stays, so a field and its direction are one visit.
struct SortSheet: View {
    @Binding var sort: NoteListScreen.Sort
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    field("Last updated", .updated)
                    field("Last opened", .opened)
                    field("Title", .title)
                } header: { SectionTitle(text: "Sort by") } footer: {
                    // A field that reads one way has no Order row; the footer moves up with it.
                    if sort.field == .opened { pinnedFooter }
                }
                if sort.field != .opened { Section {
                    Picker("Order", selection: Binding(get: { sort.ascending }, set: { sort = NoteListScreen.Sort(sort.field, ascending: $0) })) {
                        Text(sort.field == .updated ? "Newest first" : "A to Z").tag(sort.field == .title)
                        Text(sort.field == .updated ? "Oldest first" : "Z to A").tag(sort.field == .updated)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } header: { SectionTitle(text: "Order") } footer: { pinnedFooter } }
            }
            .koreList()
            .navigationTitle("Sort")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium])
        .koreFeedback(.selection, trigger: sort)
    }

    private var pinnedFooter: some View {
        Text("Pinned notes always stay on top.")
            .font(.inter(13))
            .foregroundStyle(Color(token: Tokens.textMuted))
    }

    private func field(_ title: String, _ field: NoteListScreen.Sort.Field) -> some View {
        ChoiceRow(label: title, chosen: sort.field == field) {
            // Picking a field starts at its natural direction: newest first, A to Z.
            if sort.field != field { sort = NoteListScreen.Sort(field, ascending: field == .title) }
        }
    }
}

/// The Updated chip's picker: the presets, or a range of days from and to.
struct UpdatedPicker: View {
    let current: NoteListScreen.UpdatedRange?
    let count: (NoteListScreen.UpdatedRange) -> Int
    let apply: (NoteListScreen.UpdatedRange?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var from: Date?
    @State private var to: Date?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(NoteListScreen.UpdatedRange.presets, id: \.label) { range in
                        ChoiceRow(label: range.label, icon: "History", detail: "\(count(range))", chosen: current?.label == range.label) { choose(range) }
                    }
                }
                Section {
                    day("From", $from)
                    day("To", $to)
                    Button {
                        choose(NoteListScreen.UpdatedRange(from: from, to: to))
                    } label: {
                        Text("Apply range")
                            .font(.inter(16, .semibold))
                            .foregroundStyle(Color(token: Tokens.accent))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(from == nil && to == nil)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(token: Tokens.surface))
                } header: { SectionTitle(text: "Custom range") }
                if current != nil {
                    Section {
                        Button { choose(nil) } label: {
                            Text("Clear filter")
                                .font(.inter(16, .medium))
                                .foregroundStyle(Color(token: Tokens.textSecondary))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                }
            }
            .koreList()
            .navigationTitle("Updated")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// One end of the range: a date, or "Any" for no limit on that side.
    private func day(_ title: String, _ date: Binding<Date?>) -> some View {
        HStack(spacing: Tokens.space2) {
            Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
            Spacer(minLength: Tokens.space2)
            if date.wrappedValue != nil {
                DatePicker(title, selection: Binding(get: { date.wrappedValue ?? .now }, set: { date.wrappedValue = $0 }), displayedComponents: .date)
                    .labelsHidden()
                Button { date.wrappedValue = nil } label: {
                    KoreIcon(name: "Close", size: 16).foregroundStyle(Color(token: Tokens.textMuted)).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(title.lowercased())")
            } else {
                Button("Any") { date.wrappedValue = .now }
                    .font(.inter(16))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: 44)
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
    }

    private func choose(_ range: NoteListScreen.UpdatedRange?) {
        apply(range)
        dismiss()
    }
}

/// A folder page's ••• sheet, the Mac folder menu's actions: a new note or
/// subfolder, Rename, Move to…, Move to Trash, and whether the subfolders'
/// notes join the page. The top level and Kore's own folders (daily,
/// templates…) can only create.
struct FolderActionsSheet: View {
    let folder: String
    let fixed: Bool
    /// The folder is pinned to the Notes home.
    let pinned: Bool
    @Binding var includeSubfolders: Bool
    let choose: (NoteListScreen.FolderAction) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let atTop = folder.isEmpty
        let rows = 2 + (fixed ? 0 : 3) + (atTop ? 0 : 2)
        VStack(spacing: Tokens.space1) {
            action(atTop ? "New note" : "New note here", icon: "NotePlus", .newNote)
            action(atTop ? "New folder" : "New subfolder", icon: "FolderPlus", .newFolder)
            if !atTop {
                action(pinned ? "Unpin from Notes" : "Pin to Notes", icon: pinned ? "PinOff" : "Pin", .pin)
            }
            if !fixed {
                action("Rename", icon: "Pencil", .rename)
                action("Move to…", icon: "FolderMove", .move)
            }
            if !atTop {
                Toggle(isOn: $includeSubfolders) {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "FolderOpen", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Include subfolders").font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                            Text("Also list the notes inside them").font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                    }
                }
                .padding(.horizontal, Tokens.space3)
                .frame(minHeight: 56)
                .koreFeedback(.selection, trigger: includeSubfolders)
            }
            if !fixed {
                action("Move to Trash", icon: "Trash", .trash, destructive: true)
            }
        }
        .padding(.horizontal, Tokens.space3)
        .padding(.top, Tokens.space4)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(CGFloat(rows) * 52 + 56)])
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
    }

    private func action(_ title: String, icon: String, _ kind: NoteListScreen.FolderAction, destructive: Bool = false) -> some View {
        Button {
            choose(kind)
            dismiss()
        } label: {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: icon, size: 20)
                Text(title).font(.inter(16, .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color(token: destructive ? Tokens.destructive : Tokens.text))
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }
}

/// The ⋯ on Incoming backlinks (Kore's backlinks-menu-sheet): Expand all and
/// Collapse all close it; a sort applies at once, and a second tap on the
/// active one flips its direction, so it stays open for that.
struct BacklinksOptionsSheet: View {
    @Binding var sort: String
    let setAll: (Bool) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ChoiceRow(label: "Expand all", chosen: false) { setAll(true) }
                    ChoiceRow(label: "Collapse all", chosen: false) { setAll(false) }
                }
                Section {
                    let active = BacklinkSort.parts(sort)
                    ForEach(BacklinkSort.Field.allCases, id: \.self) { field in
                        ChoiceRow(label: field.label, icon: nil, detail: nil, chosen: active.field == field,
                                  trailing: active.field == field ? (active.ascending ? "ArrowUp" : "ArrowDown") : nil) {
                            sort = BacklinkSort.pick(sort, field)
                        }
                    }
                }
            }
            .koreList()
            .navigationTitle("Incoming backlinks")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
        .koreFeedback(.selection, trigger: sort)
    }
}
