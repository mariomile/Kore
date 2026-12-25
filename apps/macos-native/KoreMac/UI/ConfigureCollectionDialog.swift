import SwiftUI

/// Configure view (notes/collection-definition-dialog.tsx): what a reusable
/// collection takes in, and what a note made in it starts with. Every view
/// that names the collection follows.
struct ConfigureCollectionDialog: View {
    /// The note that defines the collection.
    let note: NoteSummary
    @Environment(VaultStore.self) private var store
    @Environment(\.koreDismiss) private var dismiss
    @State private var rules = CollectionDefinition()
    @State private var loaded = false
    @State private var tags: [String] = []
    @State private var query = ""
    @State private var picksTarget = false
    @State private var error: String?

    private static let none = ""
    private static let listHeight: CGFloat = 144

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text("Configure view").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Text("Reuse one selection of original notes. Types are alternatives; a relation, when set, must also match.")
                    .font(MacTokens.control).foregroundStyle(MacTokens.textMuted).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: MacTokens.space5) {
                    section("Name") { Text(note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.text) }
                    section("Source types", "Match a note of any selected type.") { sources }
                    section("Relation", "Optionally require a relation to one note.") { relation }
                    section("Manual notes", "Include individual notes even when they do not match the sources.") { manual }
                    section("Creation defaults", "Use these values when creating a note here.") { defaults }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 440)
            if let error {
                Text(error).font(MacTokens.meta).foregroundStyle(MacTokens.destructive).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel") { dismiss() }
                SettingsButton(title: "Save", kind: .primary, action: save)
                    .disabled(!loaded || rules.relation?.target.isEmpty == true)
                    .accessibilityIdentifier("collection.save")
            }
        }
        .dialogCard(width: 480)
        .task { await load() }
    }

    private func section(_ title: String, _ words: String? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
                if let words { Text(words).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted) }
            }
            content()
        }
    }

    // MARK: Sources

    private var sources: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 0) {
                ForEach(tags, id: \.self) { tag in
                    CheckRow(title: "#" + tag, on: rules.tags.contains { Self.same($0, tag) }) {
                        if rules.tags.contains(where: { Self.same($0, tag) }) { rules.tags.removeAll { Self.same($0, tag) } } else { rules.tags.append(tag) }
                    }
                }
            }
        }
        .frame(maxHeight: Self.listHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private static func same(_ a: String, _ b: String) -> Bool { NoteType.fold(a) == NoteType.fold(b) }

    /// The fields that link notes, of the picked types or of every type.
    private var relations: [SchemaProperty] {
        let types = rules.tags.isEmpty ? store.types : rules.tags.compactMap { store.type(NoteType.fold($0)) }
        var keys = Set<String>()
        return types.flatMap(\.properties).filter { ["relation", "relations"].contains($0.type) && keys.insert($0.key).inserted }
    }

    private var relation: some View {
        let fields = relations, key = rules.relation?.key ?? Self.none
        // A field no type declares any more still reads, and can be dropped.
        let own = key.isEmpty || fields.contains { $0.key == key } ? [] : [(key, key)]
        let target = rules.relation.map(\.target) ?? "", found = target.isEmpty ? nil : store.collectionNote(target)
        return VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                SettingsMenu(selection: Binding(get: { key }, set: { next in
                    if next != key { rules.relation = next.isEmpty ? nil : .init(key: next, target: "") }
                }), options: [(Self.none, "No relation")] + fields.map { ($0.key, $0.name) } + own, inForm: true)
                    .accessibilityLabel("Relation property")
                if rules.relation != nil {
                    Button { picksTarget = true } label: { SettingsMenuLabel(text: found?.displayTitle ?? "Choose note", inForm: true) {} }
                        .buttonStyle(.korePlain)
                        .accessibilityLabel("Relation target")
                        .popover(isPresented: $picksTarget, arrowEdge: .bottom) {
                            ChoicePicker(prompt: "Search notes…", empty: "No notes found", rows: { words in
                                PickerChoice.notes(words, type: fields.first { $0.key == key }?.target, links: [], many: false, store: store) { links in
                                    if let picked = links.first.flatMap({ store.collectionNote($0) }) { rules.relation?.target = store.collectionReference(to: picked.path) }
                                }
                            }, close: { picksTarget = false })
                                .cardKeys { picksTarget = false }
                        }
                }
            }
            if !target.isEmpty, found == nil { unavailable(target) { rules.relation = nil } }
        }
    }

    // MARK: Notes by hand

    private var manual: some View {
        let words = query.trimmingCharacters(in: .whitespaces)
        let held = Set(rules.include.compactMap { store.collectionNote($0)?.path })
        let listed = store.notes.filter { $0.path != note.path && (words.isEmpty || $0.matches(words)) }
        return VStack(alignment: .leading, spacing: MacTokens.space2) {
            FilterField(text: $query, placeholder: "Search notes…", width: nil)
                .accessibilityIdentifier("collection.search")
            ForEach(rules.include.filter { store.collectionNote($0) == nil }, id: \.self) { reference in
                unavailable(reference) { rules.include.removeAll { $0 == reference } }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(listed) { note in
                        CheckRow(title: note.displayTitle, on: held.contains(note.path)) {
                            if held.contains(note.path) {
                                rules.include.removeAll { store.collectionNote($0)?.path == note.path }
                            } else {
                                rules.include.append(store.collectionReference(to: note.path))
                            }
                        }
                    }
                }
            }
            .frame(height: Self.listHeight)
        }
    }

    private func unavailable(_ reference: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: MacTokens.space2) {
            Text("Unavailable: \(reference)").font(MacTokens.control).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
            Button(action: remove) { KoreIcon(name: "Trash", size: 14).foregroundStyle(MacTokens.textMuted).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Remove unavailable reference \(reference)")
        }
        .padding(.leading, MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
    }

    // MARK: Creation defaults

    private var defaults: some View {
        let type = rules.createTag.flatMap { store.type(NoteType.fold($0)) }
        return VStack(alignment: .leading, spacing: MacTokens.space2) {
            SettingsMenu(selection: Binding(get: { rules.createTag ?? Self.none }, set: { rules.createTag = $0.isEmpty ? nil : $0 }),
                         options: [(Self.none, "No default type")] + tags.map { ($0, "#" + $0) }, inForm: true)
                .accessibilityLabel("Default type")
            ForEach((type?.properties ?? []).filter { !PropertyLine.readOnly.contains($0.type) }, id: \.key) { property in
                HStack(alignment: .top, spacing: MacTokens.space2) {
                    Text(property.name).font(MacTokens.row).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                        .frame(width: 112, height: PropertyRowMetrics.height, alignment: .leading)
                    PropertyValue(line: PropertyLine(key: property.key, name: property.name, type: property.type, value: rules.createValues[property.key],
                                                     owner: type?.key, options: property.options, colors: property.shownColors, target: property.target),
                                  keyboard: .resting) { rules.createValues[property.key] = $0 }
                        .frame(maxWidth: .infinity, minHeight: PropertyRowMetrics.height, alignment: .leading)
                }
                .font(MacTokens.row)
            }
        }
    }

    // MARK: Reading and saving

    private func load() async {
        guard !loaded else { return }
        guard let text = try? store.vault.read(note.path), let read = CollectionDefinition.parse(text) else {
            error = VaultStore.CollectionError.unreadable.localizedDescription
            return
        }
        rules = read
        loaded = true
        let vault = store.vault
        let used = await Task.detached { vault.tags().map(\.tag) }.value
        var keys = Set<String>()
        // The definition's own spelling first, so its picks keep it.
        tags = (read.tags + [read.createTag].compactMap { $0 } + store.types.map(\.tag) + used).filter { keys.insert(NoteType.fold($0)).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func save() {
        let included = Set(rules.include.compactMap { store.collectionNote($0)?.path })
        do {
            try store.changeCollection(note) { latest in
                // What was taken out from a row meanwhile stays out.
                let out = latest.exclude.filter { store.collectionNote($0).map { !included.contains($0.path) } ?? true }
                latest = rules
                latest.exclude = out
            }
            dismiss()
        } catch {
            self.error = "Couldn’t save the view. \(error.localizedDescription)"
        }
    }
}

/// A choice among many: a check, then its name.
private struct CheckRow: View {
    let title: String
    let on: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: on ? "CheckCircle" : "Circle", size: 16).foregroundStyle(on ? MacTokens.accent : MacTokens.textMuted)
                Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(minHeight: MacTokens.rowSingle)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
