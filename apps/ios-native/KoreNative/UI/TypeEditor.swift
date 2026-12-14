import SwiftUI

/// A type's settings, as Tauri's TagConfigSheet on the phone: Cancel, the
/// type's name, Save. The properties list (drag to reorder, tap to edit, Add
/// property), and per property its name, kind, options, and the kind's own
/// settings. Nothing is written until Save; leaving with edits asks first.
struct TypeEditorSheet: View {
    let type: NoteType
    let saved: () -> Void
    /// Save and show notes: open the type's notes once it is saved.
    var showNotes: () -> Void = {}
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TypeDefinition
    @State private var original: TypeDefinition
    @State private var path: [UUID] = []
    @State private var confirmDiscard = false
    @State private var failed = false
    @State private var pickingIcon = false
    /// The Advanced disclosure: open by default only when the type builds on something.
    @State private var advanced: Bool?
    /// The typed tags this one may build on (not itself, not one that builds on it).
    @State private var candidates: [String] = []
    /// Renamed keys some notes still hold: the save asks whether to move them.
    @State private var pendingMoves: [KeyMove]?
    /// "Save and show notes" was the save that asked.
    @State private var showAfterSave = false

    init(type: NoteType, definition: TypeDefinition, saved: @escaping () -> Void, showNotes: @escaping () -> Void = {}) {
        self.type = type
        self.saved = saved
        self.showNotes = showNotes
        _draft = State(initialValue: definition)
        _original = State(initialValue: definition)
    }

