import SwiftUI

/// The sheets behind All notes' sort button, its Updated chip and a folder
/// page's ••• button, after Kore's all-notes-sort-drawer, updated-filter-drawer
/// and folder-actions-drawer.

/// A tappable row of a sheet's list: the label, a check when chosen. The row
/// stays neutral; the chosen one carries the accent check (section 4).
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
            HStack(spacing: KoreLayout.glyphGap) {
                if let icon { KoreGlyph(name: icon) }
                Text(label).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                Spacer(minLength: Tokens.space2)
                if let detail {
                    Text(detail).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary)).monospacedDigit()
                }
                if chosen {
                    KoreIcon(name: trailing ?? "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
                }
            }
            .padding(.horizontal, Tokens.rowPadding)
            .frame(minHeight: KoreLayout.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
        // In a List the row sits 4 from the card edge, its content 16 in.
        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardInset, bottom: 0, trailing: Tokens.cardInset))
        .listRowSeparator(.hidden)
        .listRowBackground(Color(token: Tokens.surface))
    }
}

/// A group of rows in a card with its label above (a sheet's section).
private struct SheetSection<Content: View>: View {
    let title: String?
    var footer: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if let title { SectionLabel(text: title).padding(.horizontal, Tokens.cardPadding) }
            KoreCard(content: content)
            if let footer {
                Text(footer)
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.horizontal, Tokens.cardPadding)
            }
        }
    }
}

/// Sort by Last updated, Last opened or Title, then the direction (Last
/// opened has none: recent first). Choices apply at once
/// and the sheet stays, so a field and its direction are one visit.
struct SortSheet: View {
    @Binding var sort: NoteListScreen.Sort

    var body: some View {
        KoreSheet(title: "Sort") {
            VStack(alignment: .leading, spacing: Tokens.space4) {
                // A field that reads one way has no Order row; the footer moves up with it.
                SheetSection(title: "Sort by", footer: sort.field == .opened ? pinnedNote : nil) {
                    field("Last updated", .updated)
                    field("Last opened", .opened)
                    field("Title", .title)
                }
                if sort.field != .opened {
                    VStack(alignment: .leading, spacing: Tokens.space2) {
                        SectionLabel(text: "Order").padding(.horizontal, Tokens.cardPadding)
                        KoreSegmented(
                            options: [
                                .init(value: sort.field == .title, title: sort.field == .updated ? "Newest first" : "A to Z",
                                      label: sort.field == .updated ? "Newest first" : "A to Z"),
                                .init(value: sort.field == .updated, title: sort.field == .updated ? "Oldest first" : "Z to A",
                                      label: sort.field == .updated ? "Oldest first" : "Z to A"),
                            ],
                            selection: Binding(get: { sort.ascending }, set: { sort = NoteListScreen.Sort(sort.field, ascending: $0) }),
                            fullWidth: true)
                        Text(pinnedNote)
                            .font(.kore(.secondary))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .padding(.horizontal, Tokens.cardPadding)
                    }
                }
            }
            .padding(.top, Tokens.space2)
        }
        .koreFeedback(.selection, trigger: sort)
    }

    private var pinnedNote: String { "Pinned notes always stay on top." }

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
        KoreSheet(title: "Updated") {
            VStack(alignment: .leading, spacing: Tokens.space4) {
                SheetSection(title: nil) {
                    ForEach(NoteListScreen.UpdatedRange.presets, id: \.label) { range in
                        ChoiceRow(label: range.label, icon: "History", detail: "\(count(range))", chosen: current?.label == range.label) { choose(range) }
                    }
                }
                SheetSection(title: "Custom range") {
                    day("From", $from)
                    day("To", $to)
                    Button {
                        choose(NoteListScreen.UpdatedRange(from: from, to: to))
                    } label: {
                        Text("Apply range")
                            .font(.kore(.control, .medium))
                            .foregroundStyle(Color(token: Tokens.accent))
                            .frame(maxWidth: .infinity, minHeight: KoreLayout.rowSingle)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(KorePressStyle())
                    .disabled(from == nil && to == nil)
                }
                if current != nil {
                    KoreCard {
                        Button { choose(nil) } label: {
                            Text("Clear filter")
                                .font(.kore(.control, .medium))
                                .foregroundStyle(Color(token: Tokens.textSecondary))
                                .frame(maxWidth: .infinity, minHeight: KoreLayout.rowSingle)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(KorePressStyle())
                    }
                }
            }
            .padding(.top, Tokens.space2)
        }
    }

    /// One end of the range: a date, or "Any" for no limit on that side.
    private func day(_ title: String, _ date: Binding<Date?>) -> some View {
        HStack(spacing: Tokens.space2) {
            Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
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
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: KoreLayout.rowSingle)
            }
        }
        .padding(.horizontal, Tokens.rowPadding)
        .frame(minHeight: KoreLayout.rowSingle)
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
        KoreSheet(title: atTop ? "Notes" : String(folder.split(separator: "/").last ?? "Folder")) {
            KoreCard {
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
                        HStack(spacing: KoreLayout.glyphGap) {
                            KoreGlyph(name: "FolderOpen")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Include subfolders").font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                                Text("Also list the notes inside them").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                            }
                        }
                    }
                    .tint(Color(token: Tokens.accent))
                    .padding(.horizontal, Tokens.rowPadding)
                    .frame(minHeight: KoreLayout.rowDouble)
                    .koreFeedback(.selection, trigger: includeSubfolders)
                }
                if !fixed {
                    action("Move to Trash", icon: "Trash", .trash, destructive: true)
                }
            }
            .padding(.top, Tokens.space2)
        }
    }

    private func action(_ title: String, icon: String, _ kind: NoteListScreen.FolderAction, destructive: Bool = false) -> some View {
        Button {
            choose(kind)
            dismiss()
        } label: {
            KoreRow(glyph: icon, title: title, tint: destructive ? Tokens.destructive : Tokens.text,
                    glyphTint: destructive ? Tokens.destructive : Tokens.textSecondary)
                .padding(.horizontal, Tokens.rowPadding)
        }
        .buttonStyle(KorePressStyle())
    }
}

/// The ⋯ on Incoming backlinks (Kore's backlinks-menu-sheet): Expand all and
/// Collapse all close it; a sort applies at once, and a second tap on the
/// active one flips its direction, so it stays open for that.
struct BacklinksOptionsSheet: View {
    @Binding var sort: String
    let setAll: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss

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
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.medium])
        .koreFeedback(.selection, trigger: sort)
    }
}
