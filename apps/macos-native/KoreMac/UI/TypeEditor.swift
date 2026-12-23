import SwiftUI

/// Which type the editor sheet is open on. A new type has no tag until it is
/// named, so the sheet asks for the name first (Tauri's New type).
struct EditingType: Identifiable, Equatable {
    /// The tag; empty for a type still to be named.
    var tag: String
    var id: String { tag.isEmpty ? "new" : tag }
    static let new = EditingType(tag: "")
}

/// A type's settings on Mac (Tauri's TagConfigDialog), in one column: the
/// type (its icon, picked from the app's symbols, its name and how many
/// notes carry it), its properties (an empty type offers Suggest with AI
/// and starter schemas), New notes (template and home folder), the views
/// the properties unlock, Builds on. Nothing is written until Save, and
/// leaving with edits asks first (useDiscardGuard); the shared
/// TypeDefinition writes only the keys it manages.
struct MacTypeEditor: View {
    let editing: EditingType
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @Environment(\.koreDialogGuard) private var dialogGuard
    @State private var name = ""
    @State private var draft = TypeDefinition(tag: "", properties: [], isNew: true)
    @State private var original = TypeDefinition(tag: "", properties: [], isNew: true)
    @State private var failure: String?
    @State private var isRebinding = false
    @State private var loaded = false
    /// Renamed keys some notes still hold: Save asks whether to move them.
    @State private var pendingMoves: [KeyMove]?
    /// What waits on the discard question: closing, or Suggest with AI.
    @State private var afterDiscard: (() -> Void)?
    @State private var pickingIcon = false
    @State private var pickingFolder = false
    /// The property just removed, and where it stood, for Undo.
    @State private var removed: (property: TypeProperty, index: Int)?
    @State private var noteCount: Int?
    @State private var templates: [NoteTemplates.Entry] = []
    @State private var folders: [String] = []
    @State private var memberFolders: [(folder: String, count: Int)] = []
    /// The typed tags this one may build on (not itself, not one that builds on it).
    @State private var candidates: [String] = []
    /// A tag ending in the same name that more notes carry (`type/project`), to bind to.
    @State private var binding: TypeTagSuggestion?

    private var isNew: Bool { editing.tag.isEmpty }
    private var folded: String { NoteType.fold(isNew ? name.trimmingCharacters(in: .whitespaces) : editing.tag) }
    private var dirty: Bool { draft != original || (isNew && !name.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            PageScroll {
                VStack(alignment: .leading, spacing: MacTokens.space5) {
                    identity
                    if let binding { bindingBanner(binding) }
                    if draft.needsConversion { conversionNotice }
                    properties
                    if draft.properties.isEmpty { starters }
                    newNotes
                    views
                    buildsOn
                    Text("Stored in tags/\(folded.isEmpty ? "…" : folded).md, a note that syncs with the vault, so agents read the same schema.")
                        .font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, MacTokens.space5)
                .padding(.bottom, MacTokens.space5)
            }
            footer
        }
        // As tall as the window allows, up to 680: the footer never falls off a small window.
        .panelWidth(600)
        .frame(minHeight: 360, maxHeight: 680)
        .background(MacTokens.surface)
        .onAppear {
            load()
            dialogGuard.shouldClose = { [self] in
                guard dirty else { return true }
                leave { dismiss() }
                return false
            }
        }
        .onDisappear { dialogGuard.shouldClose = nil }
        .task { await loadChoices() }
        .confirmationDialog("Discard edits?", isPresented: Binding(get: { afterDiscard != nil }, set: { if !$0 { afterDiscard = nil } }), titleVisibility: .visible) {
            Button("Discard", role: .destructive) { let then = afterDiscard; afterDiscard = nil; then?() }
            Button("Keep editing", role: .cancel) { afterDiscard = nil }
        } message: {
            Text("The changes to this type aren't saved.")
        }
        .confirmationDialog("Move the stored values?", isPresented: Binding(get: { pendingMoves != nil }, set: { if !$0 { pendingMoves = nil } }), titleVisibility: .visible) {
            Button("Save and move values") { let moves = pendingMoves ?? []; pendingMoves = nil; perform(moves) }
            Button("Save without moving") { pendingMoves = nil; perform([]) }
            Button("Back", role: .cancel) { pendingMoves = nil }
        } message: {
            Text((pendingMoves ?? []).map { "\($0.from) \u{2192} \($0.to) (\($0.paths.count) \($0.paths.count == 1 ? "note" : "notes"))" }.joined(separator: " \u{00B7} ")
                + ". Move the stored values to the new name, or keep them under the old one?")
        }
        .accessibilityIdentifier("type-editor")
    }

