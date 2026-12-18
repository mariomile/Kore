import SwiftUI

/// Which type the editor sheet is open on. A new type has no tag until it is
/// named, so the sheet asks for the name first (Tauri's New type).
struct EditingType: Identifiable, Equatable {
    /// The tag; empty for a type still to be named.
    var tag: String
    var id: String { tag.isEmpty ? "new" : tag }
    static let new = EditingType(tag: "")
}

/// A type's settings on Mac (Tauri's TagConfigDialog): its name and icon, then
/// its properties, each a row with its name, its kind and, for a choice, its
/// options and for a relation the type it points at. Nothing is written until
/// Save; the shared TypeDefinition writes only the keys it manages.
struct MacTypeEditor: View {
    let editing: EditingType
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @State private var name = ""
    @State private var draft = TypeDefinition(tag: "", properties: [], isNew: true)
    @State private var original = TypeDefinition(tag: "", properties: [], isNew: true)
    @State private var pickingIcon = false
    @State private var failure: String?
    @State private var loaded = false
    /// Renamed keys some notes still hold: Save asks whether to move them.
    @State private var pendingMoves: [KeyMove]?

    private var isNew: Bool { editing.tag.isEmpty }
    private var folded: String { NoteType.fold(isNew ? name.trimmingCharacters(in: .whitespaces) : editing.tag) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: MacTokens.space5) {
                    identity
                    buildsOn
                    properties
                }
                .padding(.horizontal, MacTokens.space5)
                .padding(.bottom, MacTokens.space5)
            }
            footer
        }
        .frame(width: 560, height: 600)
        .background(MacTokens.surface)
        .onAppear(perform: load)
        .confirmationDialog("Move the stored values?", isPresented: Binding(get: { pendingMoves != nil }, set: { if !$0 { pendingMoves = nil } }), titleVisibility: .visible) {
            Button("Save and move values") { let moves = pendingMoves ?? []; pendingMoves = nil; perform(moves) }
            Button("Save without moving") { pendingMoves = nil; perform([]) }
            Button("Back", role: .cancel) { pendingMoves = nil }
        } message: {
            Text((pendingMoves ?? []).map { "\($0.from) \u{2192} \($0.to) (\($0.paths.count) \($0.paths.count == 1 ? "note" : "notes"))" }.joined(separator: " \u{00B7} ")
                + ". Move the stored values to the new name, or keep them under the old one?")
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack {
            Text(isNew ? "New type" : "Edit type").font(MacTokens.headline).foregroundStyle(MacTokens.text)
            Spacer()
            if !isNew {
                Button("Rename…") {
                    let tag = editing.tag
                    dismiss()
                    DispatchQueue.main.async { session.renamingTag = RenamingTag(tag: tag) }
                }
                .buttonStyle(.korePlain).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                .padding(.trailing, MacTokens.space2)
            }
            Button { dismiss() } label: {
                KoreIcon(name: "Close", size: 16).foregroundStyle(MacTokens.textMuted)
                    .frame(width: 28, height: 28).background(Circle().fill(MacTokens.surfaceHover))
            }
            .buttonStyle(.korePlain)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, MacTokens.space5)
        .padding(.top, MacTokens.space5)
        .padding(.bottom, MacTokens.space4)
    }

    private var identity: some View {
        HStack(spacing: MacTokens.space3) {
            Button { pickingIcon = true } label: {
                Group {
                    if let icon = draft.icon, icon.hasPrefix("icon:") {
                        KoreIcon(name: "Sym-" + icon.dropFirst(5), size: 20).foregroundStyle(MacTokens.textSecondary)
                    } else if let icon = draft.icon {
                        Text(icon).font(.system(size: 22))
                    } else {
                        KoreIcon(name: "Layers", size: 20).foregroundStyle(MacTokens.textMuted)
                    }
                }
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .iconHelp("Icon")
            .popover(isPresented: $pickingIcon) {
                NoteIconPicker(current: draft.icon) { draft.icon = $0; pickingIcon = false }
            }
            if isNew {
                TextField("", text: $name, prompt: Text("Type name, like Project or Book").foregroundStyle(MacTokens.textMuted))
                    .textFieldStyle(.plain)
                    .font(MacTokens.font(MacTokens.textLg, .semibold))
                    .foregroundStyle(MacTokens.text)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName).font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                    Text("#\(folded)").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// `extends:` (tag-config-dialog's Builds on): the fields of the types
    /// this one builds on come with it.
    private var buildsOn: some View {
        let others = store.types.filter { $0.key != folded }
        return HStack(spacing: MacTokens.space2) {
            Text("Builds on").font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
            ForEach(draft.parents, id: \.self) { parent in
                HStack(spacing: 4) {
                    Text(others.first { $0.key == parent }?.name ?? parent).font(MacTokens.meta).foregroundStyle(MacTokens.text)
                    Button { draft.parents.removeAll { $0 == parent } } label: {
                        KoreIcon(name: "Close", size: 10).foregroundStyle(MacTokens.textMuted)
                    }
                    .buttonStyle(.korePlain)
                }
                .padding(.horizontal, MacTokens.space2).frame(height: 22)
                .background(Capsule().fill(MacTokens.surfaceHover))
            }
            Menu {
                ForEach(others.filter { !draft.parents.contains($0.key) }) { type in
                    Button(type.name) { draft.parents.append(type.key) }
                }
            } label: {
                HStack(spacing: 4) {
                    KoreIcon(name: "Plus", size: 10)
                    Text(draft.parents.isEmpty ? "Another type" : "Add").font(MacTokens.meta)
                }
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, MacTokens.space2).frame(height: 22)
                .background(Capsule().fill(MacTokens.surfaceHover))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(others.filter { !draft.parents.contains($0.key) }.isEmpty)
            Spacer(minLength: 0)
        }
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack {
                Text("Properties").font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                Text("\(draft.properties.count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
                Spacer()
            }
            VStack(spacing: MacTokens.space1) {
                if draft.properties.isEmpty {
                    Text("Properties are the fields every note of this type gets: a status, a date, an owner.")
                        .font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(MacTokens.space3)
                }
                ForEach($draft.properties) { $property in
                    PropertyRow(property: $property, problem: TypeDefinition.problem(property, among: draft.properties),
                                types: store.types, own: folded, siblings: draft.properties,
                                move: { move(property.id, by: $0) },
                                remove: { draft.properties.removeAll { $0.id == property.id } })
                }
                Button(action: addProperty) {
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: "Plus", size: 14)
                        Text("Add property").font(MacTokens.row)
                    }
                    .foregroundStyle(MacTokens.accent)
                    .frame(maxWidth: .infinity, minHeight: MacTokens.rowSingle + 4, alignment: .leading)
                    .padding(.horizontal, MacTokens.space3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
            }
            .padding(MacTokens.space1)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
        }
    }

    private var footer: some View {
        HStack(spacing: MacTokens.space2) {
            if let failure {
                Text(failure).font(MacTokens.row).foregroundStyle(MacTokens.destructive).lineLimit(2)
            } else if draft.needsConversion {
                Text("A note already lives at \(draft.path). Saving turns it into this type's definition.")
                    .font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(2)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .buttonStyle(.korePlain)
                .font(MacTokens.control)
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, MacTokens.space4)
                .frame(height: 32)
                .background(Capsule().fill(MacTokens.surfaceHover))
            Button(isNew ? "Create type" : "Save", action: save)
                .buttonStyle(.korePlain)
                .font(MacTokens.control)
                .foregroundStyle(MacTokens.textOnAccent)
                .padding(.horizontal, MacTokens.space4)
                .frame(height: 32)
                .background(Capsule().fill(MacTokens.accentFill))
                .opacity(canSave ? 1 : 0.4)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, MacTokens.space5)
        .padding(.vertical, MacTokens.space4)
    }

    // MARK: State

    private var displayName: String {
        store.types.first { $0.key == folded }?.name ?? (folded.split(separator: "/").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? folded)
    }

    private var canSave: Bool {
        guard !folded.isEmpty, draft.isValid else { return false }
        if isNew { return !store.types.contains { $0.key == folded } }
        return draft != original || draft.needsConversion
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard !isNew else { return }
        let definition = store.vault.typeDefinition(editing.tag)
        draft = definition
        original = definition
    }

    private func addProperty() {
        draft.properties.append(TypeProperty(name: "", key: "", type: "text"))
    }

    private func move(_ id: UUID, by step: Int) {
        guard let from = draft.properties.firstIndex(where: { $0.id == id }) else { return }
        let to = from + step
        guard draft.properties.indices.contains(to) else { return }
        draft.properties.swapAt(from, to)
    }

    /// Saves, or first asks what to do with values under renamed keys
    /// (Tauri's planPropertyRenames).
    private func save() {
        guard canSave else { return }
        let renames = draft.properties.compactMap { p in p.storedKey.flatMap { $0 != p.key ? (from: $0, to: p.key) : nil } }
        let moves = store.vault.keyMoves(renames, among: store.notes.map(\.path))
        guard moves.isEmpty else { pendingMoves = moves; return }
        perform([])
    }

    /// Writes the definition, moves the chosen values to their new keys, then
    /// carries renamed options onto the type's notes (Tauri's performSave).
    private func perform(_ moves: [KeyMove]) {
        var definition = draft
        if isNew {
            definition.tag = folded
            if store.vault.typeDefinition(folded).needsConversion { definition.needsConversion = true }
        }
        do {
            let vault = store.vault
            try vault.save(definition)
            store.noteChangedOnDisk(definition.path)
            var written = try vault.moveValues(moves)
            let options = definition.properties.map { p in OptionRenames(key: p.key, renames: p.optionRenames.map { OptionRename(from: $0.from, to: $0.to) }) }
                .filter { !$0.renames.isEmpty }
            written += try vault.renameOptions(options, ofType: definition.tag, among: store.notes.map(\.path))
            for path in Set(written) { store.noteChangedOnDisk(path) }
            Task { await store.reloadTypes() }
            dismiss()
            if isNew { session.go(.type(folded)) }
        } catch {
            failure = "The type's note has broken frontmatter: fix \(definition.path) first."
        }
    }
}

/// One property: name, kind, then its kind's settings on a second line.
private struct PropertyRow: View {
    @Binding var property: TypeProperty
    let problem: String?
    let types: [NoteType]
    let own: String
    /// The type's other properties (a rollup reads through one of its relations).
    var siblings: [TypeProperty] = []
    let move: (Int) -> Void
    let remove: () -> Void
    @State private var hovering = false
    @State private var newOption = ""
    /// The key follows the name until the property is saved under one.
    private var keyFollowsName: Bool { property.storedKey == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: TypeKinds.icon(property.type), size: 14).foregroundStyle(MacTokens.textMuted)
                TextField("", text: Binding(get: { property.name }, set: { name in
                    property.name = name
                    if keyFollowsName { property.key = NoteField.key(for: name) }
                }), prompt: Text("Property name").foregroundStyle(MacTokens.textMuted))
                    .textFieldStyle(.plain)
                    .font(MacTokens.row)
                    .foregroundStyle(MacTokens.text)
                if let problem, !property.name.isEmpty {
                    Text(problem).font(MacTokens.meta).foregroundStyle(MacTokens.destructive)
                }
                kindMenu
                HStack(spacing: 0) {
                    iconButton("ArrowUp", "Move up") { move(-1) }
                    iconButton("ArrowDown", "Move down") { move(1) }
                    iconButton("Trash", "Remove property", action: remove)
                }
                .opacity(hovering ? 1 : 0)
            }
            if property.hasOptions { options }
            if property.hasTarget { target }
            if property.type == "formula" { formula }
            if property.type == "rollup" { rollup }
            if property.type == "reverse" { reverse }
            if Self.defaultKinds.contains(property.type) { startsAs }
        }
        .padding(.horizontal, MacTokens.space3)
        .padding(.vertical, MacTokens.space2)
        .frame(minHeight: MacTokens.rowSingle + 4)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
        .onHover { hovering = $0 }
    }

    private var kindMenu: some View {
        Menu {
            ForEach(TypeKinds.quick, id: \.self) { kind in
                Button(TypeKinds.label(kind)) { property.type = kind }
            }
            Divider()
            ForEach(TypeKinds.more, id: \.self) { kind in
                Button(TypeKinds.label(kind)) { property.type = kind }
            }
        } label: {
            HStack(spacing: 4) {
                Text(TypeKinds.label(property.type)).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted)
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 24)
            .background(Capsule().fill(MacTokens.surfaceHover))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var options: some View {
        HStack(spacing: MacTokens.space1) {
            ForEach(Array(property.options.enumerated()), id: \.offset) { index, option in
                let color = OptionColor.of(option, colors: property.colors)
                HStack(spacing: 2) {
                    Menu {
                        ForEach(OptionColor.allCases, id: \.self) { pick in
                            Toggle(pick.rawValue.capitalized, isOn: Binding(get: { color == pick }, set: { _ in property.colors[option] = pick.rawValue }))
                        }
                        if property.colors[option] != nil {
                            Divider()
                            Button("Automatic") { property.colors[option] = nil }
                        }
                        Divider()
                        Button("Rename…") {
                            guard let next = FileActions.ask("Rename option", message: "Notes of this type that hold \u{201C}\(option)\u{201D} follow on Save.", initial: option, ok: "Rename")?
                                .trimmingCharacters(in: .whitespaces), !next.isEmpty, next != option else { return }
                            if let c = property.colors.removeValue(forKey: option) { property.colors[next] = c }
                            property.renameOption(at: index, to: next)
                        }
                    } label: {
                        Text(option).font(MacTokens.meta).foregroundStyle(MacTokens.optionInk(color))
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Color")
                    Button {
                        property.removeOption(at: index)
                        property.colors[option] = nil
                    } label: {
                        KoreIcon(name: "Close", size: 10).foregroundStyle(MacTokens.optionInk(color))
                    }
                    .buttonStyle(.korePlain)
                }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 22)
                .background(Capsule().fill(MacTokens.optionWash(color)))
            }
            TextField("", text: $newOption, prompt: Text("Add option").foregroundStyle(MacTokens.textMuted))
                .textFieldStyle(.plain)
                .font(MacTokens.meta)
                .frame(width: 100)
                .onSubmit {
                    let option = newOption.trimmingCharacters(in: .whitespaces)
                    if !option.isEmpty, !property.options.contains(option) { property.addOption(option) }
                    newOption = ""
                }
            Spacer(minLength: 0)
        }
        .padding(.leading, 22)
    }

    private var target: some View {
        let choices = TypeChoice.targets(types.filter { $0.key != own || property.type != "person" }, current: property.target, anyNote: true)
        return HStack(spacing: MacTokens.space2) {
            Text("Points at").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
            Menu {
                ForEach(choices) { choice in
                    Button(choice.name) { property.target = choice.key }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(choices.first { $0.key == NoteType.fold(property.target) }?.name ?? "Any note")
                        .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                    KoreIcon(name: "ChevronDown", size: 10).foregroundStyle(MacTokens.textMuted)
                }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 22)
                .background(Capsule().fill(MacTokens.surfaceHover))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.leading, 22)
    }

    // MARK: Kind settings

    /// Kinds a new note can start with a value of (tag-property-settings).
    static let defaultKinds: Set<String> = ["text", "number", "checkbox", "date", "select", "status", "url", "email", "phone", "rating"]

    private func line(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: MacTokens.space2) {
            Text(label).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).frame(width: 64, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
        .padding(.leading, 22)
    }

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundStyle(MacTokens.textMuted))
            .textFieldStyle(.plain).font(MacTokens.meta).foregroundStyle(MacTokens.text)
            .padding(.horizontal, MacTokens.space2).frame(height: 22)
            .background(Capsule().fill(MacTokens.surfaceHover))
    }

    private func pill<Content: View>(_ title: String, @ViewBuilder _ items: () -> Content) -> some View {
        Menu { items() } label: {
            HStack(spacing: 4) {
                Text(title).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                KoreIcon(name: "ChevronDown", size: 10).foregroundStyle(MacTokens.textMuted)
            }
            .padding(.horizontal, MacTokens.space2).frame(height: 22)
            .background(Capsule().fill(MacTokens.surfaceHover))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private var formula: some View {
        line("Formula") { field("prop(\"Price\") * 2", $property.formula) }
    }

    private var rollup: some View {
        let relations = siblings.filter(\.hasTarget)
        return line("Rollup") {
            pill(relations.first { $0.key == property.rollupRelation }?.name ?? "Relation") {
                ForEach(relations) { r in Button(r.name) { property.rollupRelation = r.key } }
            }
            field("Property", $property.rollupProperty).frame(width: 110)
            pill(property.rollupAggregation.capitalized) {
                ForEach(TypeKinds.aggregations, id: \.self) { a in Button(a.capitalized) { property.rollupAggregation = a } }
            }
        }
    }

    private var reverse: some View {
        line("From") {
            pill(types.first { $0.key == NoteType.fold(property.reverseTag) }?.name ?? "Type") {
                ForEach(types) { t in Button(t.name) { property.reverseTag = t.key } }
            }
            field("Its relation", $property.reverseProperty).frame(width: 120)
        }
    }

    private var startsAs: some View {
        line("Starts as") {
            switch property.type {
            case "checkbox":
                Toggle("", isOn: Binding(get: { property.defaultValue == "true" }, set: { property.defaultValue = $0 ? "true" : nil }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            case "select", "status":
                pill(property.defaultValue ?? "Nothing") {
                    Button("Nothing") { property.defaultValue = nil }
                    ForEach(property.options, id: \.self) { o in Button(o) { property.defaultValue = o } }
                }
            default:
                field(property.type == "date" ? "today, or YYYY-MM-DD" : "Empty",
                      Binding(get: { property.defaultValue ?? "" }, set: { property.defaultValue = $0.isEmpty ? nil : $0 }))
                    .frame(width: 180)
            }
        }
    }

    private func iconButton(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textMuted)
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .iconHelp(help)
    }
}
