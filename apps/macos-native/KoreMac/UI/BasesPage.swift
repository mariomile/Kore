import SwiftUI

/// Bases (Tauri's bases-index.tsx): every `.base` file in the vault, each
/// opening its base page. Reached as `.base("", nil)`, Tauri's base route
/// with no path.
struct BasesPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var paths: [String]?

    var body: some View {
        VStack(spacing: 0) {
            HStack { PageTitle("Bases", count: paths.flatMap { $0.isEmpty ? nil : $0.count.formatted() }); Spacer(minLength: 0) }
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .frame(height: MacTokens.pageBar)
            PageScroll {
                VStack(alignment: .leading, spacing: MacTokens.space4) {
                    if let paths {
                        if paths.isEmpty {
                            EmptyState(icon: "TableView", title: "No bases yet",
                                       detail: "A base you build in Obsidian shows up here, live over your notes, the moment its file is in the vault.")
                                .frame(maxWidth: .infinity, minHeight: 360)
                        } else {
                            Text("These tables come from Obsidian and still work there. A base that lists one tag can also become a tab of that type in Kore. Your Obsidian files stay as they are.")
                                .font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).lineSpacing(3)
                                .frame(maxWidth: 480, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            VStack(spacing: 0) {
                                ForEach(paths, id: \.self) { path in BaseRow(path: path) }
                            }
                            .padding(.horizontal, -MacTokens.space3)
                            // Other bases, another answer.
                            BasesAsTabs(paths: paths).id(paths)
                        }
                    } else {
                        ProgressView().controlSize(.small).accessibilityLabel("Loading bases")
                            .frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .padding(.bottom, MacTokens.space12)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: store.revision) {
            let vault = store.vault
            let found = await Task.detached(priority: .userInitiated) {
                vault.files().filter { $0.kind == .base }.map(\.path)
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            }.value
            if found != paths { paths = found }
        }
    }

    private struct BaseRow: View {
        let path: String
        @Environment(MacSession.self) private var session
        @State private var hovering = false

        var body: some View {
            Button { session.go(.base(path, nil)) } label: {
                HStack(spacing: MacTokens.space3) {
                    KoreIcon(name: "TableView", size: 16).foregroundStyle(MacTokens.textSecondary)
                    Text(BaseFile.displayName(path)).font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Spacer(minLength: MacTokens.space3)
                    Text(CanvasLibrary.folderName(path)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                }
                .lineLimit(1)
                .padding(.horizontal, MacTokens.space3)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onPointer { hovering = $0 }
        }
    }
}

/// Bases as tabs of their type (convert-to-types.tsx): each base about one
/// tag becomes tabs of that type; the summary says what moved and what a
/// type's tabs can't hold. The `.base` files stay as they are.
private struct BasesAsTabs: View {
    let paths: [String]
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var report: BaseConvert.Report?
    @State private var showsNotes = false
    @State private var showsSkipped = false

    var body: some View {
        if let report {
            summary(report)
        } else {
            SettingsButton(title: "Add as tabs of their type", kind: .soft) { run() }
                .accessibilityIdentifier("bases.convert")
        }
    }

    private func run() {
        let result = BaseConvert.run(paths, vault: store.vault) { tag in store.members(of: tag) }
        for entry in result.converted { store.noteChangedOnDisk("tags/" + NoteType.fold(entry.tag) + ".md") }
        report = result
    }

    private func words(_ report: BaseConvert.Report) -> String {
        switch report.converted.count {
        case 0: "No base became a tab: none of them lists the notes of a single tag."
        case 1: "1 base is now a tab of its type. Your Obsidian files are unchanged."
        case let count: "\(count) bases are now tabs of their type. Your Obsidian files are unchanged."
        }
    }

    private func summary(_ report: BaseConvert.Report) -> some View {
        let tags = report.converted.map(\.tag).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let carried = report.converted.filter { !$0.notes.isEmpty }
        return VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(words(report))
                .font(MacTokens.row).foregroundStyle(MacTokens.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("bases.summary")
            if !tags.isEmpty {
                HStack(spacing: MacTokens.space2) {
                    ForEach(tags, id: \.self) { tag in
                        let type = store.types.first { $0.key == NoteType.fold(tag) }
                        SettingsButton(title: type.map { [$0.glyph, $0.name].compactMap(\.self).joined(separator: " ") } ?? "#" + tag,
                                       icon: type.flatMap { $0.glyph == nil ? $0.symbol ?? "Layers" : nil }) { session.go(.tag(tag)) }
                    }
                }
                .padding(.bottom, MacTokens.space1)
            }
            if !carried.isEmpty {
                disclosure("What didn’t carry over", open: $showsNotes) {
                    ForEach(carried, id: \.path) { entry in
                        ForEach(entry.notes, id: \.self) { note in detail(entry.path, note) }
                    }
                }
            }
            if !report.skipped.isEmpty {
                disclosure("Left as they were \(report.skipped.count)", open: $showsSkipped) {
                    ForEach(Array(report.skipped.enumerated()), id: \.offset) { _, entry in detail(entry.path, entry.reason) }
                }
            }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What changed")
    }

    private func detail(_ path: String, _ words: String) -> some View {
        Text("\(BaseFile.displayName(path)): \(words)")
            .font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, MacTokens.space5)
    }

    private func disclosure<Content: View>(_ title: String, open: Binding<Bool>, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Button { withAnimation(MacTokens.snappy) { open.wrappedValue.toggle() } } label: {
                HStack(spacing: 6) {
                    KoreIcon(name: open.wrappedValue ? "ChevronDown" : "ChevronRight", size: 14)
                    Text(title).font(MacTokens.row)
                }
                .foregroundStyle(MacTokens.textSecondary)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            if open.wrappedValue { content() }
        }
    }
}