    // MARK: Pieces

    private var header: some View {
        HStack {
            Text(isNew ? "New type" : "Edit type").font(MacTokens.headline).foregroundStyle(MacTokens.text)
            Spacer()
            if !isNew {
                Button {
                    let tag = editing.tag
                    leave {
                        dismiss()
                        DispatchQueue.main.async { session.renamingTag = RenamingTag(tag: tag) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        KoreIcon(name: "Pencil", size: 14)
                        Text("Rename").font(MacTokens.control)
                    }
                    .foregroundStyle(MacTokens.textSecondary)
                    .padding(.horizontal, MacTokens.space3).frame(height: 28)
                    .background(Capsule().fill(MacTokens.surfaceHover))
                }
                .buttonStyle(.korePlain)
                .padding(.trailing, MacTokens.space2)
                .accessibilityIdentifier("type-rename")
            }
            Button { leave { dismiss() } } label: {
                KoreIcon(name: "Close", size: 16).foregroundStyle(MacTokens.textMuted)
                    .frame(width: 28, height: 28).background(Circle().fill(MacTokens.surfaceHover))
            }
            .buttonStyle(.korePlain)
            .iconHelp("Close")
        }
        .padding(.horizontal, MacTokens.space5)
        .padding(.top, MacTokens.space5)
        .padding(.bottom, MacTokens.space4)
    }

    private var identity: some View {
        HStack(spacing: MacTokens.space3) {
            // The icon picker (tag-icon-picker.tsx): the app's symbols, searched.
            Button { pickingIcon.toggle() } label: {
                TypeIconGlyph(icon: draft.icon, size: 20)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
                    .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
            }
            .buttonStyle(.korePlain)
            .iconHelp("Choose an icon")
            .accessibilityIdentifier("type-icon")
            .popover(isPresented: $pickingIcon, arrowEdge: .bottom) {
                TypeIconPopover(current: draft.icon) { icon in
                    draft.icon = icon
                    pickingIcon = false
                }
            }
            if isNew {
                TextField("", text: $name, prompt: Text("Type name, like Project or Book").foregroundStyle(MacTokens.textMuted))
                    .textFieldStyle(.plain)
                    .font(MacTokens.font(MacTokens.textLg, .semibold))
                    .foregroundStyle(MacTokens.text)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName).font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                    Text(noteCount.map { "#\(folded) \u{00B7} \($0) \($0 == 1 ? "note" : "notes")" } ?? "#\(folded)")
                        .font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                        .accessibilityIdentifier("type-editor-count")
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// useTypeTagBinding's banner: the vault's notes carry this type under
    /// another tag; one click moves the type there. Their folders stay.
    private func bindingBanner(_ suggestion: TypeTagSuggestion) -> some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: "Info", size: 16).foregroundStyle(MacTokens.accent)
            Text("**\(suggestion.count) notes use #\(suggestion.tag).** Bind this type to that tag so they show up as its rows. Their folders stay as they are.")
                .font(MacTokens.meta).foregroundStyle(MacTokens.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { rebind(to: suggestion) } label: {
                Text("Use #\(suggestion.tag)").font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textOnAccent)
                    .padding(.horizontal, MacTokens.space3).frame(height: 28)
                    .background(Capsule().fill(MacTokens.accentFill))
            }
            .buttonStyle(.korePlain)
            .disabled(!draft.isValid)
            .opacity(draft.isValid ? 1 : 0.4)
            .accessibilityIdentifier("type-rebind")
        }
        .padding(.horizontal, MacTokens.space3).padding(.vertical, MacTokens.space2)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.accent.opacity(0.1)))
        .accessibilityIdentifier("type-binding")
    }

    private var conversionNotice: some View {
        Text("A note already exists at \(draft.path). Saving turns it into this type's definition; its text is kept.")
            .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, MacTokens.space3).padding(.vertical, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            SectionHeading(title: "Properties", count: draft.properties.count)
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
                                remove: { remove(property.id) })
                }
                if let removed {
                    HStack(spacing: MacTokens.space2) {
                        Text("Removed \(removed.property.name.trimmingCharacters(in: .whitespaces).isEmpty ? "a property" : removed.property.name)")
                            .font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                        Button("Undo") {
                            draft.properties.insert(removed.property, at: min(removed.index, draft.properties.count))
                            self.removed = nil
                        }
                        .buttonStyle(.korePlain).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.accent)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, MacTokens.space3)
                    .frame(minHeight: MacTokens.rowSingle)
                }
                Button { addProperty(TypeProperty(name: "", key: "", type: "text")) } label: {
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
                .accessibilityIdentifier("type-add-property")
            }
            .padding(MacTokens.space1)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
        }
    }

    /// An empty type: Suggest with AI, then the ready-made schemas (TAG_SCHEMA_PRESETS).
    private var starters: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            SectionHeading(title: "Or start from a schema")
            SettingGroup {
                if !isNew {
                    StarterRow(icon: "Sparkles", title: "Suggest with AI", detail: "Chat reads its notes and proposes properties", tint: MacTokens.accent, action: suggestWithAI)
                        .accessibilityIdentifier("type-suggest-ai")
                }
                ForEach(TypePreset.all) { preset in
                    StarterRow(icon: preset.icon, title: preset.name, detail: preset.summary, tint: MacTokens.textMuted) {
                        draft.properties = preset.seeded
                        removed = nil
                    }
                    .accessibilityIdentifier("type-preset-\(preset.id)")
                }
            }
        }
    }

    /// New notes (TagTemplateField, TagFolderField): where a new note of the
    /// type is born and what it starts with, from any surface.
    private var newNotes: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            SectionHeading(title: "New notes")
            SettingGroup {
                SettingLine(icon: "Note", title: "Template", detail: templates.isEmpty ? "No templates in this vault yet" : "Starts every new note") {
                    Menu {
                        Toggle("Blank note", isOn: Binding(get: { draft.template == nil }, set: { _ in draft.template = nil }))
                        if !templates.isEmpty { Divider() }
                        ForEach(templates) { entry in
                            Toggle(entry.title, isOn: Binding(get: { draft.template == entry.path }, set: { _ in draft.template = entry.path }))
                        }
                    } label: { PillLabel(title: templateName) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .accessibilityIdentifier("type-template")
                }
                SettingLine(icon: "Folder", title: "Folder", detail: TypeEditing.folderDescription(draft.folder)) {
                    Button { pickingFolder.toggle() } label: { PillLabel(title: folderName) }
                        .buttonStyle(.korePlain)
                        .accessibilityIdentifier("type-folder")
                        .popover(isPresented: $pickingFolder, arrowEdge: .bottom) {
                            TypeFolderPopover(base: draft.folder.map(TypeEditing.homeFolder), folders: folders, members: memberFolders) { base in
                                draft.folder = TypeEditing.withHomeFolder(draft.folder, base: base)
                                pickingFolder = false
                            }
                        }
                }
            }
        }
    }

    /// The views the properties unlock (TagViewsList), each Ready or with the
    /// one button that adds what it needs.
    private var views: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            SectionHeading(title: "Views")
            SettingGroup {
                ForEach(TypeViewUnlock.rows(draft.properties)) { view in
                    SettingLine(icon: view.icon, title: view.label, detail: view.ready ?? view.needs) {
                        if view.ready != nil {
                            HStack(spacing: 4) {
                                KoreIcon(name: "CheckCircle", size: 14)
                                Text("Ready").font(MacTokens.font(MacTokens.textXs, .medium))
                            }
                            .foregroundStyle(MacTokens.accent)
                        } else if let add = view.add {
                            Button { addProperty(TypeViewUnlock.freeStarter(add.starter, among: draft.properties)) } label: {
                                PillLabel(title: add.label, chevron: false)
                            }
                            .buttonStyle(.korePlain)
                            .accessibilityIdentifier("type-view-add-\(view.label.lowercased())")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("type-view-\(view.label.lowercased())")
                }
            }
        }
    }

    /// `extends:` (TagAdvancedSection's Builds on): the properties of the
    /// types this one builds on come with it. Hidden while there is nothing
    /// to pick and nothing picked, as on Tauri.
    @ViewBuilder private var buildsOn: some View {
        let addable = candidates.filter { !draft.parents.contains($0) }
        if !draft.parents.isEmpty || !addable.isEmpty {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                SectionHeading(title: "Builds on")
                HStack(spacing: MacTokens.space2) {
                    ForEach(draft.parents, id: \.self) { parent in
                        HStack(spacing: 4) {
                            Text(typeName(parent)).font(MacTokens.meta).foregroundStyle(MacTokens.text)
                            Button { draft.parents.removeAll { $0 == parent } } label: {
                                KoreIcon(name: "Close", size: 10).foregroundStyle(MacTokens.textMuted)
                            }
                            .buttonStyle(.korePlain)
                            .iconHelp("Stop building on \(typeName(parent))")
                        }
                        .padding(.horizontal, MacTokens.space2).frame(height: 24)
                        .background(Capsule().fill(MacTokens.surfaceHover))
                    }
                    if !addable.isEmpty {
                        Menu {
                            ForEach(addable, id: \.self) { key in Button(typeName(key)) { draft.parents.append(key) } }
                        } label: {
                            HStack(spacing: 4) {
                                KoreIcon(name: "Plus", size: 10)
                                Text(draft.parents.isEmpty ? "Another type" : "Add").font(MacTokens.meta)
                            }
                            .foregroundStyle(MacTokens.textSecondary)
                            .padding(.horizontal, MacTokens.space2).frame(height: 24)
                            .background(Capsule().fill(MacTokens.surfaceHover))
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .accessibilityIdentifier("type-builds-on")
                    }
                    Spacer(minLength: 0)
                }
                if !draft.parents.isEmpty {
                    Text("Notes of this type also get the properties of \(draft.parents.map(typeName).joined(separator: ", ")), and show in \(draft.parents.count == 1 ? "its" : "their") views.")
                        .font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: MacTokens.space2) {
            if let failure {
                Text(failure).font(MacTokens.row).foregroundStyle(MacTokens.destructive).lineLimit(2)
            }
            Spacer()
            Button("Cancel") { leave { dismiss() } }
                .buttonStyle(.korePlain)
                .font(MacTokens.control)
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, MacTokens.space4)
                .frame(height: 32)
                .background(Capsule().fill(MacTokens.surfaceHover))
            Button(isNew ? "Create type" : draft.needsConversion ? "Convert" : "Save", action: save)
                .buttonStyle(.korePlain)
                .font(MacTokens.control)
                .foregroundStyle(MacTokens.textOnAccent)
                .padding(.horizontal, MacTokens.space4)
                .frame(height: 32)
                .background(Capsule().fill(MacTokens.accentFill))
                .opacity(canSave ? 1 : 0.4)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("type-save")
        }
        .padding(.horizontal, MacTokens.space5)
        .padding(.vertical, MacTokens.space4)
    }

    // MARK: State

    private var displayName: String {
        typeName(folded)
    }

    private func typeName(_ key: String) -> String {
        store.types.first { $0.key == key }?.name ?? (key.split(separator: "/").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? key)
    }

    private var templateName: String {
        guard let template = draft.template else { return "Blank note" }
        return templates.first { $0.path == template }?.title ?? ((template as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private var folderName: String {
        draft.folder.map { (TypeEditing.homeFolder($0) as NSString).lastPathComponent } ?? "Default folder"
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

    /// What the pickers offer and the header counts, read off the main thread.
    private func loadChoices() async {
        let own = folded
        let others = store.types.map(\.key).filter { $0 != own }
        var builds: [String: [String]] = [:]
        for other in others { builds[other] = store.vault.typeDefinition(store.types.first { $0.key == other }?.tag ?? other).parents }
        candidates = TypeDefinition.parentCandidates(own: own, types: others, builds: builds)
        let vault = store.vault, paths = store.notes.map(\.path), tag = editing.tag
        templates = await Task.detached(priority: .userInitiated) { NoteTemplates.list(in: vault) }.value
        folders = await store.folders()
        guard !isNew else { return }
        memberFolders = await Task.detached(priority: .userInitiated) { vault.memberFolders(ofType: tag, among: paths) }.value
        noteCount = await store.notes(tagged: own).count
        binding = TypeTagSuggestion.find(for: own, uses: await store.tags(), defined: store.types.map(\.key))
    }

    /// Runs `then`, asking first when there are edits to lose.
    private func leave(then: @escaping () -> Void) {
        if dirty { afterDiscard = then } else { then() }
    }

    private func addProperty(_ property: TypeProperty) {
        draft.properties.append(property)
        removed = nil
    }

    private func remove(_ id: UUID) {
        guard let index = draft.properties.firstIndex(where: { $0.id == id }) else { return }
        removed = (draft.properties.remove(at: index), index)
    }

    private func move(_ id: UUID, by step: Int) {
        guard let from = draft.properties.firstIndex(where: { $0.id == id }) else { return }
        let to = from + step
        guard draft.properties.indices.contains(to) else { return }
        draft.properties.swapAt(from, to)
    }

    /// "Suggest with AI" (useSuggestTagSchema): the settings close, through
    /// the discard question, and a new chat opens with the request drafted, unsent.
    private func suggestWithAI() {
        let prompt = TypeEditing.schemaPrompt(folded)
        leave {
            dismiss()
            session.chat.newChat()
            session.chatDraft = prompt
            session.go(.chat)
        }
    }

    /// Moves the type onto the tag its notes carry (Tauri's rebindTo): the
    /// edits are saved where the definition lives, then the whole note
    /// (body, views) moves to the new tag's path; the settings reopen there.
    /// Never over another type's settings or a note already at that path.
    private func rebind(to suggestion: TypeTagSuggestion) {
        let vault = store.vault
        let target = vault.typeDefinition(suggestion.key)
        guard target.isNew, !target.needsConversion else {
            failure = "#\(suggestion.key) already has its own settings."
            return
        }
        guard !isRebinding else { return }
        isRebinding = true
        let draft = draft
        Task {
            defer { isRebinding = false }
            do {
                if draft.isNew {
                    var definition = draft
                    definition.tag = suggestion.key
                    try vault.save(definition)
                    store.noteChangedOnDisk(definition.path)
                } else {
                    try vault.save(draft)
                    let from = draft.path, folder = (target.path as NSString).deletingLastPathComponent
                    let moved = try await Task.detached(priority: .userInitiated) { try vault.move(from, toFolder: folder) }.value
                    store.noteRemovedOnDisk(from)
                    store.noteChangedOnDisk(moved.path)
                    session.follow(from: from, to: moved.path)
                    await store.relinked(moved.relinked)
                }
                Task { await store.reloadTypes() }
                original = draft
                dialogGuard.shouldClose = nil
                dismiss()
                session.go(.type(suggestion.key))
                DispatchQueue.main.async { session.editingType = EditingType(tag: suggestion.tag) }
            } catch {
                failure = "Couldn't move the type to #\(suggestion.key): \(error.localizedDescription)"
            }
        }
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
    /// carries renamed, merged and deleted options onto the type's notes
    /// (Tauri's performSave).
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
            let options = definition.properties.map { OptionRenames(key: $0.key, renames: $0.optionChanges) }.filter { !$0.renames.isEmpty }
            written += try vault.renameOptions(options, ofType: definition.tag, among: store.notes.map(\.path))
            for path in Set(written) { store.noteChangedOnDisk(path) }
            Task { await store.reloadTypes() }
            original = draft
            dialogGuard.shouldClose = nil
            dismiss()
            if isNew { session.go(.type(folded)) }
        } catch {
            failure = "The type's note has broken frontmatter: fix \(definition.path) first."
        }
    }
}

// MARK: Editor pieces

/// A type's icon as the vault holds it: a symbol, an old emoji, or the `#`.
struct TypeIconGlyph: View {
    let icon: String?
    var size: CGFloat = 20

    var body: some View {
        if let icon, icon.hasPrefix("icon:") {
            KoreIcon(name: "Sym-" + icon.dropFirst(5), size: size).foregroundStyle(MacTokens.textSecondary)
        } else if let icon {
            Text(icon).font(.system(size: size + 2))
        } else {
            KoreIcon(name: "Hash", size: size).foregroundStyle(MacTokens.textMuted)
        }
    }
}

/// The icon picker (icon-picker-panel.tsx): the app's symbols with a search,
/// and Remove icon while one is set. Values are `icon:<name>`.
private struct TypeIconPopover: View {
    let current: String?
    let pick: (String?) -> Void
    @State private var query = ""
    private let columns = Array(repeating: GridItem(.fixed(36), spacing: MacTokens.space1), count: 8)

    var body: some View {
        let shown = TagSymbols.all.filter { query.trimmingCharacters(in: .whitespaces).isEmpty || $0.name.contains(query.trimmingCharacters(in: .whitespaces).lowercased()) || $0.hint.lowercased().contains(query.trimmingCharacters(in: .whitespaces).lowercased()) }
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(spacing: MacTokens.space2) {
                FilterField(text: $query, placeholder: "Search icons", width: nil)
                if current != nil {
                    Button { pick(nil) } label: {
                        Text("Remove icon").font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.destructive)
                            .fixedSize()
                            .padding(.horizontal, MacTokens.space3).frame(height: 28)
                            .background(Capsule().fill(MacTokens.surfaceHover))
                    }
                    .buttonStyle(.korePlain)
                }
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: MacTokens.space1) {
                    ForEach(shown, id: \.name) { symbol in
                        IconCell(name: symbol.name, hint: symbol.hint, selected: current == "icon:" + symbol.name) { pick("icon:" + symbol.name) }
                    }
                }
                if shown.isEmpty {
                    Text("No icon matches.").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 260)
        }
        // Eight cells and their gaps, between the insets.
        .popoverCard(width: 316 + 2 * MacTokens.space3)
        .accessibilityIdentifier("type-icon-picker")
    }
}

private struct IconCell: View {
    let name: String
    let hint: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            KoreIcon(name: "Sym-" + name, size: 18)
                .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The type's home folder (TagFolderField's popover): Default folder, the
/// folders its notes already live in, then every folder, with a filter. A
/// typed path that isn't a folder yet can be chosen: it is made with the
/// first note.
private struct TypeFolderPopover: View {
    let base: String?
    let folders: [String]
    let members: [(folder: String, count: Int)]
    let choose: (String?) -> Void
    @State private var query = ""

    private var needle: String { query.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            FilterField(text: $query, placeholder: "Find or create a folder…", width: nil)
            PageScroll {
                VStack(alignment: .leading, spacing: 2) {
                    if needle.isEmpty {
                        FolderChoiceRow(title: "Default folder", detail: "Like any new note \u{00B7} vault root", checked: base == nil) { choose(nil) }
                        let suggested = members.filter { folders.contains($0.folder) }
                        if !suggested.isEmpty {
                            heading("Where its notes live")
                            ForEach(suggested, id: \.folder) { member in
                                FolderChoiceRow(title: (member.folder as NSString).lastPathComponent,
                                                detail: "\(member.count) \(member.count == 1 ? "note" : "notes")", checked: base == member.folder) { choose(member.folder) }
                            }
                        }
                        heading("All folders")
                    } else if !folders.contains(needle) {
                        FolderChoiceRow(title: "Create \u{201C}\(needle)\u{201D}", detail: "Made with the first note", checked: false, icon: "Plus") { choose(needle) }
                    }
                    ForEach(folders.filter { !$0.isEmpty && (needle.isEmpty || $0.localizedCaseInsensitiveContains(needle)) }, id: \.self) { path in
                        let parent = (path as NSString).deletingLastPathComponent
                        FolderChoiceRow(title: (path as NSString).lastPathComponent, detail: parent.isEmpty ? nil : parent, checked: base == path) { choose(path) }
                    }
                }
            }
            .frame(height: 300)
        }
        .popoverCard(width: 320)
        .accessibilityIdentifier("type-folder-picker")
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textMuted)
            .padding(.horizontal, MacTokens.space2).padding(.top, MacTokens.space2).padding(.bottom, 2)
    }
}

