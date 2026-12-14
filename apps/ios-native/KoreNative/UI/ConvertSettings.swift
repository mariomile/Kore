import SwiftUI

// Settings, Vault, Convert to Kore layout (components/settings/obsidian-import-section.tsx,
// obsidian-import-mapping.tsx): a read-only preview of converting an Obsidian
// vault to Kore's own layout (dailies, attachments, templates). Shown only for
// vaults with Obsidian settings. Converting writes a new copy of the vault in
// a folder the Mac app picks, so on the iPhone, as in Kore's iPhone app, the
// preview is here and the conversion says it is in the Mac app.

struct ConvertControls: View {
    @Environment(VaultStore.self) private var store
    @State private var source: ObsidianImport.Source?
    @State private var compat: VaultCompatReport?
    @State private var mapping = ObsidianImportMapping()
    @State private var running = false

    private var plan: ObsidianImport.Plan? {
        source.map { ObsidianImport.plan(mapping, paths: $0.notes + $0.attachments) }
    }

    private var summary: String {
        if running { return "Reading every note in the vault…" }
        guard let source else { return "Preview what converting this vault to Kore’s layout would change. The preview reads every note and writes nothing." }
        let notes = source.notes.count - (plan?.excluded.filter { VaultPath.isNote($0) }.count ?? 0)
        return "Preview of \(notes.formatted()) \(notes == 1 ? "note" : "notes"). Check which folder plays which role; the preview follows your changes. Nothing has been written."
    }

    var body: some View {
        KoreSection(label: "Convert to Kore layout", footer: summary) {
            KoreButtonRow(row: KoreRow(glyph: "Refresh", title: source == nil ? "Preview" : "Read again", trailingView: running ? AnyView(ProgressView()) : nil)) { run() }
                .disabled(running)
                .accessibilityIdentifier("convert-preview")
            if let source, let plan {
                mappingRows(source)
                report(plan)
                KoreRow(title: "Convert to a copy…", subtitle: "Converting is available in the Mac app.")
                    .padding(.horizontal, Tokens.rowPadding)
                    .opacity(0.5)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Mapping

    private func folderOptions(_ source: ObsidianImport.Source, current: String?, none: String) -> [(value: String?, title: String)] {
        // The vault's settings can name a folder that holds no file yet; keep it pickable.
        let folders = current.map { source.folders.contains($0) ? source.folders : [$0] + source.folders } ?? source.folders
        return [(nil, none)] + folders.map { ($0, $0.isEmpty ? "Vault root" : $0) }
    }

    @ViewBuilder private func mappingRows(_ source: ObsidianImport.Source) -> some View {
        KoreMenuRow(title: "Daily notes", options: folderOptions(source, current: mapping.daily?.folder, none: "No daily notes"), selection: Binding(
            get: { mapping.daily?.folder },
            set: { folder in mapping.daily = folder.map { ($0, mapping.daily?.format ?? DailyLayout.standardFormat) } }))
        if let daily = mapping.daily {
            HStack(spacing: KoreLayout.glyphGap) {
                Text("File name format").font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                TextField(DailyLayout.standardFormat, text: Binding(get: { daily.format }, set: { mapping.daily = (daily.folder, $0) }))
                    .multilineTextAlignment(.trailing)
                    .font(.system(.subheadline, design: .monospaced))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("convert-daily-format")
            }
            .frame(minHeight: KoreLayout.rowSingle)
            .padding(.horizontal, Tokens.rowPadding)
            if let problem = mapping.dailyProblem {
                Text(problem).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive))
                    .padding(.horizontal, Tokens.rowPadding)
                    .padding(.bottom, Tokens.space2)
            }
        }
        KoreMenuRow(title: "Attachments", options: folderOptions(source, current: mapping.attachments, none: "Leave in place"), selection: $mapping.attachments)
        KoreMenuRow(title: "Templates", options: folderOptions(source, current: mapping.templates, none: "Leave in place"), selection: $mapping.templates)
        ForEach(mapping.exclude, id: \.self) { folder in
            KoreButtonRow(row: KoreRow(glyph: "Close", title: folder, subtitle: "Left out, not copied. Tap to include it again.")) {
                mapping.exclude.removeAll { $0 == folder }
            }
        }
        let excludable = source.folders.filter { !mapping.exclude.contains($0) }
        KoreMenuRow(title: "Leave out", options: [(nil, "Add a folder…")] + excludable.map { ($0, $0) }, selection: Binding<String?>(
            get: { nil },
            set: { folder in if let folder { mapping.exclude = (mapping.exclude + [folder]).sorted() } }))
    }

    // MARK: Report

    @ViewBuilder private func report(_ plan: ObsidianImport.Plan) -> some View {
        let lines = ObsidianImport.lines(plan, mapping)
        let affected = affectedNotes(excluding: Set(plan.excluded))
        VStack(alignment: .leading, spacing: Tokens.space1) {
            ForEach(lines + (affected > 0 ? ["\(affected.formatted()) \(affected == 1 ? "note keeps" : "notes keep") plugin syntax Kore doesn’t render, as written (see Obsidian compatibility)."] : []), id: \.self) { line in
                Text(line)
            }
            if lines.isEmpty, affected == 0 { Text("Nothing to convert: this vault already follows Kore’s layout.") }
        }
        .font(.kore(.secondary))
        .foregroundStyle(Color(token: Tokens.text))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.rowPadding)
        .padding(.vertical, Tokens.space3)
        if !plan.conflicts.isEmpty {
            KoreLinkRow(row: KoreRow(title: "\(plan.conflicts.count.formatted()) \(plan.conflicts.count == 1 ? "file stays" : "files stay") in place", subtitle: "The destination is taken.", accessory: .valueChevron("\(plan.conflicts.count)"))) {
                ConflictListPage(conflicts: plan.conflicts)
            }
        }
    }

    private func affectedNotes(excluding excluded: Set<String>) -> Int {
        guard let compat else { return 0 }
        return Set(compat.groups.flatMap(\.notes).map(\.path)).subtracting(excluded).count
    }

    private func run() {
        guard !running else { return }
        running = true
        let vault = store.vault
        Task {
            let read = await Task.detached(priority: .userInitiated) { () -> (ObsidianImport.Source, VaultCompatReport) in
                let source = ObsidianImport.readSource(of: vault)
                return (source, vault.compatReport(of: source.notes))
            }.value
            source = read.0
            compat = read.1
            mapping = ObsidianImportMapping.read(from: vault)
            running = false
        }
    }
}

private struct ConflictListPage: View {
    let conflicts: [ObsidianImport.Conflict]

    var body: some View {
        KorePage(intro: "These files stay where they are: another file already holds the destination.") {
            KoreSection {
                ForEach(conflicts, id: \.move.from) { conflict in
                    KoreRow(title: conflict.move.from, subtitle: "\(conflict.move.to), \(conflict.reason == .occupied ? "a file that stays holds it" : "an earlier move claimed it")")
                        .padding(.horizontal, Tokens.rowPadding)
                }
            }
        }
        .koreCollectionTitle("Files that stay")
    }
}
