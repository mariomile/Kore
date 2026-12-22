import SwiftUI

/// Bases (Tauri's bases-index.tsx): every `.base` file in the vault, each
/// opening its base page. Reached as `.base("", nil)`, Tauri's base route
/// with no path.
struct BasesPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var paths: [String]?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    Text("Bases").font(MacTokens.headline).foregroundStyle(MacTokens.text)
                    Text("Obsidian bases in this vault, shown live over your notes.")
                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1)
                }
                .frame(height: 28)
                if let paths {
                    if paths.isEmpty {
                        EmptyState(icon: "TableView", title: "No bases yet",
                                   detail: "A base you build in Obsidian shows up here, live over your notes, the moment its file is in the vault.")
                            .frame(maxWidth: .infinity, minHeight: 360)
                    } else {
                        ConvertToTypes(paths: paths)
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(paths, id: \.self) { path in BaseRow(path: path) }
                        }
                        .padding(.top, MacTokens.space3)
                        .padding(.horizontal, -MacTokens.space2)
                    }
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading bases")
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, MacTokens.space6)
            .padding(.top, MacTokens.space3)
            .padding(.bottom, MacTokens.space12)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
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
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
                    Text(BaseFile.displayName(path)).font(MacTokens.font(13, .medium)).foregroundStyle(MacTokens.text)
                    Text(path).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onPointer { hovering = $0 }
        }
    }
}

/// "Convert bases to type views" (convert-to-types.tsx): each base about one
/// tag becomes tabs of that type; the summary says what moved and what a
/// type's views can't hold. The `.base` files stay as they are.
private struct ConvertToTypes: View {
    let paths: [String]
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var running = false
    @State private var report: BaseConvert.Report?
    @State private var showsNotes = false
    @State private var showsSkipped = false

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            SettingsButton(title: running ? "Converting…" : "Convert bases to type views", disabled: running || paths.isEmpty) { run() }
                .fixedSize()
                .accessibilityIdentifier("bases.convert")
            if let report { summary(report) }
        }
        .padding(.top, MacTokens.space3)
    }

    private func run() {
        running = true
        let vault = store.vault
        let result = BaseConvert.run(paths, vault: vault) { tag in store.members(of: tag) }
        for entry in result.converted { store.noteChangedOnDisk("tags/" + NoteType.fold(entry.tag) + ".md") }
        report = result
        running = false
    }

    @ViewBuilder private func summary(_ report: BaseConvert.Report) -> some View {
        let tags = report.converted.map(\.tag).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(report.converted.isEmpty
                 ? "Nothing to convert: none of these bases lists the notes of a single tag."
                 : "\(report.converted.count) \(report.converted.count == 1 ? "base" : "bases") now live as views of \(tags.count) \(tags.count == 1 ? "type" : "types"). The .base files are unchanged.")
                .font(MacTokens.row).foregroundStyle(MacTokens.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("bases.summary")
            if !tags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        Button { session.go(.tag(tag)) } label: {
                            Text("#\(tag)").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.text)
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(Capsule().fill(MacTokens.surfaceHover))
                        }
                        .buttonStyle(.korePlain)
                    }
                }
            }
            let carried = report.converted.filter { !$0.notes.isEmpty }
            if !carried.isEmpty {
                disclosure("What didn’t carry over", open: $showsNotes) {
                    ForEach(carried, id: \.path) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(BaseFile.displayName(entry.path)).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
                            ForEach(entry.notes, id: \.self) { note in
                                Text("· " + note).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            if !report.skipped.isEmpty {
                disclosure("Left as bases (\(report.skipped.count))", open: $showsSkipped) {
                    ForEach(Array(report.skipped.enumerated()), id: \.offset) { _, entry in
                        Text("\(BaseFile.displayName(entry.path)): \(entry.reason)")
                            .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MacTokens.surfaceHover.opacity(0.6)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conversion summary")
    }

    private func disclosure<C: View>(_ title: String, open: Binding<Bool>, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(MacTokens.snappy) { open.wrappedValue.toggle() } } label: {
                HStack(spacing: 4) {
                    KoreIcon(name: open.wrappedValue ? "ChevronDown" : "ChevronRight", size: 12)
                    Text(title).font(MacTokens.font(MacTokens.textXs))
                }
                .foregroundStyle(MacTokens.textMuted)
            }
            .buttonStyle(.korePlain)
            if open.wrappedValue { content() }
        }
    }
}