private struct FolderChoiceRow: View {
    let title: String
    let detail: String?
    let checked: Bool
    var icon = "Folder"
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textMuted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                    if let detail { Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if checked { KoreIcon(name: "Check", size: 14).foregroundStyle(MacTokens.accent) }
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(minHeight: MacTokens.rowSingle + 4)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

private struct SectionHeading: View {
    let title: String
    var count: Int?

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            Text(title).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
            if let count { Text("\(count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted) }
            Spacer(minLength: 0)
        }
    }
}

/// Rows on one rounded card, as the Properties list.
private struct SettingGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: MacTokens.space1) { content }
            .padding(MacTokens.space1)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceApp))
    }
}

/// One setting (tag-setting-row.tsx): glyph, title over its line, the control on the right.
private struct SettingLine<Control: View>: View {
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.textMuted).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            Spacer(minLength: MacTokens.space3)
            control
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(minHeight: 48)
    }
}

/// An empty type's starter: a row that acts on a click.
private struct StarterRow: View {
    let icon: String
    let title: String
    let detail: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: icon, size: 16).foregroundStyle(tint).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// The editor's pill control face: its value, then a chevron.
private struct PillLabel: View {
    let title: String
    var chevron = true

    var body: some View {
        HStack(spacing: 4) {
            Text(title).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            if chevron { KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted) }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 28)
        .frame(maxWidth: 200)
        .background(Capsule().fill(MacTokens.surfaceHover))
        .contentShape(Capsule())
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

/// The tag a type should rather bind to (core tags/tag-binding.ts,
/// suggestTypeTag): another tag ending in the same name (`project` and
/// `type/project`), carried by more notes, and not a type of its own. The
/// most used wins; ties go to the shorter, then alphabetical, tag.
struct TypeTagSuggestion: Equatable {
    /// As the notes write it (`type/project`).
    let tag: String
    /// Folded, where the definition would move.
    let key: String
    let count: Int

    static func find(for tag: String, uses: [TagCount], defined: [String]) -> TypeTagSuggestion? {
        let key = NoteType.fold(tag)
        let name = key.split(separator: "/").last.map(String.init) ?? key
        let own = uses.first { NoteType.fold($0.tag) == key }?.count ?? 0
        let types = Set(defined.map(NoteType.fold))
        var best: TypeTagSuggestion?
        for use in uses {
            let candidate = NoteType.fold(use.tag)
            guard candidate != key, (candidate.split(separator: "/").last.map(String.init) ?? candidate) == name,
                  !types.contains(candidate), use.count > own else { continue }
            if let b = best, !(use.count > b.count || (use.count == b.count && (candidate.count < b.key.count || (candidate.count == b.key.count && candidate < b.key)))) { continue }
            best = TypeTagSuggestion(tag: use.tag, key: candidate, count: use.count)
        }
        return best
    }
}