    private var dirty: Bool { draft != original }
    private var canSave: Bool { draft.isValid && (dirty || draft.needsConversion || draft.isNew) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if draft.needsConversion {
                    Section {
                        Text("A note already exists at \(draft.path). Saving turns it into this type's definition.")
                            .font(.inter(14)).foregroundStyle(Color(token: Tokens.textMuted))
                            .listRowBackground(Color(token: Tokens.surface))
                            .listRowSeparator(.hidden)
                    }
                }
                Section {
                    Button { pickingIcon = true } label: {
                        HStack(spacing: Tokens.space3) {
                            Text("Icon").font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                            Spacer(minLength: 0)
                            iconGlyph
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("type-icon")
                } header: { SectionTitle(text: "Tag") }

                Section {
                    ForEach(draft.properties) { property in
                        NavigationLink(value: property.id) { row(property) }
                            .listRowBackground(Color(token: Tokens.surface))
                            .listRowSeparator(.hidden)
                            .accessibilityIdentifier("type-property-\(property.key)")
                    }
                    .onMove { draft.properties.move(fromOffsets: $0, toOffset: $1) }
                    Button(action: addProperty) {
                        Label { Text("Add property").font(.inter(16, .medium)) } icon: { KoreIcon(name: "Plus", size: 20) }
                            .foregroundStyle(Color(token: Tokens.accent))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("type-add-property")
                } header: { SectionTitle(text: "Properties") } footer: {
                    if draft.properties.count > 1 {
                        Text("Hold a property to drag it into place.").font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                advancedSection
                Section {
                    Button(action: saveAndShow) {
                        HStack {
                            Text("Save and show #\(NoteType.fold(type.tag)) notes").font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                            Spacer(minLength: 0)
                            KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!draft.isValid)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("type-save-show")
                } header: { SectionTitle(text: "Notes") }
            }
            .koreList()
            .sheet(isPresented: $pickingIcon) { TypeIconPicker(current: draft.icon) { draft.icon = $0 } }
            .task {
                let key = NoteType.fold(type.tag)
                let others = store.types.map(\.key).filter { $0 != key }
                var builds: [String: [String]] = [:]
                for other in others { builds[other] = store.vault.typeDefinition(store.types.first { $0.key == other }?.tag ?? other).parents }
                candidates = TypeDefinition.parentCandidates(own: key, types: others, builds: builds)
            }
            .navigationTitle(type.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in
                if let index = draft.properties.firstIndex(where: { $0.id == id }) {
                    TypeFieldPage(property: $draft.properties[index], all: draft.properties, ownKey: type.key, types: store.types) {
                        path.removeAll()
                        draft.properties.remove(at: index)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { if dirty { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(draft.needsConversion ? "Convert" : "Save", action: save)
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                        .accessibilityIdentifier("type-save")
                }
            }
            .confirmationDialog("Discard edits?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .confirmationDialog("Move the stored values?", isPresented: Binding(get: { pendingMoves != nil }, set: { if !$0 { pendingMoves = nil } }), titleVisibility: .visible) {
                Button("Save and move values") { finish(pendingMoves ?? []) }
                Button("Save without moving") { finish([]) }
                Button("Back", role: .cancel) { pendingMoves = nil; showAfterSave = false }
            } message: {
                Text((pendingMoves ?? []).map { "\($0.from) \u{2192} \($0.to) (\($0.paths.count) \($0.paths.count == 1 ? "note" : "notes"))" }.joined(separator: " \u{00B7} ")
                    + ". Move the stored values to the new name, or keep them under the old one?")
            }
            .alert("Couldn't save the \(type.name) type", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Its note at \(draft.path) has frontmatter Kore can't read. Fix it there, then try again.")
            }
        }
        .interactiveDismissDisabled(dirty)
        .presentationDetents([.large])
        .accessibilityIdentifier("type-editor")
    }

    /// The icon now: a symbol, an emoji, or the `#` while there is none.
    @ViewBuilder private var iconGlyph: some View {
        if let icon = draft.icon, icon.hasPrefix("icon:") {
            KoreIcon(name: "Sym-" + icon.dropFirst(5), size: 22).foregroundStyle(Color(token: Tokens.textSecondary))
        } else if let icon = draft.icon {
            Text(icon).font(.system(size: 22))
        } else {
            KoreIcon(name: "Hash", size: 22).foregroundStyle(Color(token: Tokens.textMuted))
        }
    }

    /// "Builds on" (`extends:`): the tags whose properties this one inherits.
    /// Nothing when there is no parent and none to pick, as on Tauri.
    @ViewBuilder private var advancedSection: some View {
        let addable = candidates.filter { !draft.parents.contains($0) }
        if !draft.parents.isEmpty || !addable.isEmpty {
            let expanded = advanced ?? !draft.parents.isEmpty
            Section {
                Button { withAnimation(.snappy) { advanced = !expanded } } label: {
                    Text(expanded ? "Hide advanced" : "Advanced")
                        .font(.inter(14, .medium)).foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                if expanded {
                    ForEach(draft.parents, id: \.self) { parent in
                        HStack(spacing: Tokens.space3) {
                            Text("#\(parent)").font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                            Spacer(minLength: 0)
                            Button { draft.parents.removeAll { $0 == parent } } label: {
                                KoreIcon(name: "Close", size: 16).foregroundStyle(Color(token: Tokens.textMuted)).frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Stop building on #\(parent)")
                        }
                        .frame(minHeight: 44)
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                    }
                    if !addable.isEmpty {
                        Menu {
                            ForEach(addable, id: \.self) { candidate in
                                Button("#\(candidate)") { draft.parents.append(candidate) }
                            }
                        } label: {
                            Label { Text(draft.parents.isEmpty ? "Pick a tag…" : "Add…").font(.inter(16, .medium)) } icon: { KoreIcon(name: "Plus", size: 20) }
                                .foregroundStyle(Color(token: Tokens.accent))
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("type-builds-on")
                    }
                }
            } header: { SectionTitle(text: "Builds on") } footer: {
                if expanded, !draft.parents.isEmpty {
                    Text("Notes tagged #\(NoteType.fold(type.tag)) also get the properties of \(draft.parents.map { "#" + $0 }.joined(separator: ", ")), and they show in \(draft.parents.count == 1 ? "its" : "their") view.")
                        .font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
        }
    }

    private func row(_ property: TypeProperty) -> some View {
        let problem = TypeDefinition.problem(property, among: draft.properties)
        return HStack(spacing: Tokens.space3) {
            KoreIcon(name: TypeKinds.icon(property.type), size: 20)
                .foregroundStyle(Color(token: Tokens.textMuted))
            Text(property.name.isEmpty ? "Untitled" : property.name)
                .font(.inter(16, .medium))
                .foregroundStyle(Color(token: property.name.isEmpty ? Tokens.textMuted : Tokens.text))
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(problem ?? TypeKinds.label(property.type))
                .font(.inter(14))
                .foregroundStyle(Color(token: problem == nil ? Tokens.textMuted : Tokens.destructive))
        }
        .frame(minHeight: 44)
    }

    private func addProperty() {
        let property = TypeProperty(name: "", key: "", type: "text")
        draft.properties.append(property)
        Haptics.selection()
        path.append(property.id)
    }

    private func save() {
        showAfterSave = false
        _ = write()
    }

    /// Saves, or first asks what to do with values under renamed keys
    /// (Tauri's planPropertyRenames): false when it did not save now.
    @discardableResult private func write() -> Bool {
        let renames = draft.properties.compactMap { p in p.storedKey.flatMap { $0 != p.key ? (from: $0, to: p.key) : nil } }
        let moves = store.vault.keyMoves(renames, among: store.notes.map(\.path))
        guard moves.isEmpty else {
            pendingMoves = moves
            return false
        }
        return perform([])
    }

    /// The answer to the move question.
    private func finish(_ moves: [KeyMove]) {
        pendingMoves = nil
        if perform(moves), showAfterSave { showNotes() }
        showAfterSave = false
    }

    /// Writes the definition, moves the chosen values to their new keys, then
    /// carries renamed options onto the type's notes, as Tauri's performSave;
    /// closes the sheet. False when it could not.
    private func perform(_ moves: [KeyMove]) -> Bool {
        let vault = store.vault
        do {
            try vault.save(draft)
            store.noteChangedOnDisk(draft.path)
            var written = try vault.moveValues(moves)
            let options = draft.properties.map { p in OptionRenames(key: p.key, renames: p.optionRenames.map { OptionRename(from: $0.from, to: $0.to) }) }
                .filter { !$0.renames.isEmpty }
            written += try vault.renameOptions(options, ofType: type.tag, among: store.notes.map(\.path))
            for path in Set(written) { store.noteChangedOnDisk(path) }
            Haptics.notify(.success)
            saved()
            dismiss()
            return true
        } catch {
            Haptics.notify(.error)
            failed = true
            return false
        }
    }

    /// "Save and show notes": saves when there is something to save, then
    /// opens the type's notes.
    private func saveAndShow() {
        if dirty || draft.needsConversion || draft.isNew {
            showAfterSave = true
            guard write() else { return }
            showAfterSave = false
        } else {
            dismiss()
        }
        showNotes()
    }
}

/// One property: its name (the key follows it until set by hand), its kind,
/// and that kind's settings.
struct TypeFieldPage: View {
    @Binding var property: TypeProperty
    let all: [TypeProperty]
    /// The type being edited: a reverse points back at it.
    let ownKey: String
    let types: [NoteType]
    let delete: () -> Void
    @State private var moreKinds = false
    @State private var keyByHand = false
    @State private var newOption = ""
    @FocusState private var nameFocused: Bool

    private let grid = [GridItem(.flexible(), spacing: Tokens.space2), GridItem(.flexible(), spacing: Tokens.space2), GridItem(.flexible(), spacing: Tokens.space2)]

    var body: some View {
        List {
            Section {
                TextField("Name", text: $property.name)
                    .font(.inter(16))
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .frame(minHeight: 44)
                    .onChange(of: property.name) { _, name in
                        if !keyByHand { property.key = NoteField.key(for: name) }
                    }
                    .accessibilityIdentifier("type-field-name")
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
            } header: { SectionTitle(text: "Name") }

            if property.hasOptions { optionsSection }

            Section {
                LazyVGrid(columns: grid, spacing: Tokens.space2) {
                    ForEach(TypeKinds.quick + (moreKinds || TypeKinds.more.contains(property.type) ? TypeKinds.more : []), id: \.self) { kind in
                        kindTile(kind)
                    }
                }
                .padding(.vertical, Tokens.space1)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                if !moreKinds, !TypeKinds.more.contains(property.type) {
                    Button { withAnimation(.snappy) { moreKinds = true } } label: {
                        Text("More types").font(.inter(15, .medium)).foregroundStyle(Color(token: Tokens.accent))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                }
            } header: { SectionTitle(text: "Type") }

            settingsSection

            Section {
                TextField("Key", text: Binding(get: { property.key }, set: { keyByHand = true; property.key = $0 }))
                    .font(.inter(15).monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("type-field-key")
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
            } header: { SectionTitle(text: "Key") } footer: {
                if let problem = TypeDefinition.problem(property, among: all) {
                    Text(problem).font(.inter(12)).foregroundStyle(Color(token: Tokens.destructive))
                } else if let stored = property.storedKey, stored != property.key {
                    Text("Notes keep their values under \(stored) until you move them.").font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }

            Section {
                Button(role: .destructive, action: delete) {
                    Label { Text("Delete field").font(.inter(16, .medium)) } icon: { KoreIcon(name: "Trash", size: 20) }
                        .foregroundStyle(Color(token: Tokens.destructive))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("type-field-delete")
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
            } footer: {
                if property.storedKey != nil {
                    Text("Notes keep the values they have; the type stops showing them.").font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
        }
        .koreList()
        .navigationTitle(property.name.isEmpty ? "New property" : property.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            keyByHand = property.storedKey != nil || (!property.key.isEmpty && property.key != NoteField.key(for: property.name))
            if property.name.isEmpty { nameFocused = true }
        }
    }

    private func kindTile(_ kind: String) -> some View {
        let on = property.type == kind
        return Button {
            Haptics.selection()
            property.type = kind
        } label: {
            VStack(spacing: Tokens.space1) {
                KoreIcon(name: TypeKinds.icon(kind), size: 20)
                Text(TypeKinds.label(kind)).font(.inter(12, .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(token: on ? Tokens.accent : Tokens.text))
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(token: on ? Tokens.accentSoft : Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TypeKinds.label(kind))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("type-kind-\(kind)")
    }

    private var optionsSection: some View {
        Section {
            ForEach(property.options.indices, id: \.self) { i in
                HStack {
                    TextField("Option", text: Binding(get: { property.options[safe: i] ?? "" }, set: { property.renameOption(at: i, to: $0) }))
                        .font(.inter(16))
                    Button {
                        property.removeOption(at: i)
                    } label: {
                        KoreIcon(name: "Close", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                            .frame(width: 44, height: 44).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove option")
                }
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
            }
            .onMove { property.moveOptions(fromOffsets: $0, toOffset: $1) }
            TextField("Add an option", text: $newOption)
                .font(.inter(16))
                .submitLabel(.done)
                .frame(minHeight: 44)
                .onSubmit {
                    let option = newOption.trimmingCharacters(in: .whitespaces)
                    if !option.isEmpty, !property.options.contains(option) { property.addOption(option) }
                    newOption = ""
                }
                .accessibilityIdentifier("type-add-option")
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
        } header: { SectionTitle(text: "Options") }
    }

    @ViewBuilder private var settingsSection: some View {
        if property.hasTarget {
            Section {
                typeChoiceLink(title: "Target", key: $property.target, anyNote: true)
            } header: { SectionTitle(text: "Links to") }
        } else if property.type == "reverse" {
            Section {
                typeChoiceLink(title: "Of", key: $property.reverseTag, anyNote: false)
                let via = viaChoices
                if !via.isEmpty {
                    menuRow("Via", value: property.reverseProperty.isEmpty ? "Pick a property" : property.reverseProperty, choices: via) { property.reverseProperty = $0 }
                } else {
                    textRow("Via", text: $property.reverseProperty, prompt: "Its property key")
                }
            } header: { SectionTitle(text: "Notes that link here") }
        } else if property.type == "rollup" {
            Section {
                let relations = all.filter(\.hasTarget).map(\.key).filter { !$0.isEmpty }
                menuRow("Relation", value: property.rollupRelation.isEmpty ? "Pick a relation" : property.rollupRelation, choices: relations) { property.rollupRelation = $0 }
                textRow("Property", text: $property.rollupProperty, prompt: "A property there")
                menuRow("Aggregation", value: property.rollupAggregation.capitalized, choices: TypeKinds.aggregations) { property.rollupAggregation = $0 }
            } header: { SectionTitle(text: "Rollup") }
        } else if property.type == "formula" {
            Section {
                TextField("prop(\"price\") * 1.22", text: $property.formula, axis: .vertical)
                    .font(.inter(15).monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
            } header: { SectionTitle(text: "Expression") }
        }
    }

    /// The relation properties on the reverse's type that point at this one.
    private var viaChoices: [String] {
        guard let of = types.first(where: { $0.key == property.reverseTag }) else { return [] }
        return of.properties.filter { p in
            let target = NoteType.fold(p.target ?? "")
            return ["relation", "relations", "person"].contains(p.type) && (target.isEmpty || target == ownKey)
        }.map(\.key)
    }

    private func typeChoiceLink(title: String, key: Binding<String>, anyNote: Bool) -> some View {
        let choices = TypeChoice.targets(types, current: key.wrappedValue, anyNote: anyNote)
        let current = choices.first { $0.key == key.wrappedValue }
        return NavigationLink {
            TypeChoiceList(title: title, choices: choices, selected: key)
        } label: {
            HStack {
                Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                Spacer(minLength: Tokens.space2)
                if let current { TypeChoiceLabel(choice: current, muted: true) } else {
                    Text("Pick a type").font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("type-field-\(title.lowercased())")
        .listRowBackground(Color(token: Tokens.surface))
        .listRowSeparator(.hidden)
    }

    private func menuRow(_ title: String, value: String, choices: [String], pick: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(choices, id: \.self) { choice in Button(choice) { pick(choice) } }
        } label: {
            HStack {
                Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                Spacer(minLength: Tokens.space2)
                Text(value).font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
                KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .listRowBackground(Color(token: Tokens.surface))
        .listRowSeparator(.hidden)
    }

    private func textRow(_ title: String, text: Binding<String>, prompt: String) -> some View {
        HStack {
            Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
            TextField(prompt, text: text)
                .font(.inter(15))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .frame(minHeight: 44)
        .listRowBackground(Color(token: Tokens.surface))
        .listRowSeparator(.hidden)
    }
}

/// A type as Target and Of list it: its icon and display name, no "#".
struct TypeChoiceLabel: View {
    let choice: TypeChoice
    var muted = false

    var body: some View {
        HStack(spacing: Tokens.space2) {
            if let icon = choice.icon, icon.hasPrefix("icon:") {
                Image("Sym-" + icon.dropFirst(5)).renderingMode(.template).resizable().frame(width: 18, height: 18)
            } else if let icon = choice.icon, !icon.isEmpty {
                Text(icon).font(.system(size: 16))
            } else if choice.key.isEmpty {
                KoreIcon(name: "Note", size: 18)
            }
            Text(choice.name).font(.inter(muted ? 15 : 16, muted ? .regular : .medium))
        }
        .foregroundStyle(Color(token: muted ? Tokens.textMuted : Tokens.text))
    }
}

/// The type list for Target and Of: "Any note" first (Target only), then
/// the vault's types by name, a stored key that is no longer a type last.
struct TypeChoiceList: View {
    let title: String
    let choices: [TypeChoice]
    @Binding var selected: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(choices) { choice in
                Button {
                    Haptics.selection()
                    selected = choice.key
                    dismiss()
                } label: {
                    HStack {
                        TypeChoiceLabel(choice: choice)
                        Spacer(minLength: 0)
                        if choice.key == selected { KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.accent)) }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("type-choice-\(choice.key.isEmpty ? "any" : choice.key)")
                .listRowBackground(Color(token: choice.key == selected ? Tokens.accentSoft : Tokens.surface))
                .listRowSeparator(.hidden)
            }
        }
        .koreList()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
