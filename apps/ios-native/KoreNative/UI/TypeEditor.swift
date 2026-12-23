import SwiftUI

/// What a tag page's gear and a type's "Edit type" open: the type's
/// settings, and in their place its rename (Tauri's TagConfigDialog on the
/// phone: one sheet at a time). A rename that lands reopens the settings on
/// the new name.
struct TypeSettingsSheet: View {
    let saved: () -> Void
    /// Save and show notes, with the tag the settings are on now.
    var showNotes: (String) -> Void = { _ in }
    /// The tag was renamed (display casing).
    var renamed: (String) -> Void = { _ in }
    @Environment(VaultStore.self) private var store
    @State private var tag: String
    @State private var renaming = false

    init(tag: String, saved: @escaping () -> Void, showNotes: @escaping (String) -> Void = { _ in }, renamed: @escaping (String) -> Void = { _ in }) {
        self.saved = saved
        self.showNotes = showNotes
        self.renamed = renamed
        _tag = State(initialValue: tag)
    }

    /// The tag's type, or a blank one Save will create.
    private var type: NoteType {
        let key = NoteType.fold(tag)
        return store.type(key) ?? NoteType(tag: key, key: key, icon: nil, folder: nil, summary: nil, properties: [], path: "tags/" + key + ".md")
    }

    var body: some View {
        if renaming {
            TagRenameSheet(tag: tag) { to in
                renaming = false
                guard let to else { return }
                tag = to
                renamed(to)
            }
        } else {
            let type = self.type
            TypeEditorSheet(type: type, definition: store.vault.typeDefinition(type.tag), saved: saved,
                            showNotes: { showNotes(type.tag) }, rename: { renaming = true })
                .id(type.key)
        }
    }
}

/// A type's settings, as Tauri's TagConfigSheet on the phone: Cancel, the
/// type's name, Save. Tag (its name, which renames it, and its icon), the
/// properties list (drag to reorder, tap to edit, Add property; an empty
/// type offers Suggest with AI and starter schemas), New notes (template and
/// folder), the views the properties unlock, Builds on. Nothing is written
/// until Save; leaving with edits asks first.
struct TypeEditorSheet: View {
    let type: NoteType
    let saved: () -> Void
    /// Save and show notes: open the type's notes once it is saved.
    var showNotes: () -> Void = {}
    /// The Name row: the tag's rename, in this sheet's place.
    var rename: (() -> Void)?
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TypeDefinition
    @State private var original: TypeDefinition
    @State private var path: [Route] = []
    @State private var confirmDiscard = false
    /// What waits on the discard question: leaving, or Suggest with AI.
    @State private var afterDiscard: (() -> Void)?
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
    @State private var templates: [NoteTemplates.Entry] = []
    @State private var folders: [String] = []
    @State private var memberFolders: [(folder: String, count: Int)] = []
    /// The notes carrying the tag, for the header line.
    @State private var noteCount: Int?

    enum Route: Hashable {
        case field(UUID)
        case folder
    }

    init(type: NoteType, definition: TypeDefinition, saved: @escaping () -> Void, showNotes: @escaping () -> Void = {}, rename: (() -> Void)? = nil) {
        self.type = type
        self.saved = saved
        self.showNotes = showNotes
        self.rename = rename
        _draft = State(initialValue: definition)
        _original = State(initialValue: definition)
    }

    private var key: String { NoteType.fold(type.tag) }
    private var dirty: Bool { draft != original }
    private var canSave: Bool { draft.isValid && (dirty || draft.needsConversion || draft.isNew) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    if draft.needsConversion {
                        Text("A note already exists at \(draft.path). Saving turns it into this tag's definition; its text is kept.")
                            .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                            .padding(.vertical, Tokens.space3)
                            .listRowBackground(Color(token: Tokens.surfaceHover))
                            .listRowSeparator(.hidden)
                            .listRowInsets(.koreRow)
                    }
                } header: {
                    Text(noteCount.map { "#\(key) \u{00B7} \($0) \($0 == 1 ? "note" : "notes")" } ?? "#\(key)")
                        .font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                        .textCase(nil)
                        .accessibilityIdentifier("type-editor-count")
                }
                tagSection
                propertiesSection
                if draft.properties.isEmpty { presetsSection }
                newNotesSection
                viewsSection
                advancedSection
                Section {
                    Button(action: saveAndShow) {
                        KoreRow(title: "Save and show #\(key) notes", accessory: .chevron)
                    }
                    .buttonStyle(.plain)
                    .disabled(!draft.isValid)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .listRowInsets(.koreRow)
                    .accessibilityIdentifier("type-save-show")
                } header: { SectionTitle(text: "Notes") }
            }
            .koreList()
            .sheet(isPresented: $pickingIcon) { TypeIconPicker(current: draft.icon) { draft.icon = $0 } }
            .task { await load() }
            .navigationTitle(type.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case let .field(id):
                    if let index = draft.properties.firstIndex(where: { $0.id == id }) {
                        TypeFieldPage(property: $draft.properties[index], all: draft.properties, ownKey: key, ownTag: type.tag, types: store.types) {
                            path.removeAll()
                            draft.properties.remove(at: index)
                        }
                    }
                case .folder:
                    TypeFolderPage(folder: $draft.folder, folders: folders, members: memberFolders) { path.removeAll() }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { leave { dismiss() } }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(draft.needsConversion ? "Convert" : "Save", action: save)
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                        .accessibilityIdentifier("type-save")
                }
            }
            .confirmationDialog("Discard edits?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { afterDiscard?(); afterDiscard = nil }
                Button("Keep editing", role: .cancel) { afterDiscard = nil }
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

    private func load() async {
        let others = store.types.map(\.key).filter { $0 != key }
        var builds: [String: [String]] = [:]
        for other in others { builds[other] = store.vault.typeDefinition(store.types.first { $0.key == other }?.tag ?? other).parents }
        candidates = TypeDefinition.parentCandidates(own: key, types: others, builds: builds)
        let vault = store.vault, tag = type.tag, paths = store.notes.map(\.path)
        templates = await Task.detached(priority: .userInitiated) { NoteTemplates.list(in: vault) }.value
        folders = await store.folders()
        memberFolders = await Task.detached(priority: .userInitiated) { vault.memberFolders(ofType: tag, among: paths) }.value
        noteCount = await store.notes(tagged: key).count
    }

    /// Runs `then`, asking first when there are edits to lose (the discard guard).
    private func leave(then: @escaping () -> Void) {
        if dirty {
            afterDiscard = then
            confirmDiscard = true
        } else {
            then()
        }
    }

    // MARK: Tag

    private var tagSection: some View {
        Section {
            if let rename {
                Button { rename() } label: {
                    KoreRow(title: "Name", accessory: .valueChevron("#\(key)"))
                }
                .buttonStyle(.plain)
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
                .accessibilityIdentifier("type-name")
            }
            Button { pickingIcon = true } label: {
                KoreRow(title: "Icon", trailingView: AnyView(iconGlyph))
            }
            .buttonStyle(.plain)
            .listRowBackground(Color(token: Tokens.surface))
            .listRowSeparator(.hidden)
            .listRowInsets(.koreRow)
            .accessibilityIdentifier("type-icon")
        } header: { SectionTitle(text: "Tag") }
    }

    /// The icon now: a symbol, an emoji, or the `#` while there is none.
    @ViewBuilder private var iconGlyph: some View {
        if let icon = draft.icon, icon.hasPrefix("icon:") {
            KoreIcon(name: "Sym-" + icon.dropFirst(5), size: 22).foregroundStyle(Color(token: Tokens.textSecondary))
        } else if let icon = draft.icon {
            Text(icon).font(.kore(.headline))
        } else {
            KoreIcon(name: "Hash", size: 22).foregroundStyle(Color(token: Tokens.textMuted))
        }
    }

    // MARK: Properties

    private var propertiesSection: some View {
        Section {
            ForEach(draft.properties) { property in
                NavigationLink(value: Route.field(property.id)) { row(property) }
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .listRowInsets(.koreRow)
                    .accessibilityIdentifier("type-property-\(property.key)")
            }
            .onMove { draft.properties.move(fromOffsets: $0, toOffset: $1) }
            Button { open(TypeProperty(name: "", key: "", type: "text")) } label: {
                KoreRow(glyph: "Plus", title: "Add property", tint: Tokens.accent, glyphTint: Tokens.accent)
            }
            .buttonStyle(.plain)
            .listRowBackground(Color(token: Tokens.surface))
            .listRowSeparator(.hidden)
            .listRowInsets(.koreRow)
            .accessibilityIdentifier("type-add-property")
            if draft.properties.isEmpty {
                Button(action: suggestWithAI) {
                    KoreRow(glyph: "Sparkles", title: "Suggest with AI", subtitle: "Chat proposes properties from its notes", glyphTint: Tokens.accent)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
                .accessibilityIdentifier("type-suggest-ai")
            }
        } header: { SectionTitle(text: "Properties") } footer: {
            if draft.properties.count > 1 {
                Text("Hold a property to drag it into place.").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
    }

    private func row(_ property: TypeProperty) -> some View {
        let problem = TypeDefinition.problem(property, among: draft.properties)
        return KoreRow(glyph: TypeKinds.icon(property.type), title: property.name.isEmpty ? "Untitled" : property.name,
                       tint: property.name.isEmpty ? Tokens.textMuted : Tokens.text, glyphTint: Tokens.textMuted,
                       trailingView: AnyView(Text(problem ?? TypeKinds.label(property.type))
                           .font(.kore(.control))
                           .foregroundStyle(Color(token: problem == nil ? Tokens.textMuted : Tokens.destructive))
                           .lineLimit(1)))
    }

    /// Adds a property and opens it.
    private func open(_ property: TypeProperty) {
        draft.properties.append(property)
        Haptics.selection()
        path.append(.field(property.id))
    }

    /// "Suggest with AI" (useSuggestTagSchema): the settings close, through
    /// the discard question, and a new chat opens with the request drafted.
    private func suggestWithAI() {
        let prompt = TypeEditing.schemaPrompt(key)
        leave {
            dismiss()
            NotificationCenter.default.post(name: .koreDraftInChat, object: prompt)
        }
    }

    /// "Or start from a template": one tap seeds editable rows, unsaved.
    private var presetsSection: some View {
        Section {
            ForEach(TypePreset.all) { preset in
                Button {
                    Haptics.selection()
                    draft.properties = preset.seeded
                } label: {
                    KoreRow(glyph: preset.icon, title: preset.name, subtitle: preset.summary, glyphTint: Tokens.textMuted)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
                .accessibilityIdentifier("type-preset-\(preset.id)")
            }
        } header: { SectionTitle(text: "Or start from a template") }
    }

    // MARK: New notes

    private var newNotesSection: some View {
        Section {
            Menu {
                Button { draft.template = nil } label: {
                    if draft.template == nil { Label("Blank note", image: "Check") } else { Text("Blank note") }
                }
                ForEach(templates) { entry in
                    Button { draft.template = entry.path } label: {
                        if draft.template == entry.path { Label(entry.title, image: "Check") } else { Text(entry.title) }
                    }
                }
            } label: {
                KoreRow(glyph: "Note", title: "Template", subtitle: templates.isEmpty ? "No templates in this vault yet" : "Starts every new note",
                        accessory: .value(templateName), glyphTint: Tokens.textMuted)
            }
            .listRowBackground(Color(token: Tokens.surface))
            .listRowSeparator(.hidden)
            .listRowInsets(.koreRow)
            .accessibilityIdentifier("type-template")
            NavigationLink(value: Route.folder) {
                KoreRow(glyph: "Folder", title: "Folder", subtitle: TypeEditing.folderDescription(draft.folder),
                        accessory: .value(draft.folder.map { (TypeEditing.homeFolder($0) as NSString).lastPathComponent } ?? "Default folder"), glyphTint: Tokens.textMuted)
            }
            .listRowBackground(Color(token: Tokens.surface))
            .listRowSeparator(.hidden)
            .listRowInsets(.koreRow)
            .accessibilityIdentifier("type-folder")
        } header: { SectionTitle(text: "New notes") }
    }

    private var templateName: String {
        guard let template = draft.template else { return "Blank note" }
        return templates.first { $0.path == template }?.title ?? ((template as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    // MARK: Views

    private var viewsSection: some View {
        Section {
            ForEach(TypeViewUnlock.rows(draft.properties)) { view in
                KoreRow(glyph: view.icon, title: view.label, subtitle: view.ready ?? view.needs, glyphTint: Tokens.textMuted, trailingView: AnyView(viewTrailing(view)))
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .listRowInsets(.koreRow)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("type-view-\(view.label.lowercased())")
            }
        } header: { SectionTitle(text: "Views") }
    }

    @ViewBuilder private func viewTrailing(_ view: TypeViewUnlock) -> some View {
        if view.ready != nil {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: "CheckCircle", size: 16)
                Text("Ready").font(.kore(.secondary, .medium))
            }
            .foregroundStyle(Color(token: Tokens.accent))
        } else if let add = view.add {
            Button { open(TypeViewUnlock.freeStarter(add.starter, among: draft.properties)) } label: {
                Text(add.label).font(.kore(.secondary, .medium))
            }
            .buttonStyle(.bordered)
            .tint(Color(token: Tokens.accent))
            .accessibilityIdentifier("type-view-add-\(view.label.lowercased())")
        }
    }

    // MARK: Builds on

    /// "Builds on" (`extends:`): the tags whose properties this one inherits.
    /// Nothing when there is no parent and none to pick, as on Tauri.
    @ViewBuilder private var advancedSection: some View {
        let addable = candidates.filter { !draft.parents.contains($0) }
        if !draft.parents.isEmpty || !addable.isEmpty {
            let expanded = advanced ?? !draft.parents.isEmpty
            Section {
                Button { withAnimation(.koreSnappy) { advanced = !expanded } } label: {
                    Text(expanded ? "Hide advanced" : "Advanced")
                        .font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
                if expanded {
                    ForEach(draft.parents, id: \.self) { parent in
                        KoreRow(title: "#\(parent)", trailingView: AnyView(
                            Button { draft.parents.removeAll { $0 == parent } } label: {
                                KoreIcon(name: "Close", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                                    .frame(width: KoreLayout.target, height: KoreLayout.target).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Stop building on #\(parent)")))
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                        .listRowInsets(.koreRow)
                    }
                    if !addable.isEmpty {
                        Menu {
                            ForEach(addable, id: \.self) { candidate in
                                Button("#\(candidate)") { draft.parents.append(candidate) }
                            }
                        } label: {
                            KoreRow(glyph: "Plus", title: draft.parents.isEmpty ? "Pick a tag\u{2026}" : "Add\u{2026}", tint: Tokens.accent, glyphTint: Tokens.accent)
                        }
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                        .listRowInsets(.koreRow)
                        .accessibilityIdentifier("type-builds-on")
                    }
                }
            } header: { SectionTitle(text: "Builds on") } footer: {
                if expanded, !draft.parents.isEmpty {
                    Text("Notes tagged #\(key) also get the properties of \(draft.parents.map { "#" + $0 }.joined(separator: ", ")), and they show in \(draft.parents.count == 1 ? "its" : "their") view.")
                        .font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
        }
    }

    // MARK: Save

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
    /// carries renamed, merged and deleted options onto the type's notes, as
    /// Tauri's performSave; closes the sheet. False when it could not.
    private func perform(_ moves: [KeyMove]) -> Bool {
        let vault = store.vault
        do {
            try vault.save(draft)
            store.noteChangedOnDisk(draft.path)
            var written = try vault.moveValues(moves)
            let options = draft.properties.map { OptionRenames(key: $0.key, renames: $0.optionChanges) }.filter { !$0.renames.isEmpty }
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

/// The type's home folder (Tauri's TagFolderPage): Default folder, the
/// folders its notes already live in, then every folder. A tap chooses and
/// goes back; a folder-per-note home keeps its layout.
struct TypeFolderPage: View {
    @Binding var folder: String?
    let folders: [String]
    let members: [(folder: String, count: Int)]
    let done: () -> Void

    private var base: String? { folder.map(TypeEditing.homeFolder) }

    /// The chosen folder when it doesn't exist yet, then where the notes live.
    private var suggestions: [(folder: String, detail: String)] {
        var out: [(String, String)] = []
        if let base, !folders.contains(base) { out.append((base, "Made with the first note")) }
        for member in members where folders.contains(member.folder) {
            let count = "\(member.count) \(member.count == 1 ? "note" : "notes")"
            let parent = (member.folder as NSString).deletingLastPathComponent
            out.append((member.folder, parent.isEmpty ? count : "\(count) \u{00B7} \(parent)"))
        }
        return Array(out.prefix(3))
    }

    var body: some View {
        List {
            Section {
                choice(nil, title: "Default folder", detail: "Like any new note \u{00B7} vault root")
            }
            let suggested = suggestions
            if !suggested.isEmpty {
                Section {
                    ForEach(suggested, id: \.folder) { choice($0.folder, title: ($0.folder as NSString).lastPathComponent, detail: $0.detail) }
                } header: { SectionTitle(text: "Suggested") }
            }
            Section {
                ForEach(folders.filter { !$0.isEmpty }, id: \.self) { path in
                    let parent = (path as NSString).deletingLastPathComponent
                    choice(path, title: (path as NSString).lastPathComponent, detail: parent.isEmpty ? nil : parent)
                }
            } header: { SectionTitle(text: "All folders") }
        }
        .koreList()
        .navigationTitle("Folder")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ path: String?, title: String, detail: String?) -> some View {
        let on = base == path
        return Button {
            Haptics.selection()
            folder = TypeEditing.withHomeFolder(folder, base: path)
            done()
        } label: {
            KoreRow(glyph: "Folder", title: title, subtitle: detail, accessory: on ? .check : .none, glyphTint: Tokens.textMuted)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color(token: on ? Tokens.accentSoft : Tokens.surface))
        .listRowSeparator(.hidden)
        .listRowInsets(.koreRow)
        .accessibilityIdentifier("type-folder-\(path ?? "default")")
    }
}

/// One property: its name (the key follows it until set by hand), its kind,
/// its options with their colours, its starting value, and that kind's
/// settings.
struct TypeFieldPage: View {
    @Binding var property: TypeProperty
    let all: [TypeProperty]
    /// The type being edited: a reverse points back at it.
    let ownKey: String
    /// The tag, for how many of its notes use each option.
    let ownTag: String
    let types: [NoteType]
    let delete: () -> Void
    @Environment(VaultStore.self) private var store
    @State private var moreKinds = false
    @State private var keyByHand = false
    @State private var newOption = ""
    /// The type's notes per stored option; nil while they are counted.
    @State private var usage: [String: Int]?
    @FocusState private var nameFocused: Bool

    private let grid = [GridItem(.flexible(), spacing: Tokens.space2), GridItem(.flexible(), spacing: Tokens.space2), GridItem(.flexible(), spacing: Tokens.space2)]

    var body: some View {
        List {
            Section {
                TextField("Name", text: $property.name)
                    .font(.kore(.row))
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .frame(minHeight: KoreLayout.rowSingle)
                    .onChange(of: property.name) { _, name in
                        if !keyByHand { property.key = NoteField.key(for: name) }
                    }
                    .accessibilityIdentifier("type-field-name")
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .listRowInsets(.koreRow)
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
                    Button { withAnimation(.koreSnappy) { moreKinds = true } } label: {
                        Text("More types").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.accent))
                            .frame(maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .listRowInsets(.koreRow)
                }
            } header: { SectionTitle(text: "Type") }

            startingValueSection
            settingsSection

            Section {
                TextField("Key", text: Binding(get: { property.key }, set: { keyByHand = true; property.key = $0 }))
                    .font(.kore(.control).monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: KoreLayout.rowSingle)
                    .accessibilityIdentifier("type-field-key")
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .listRowInsets(.koreRow)
            } header: { SectionTitle(text: "Key") } footer: {
                if let problem = TypeDefinition.problem(property, among: all) {
                    Text(problem).font(.kore(.meta)).foregroundStyle(Color(token: Tokens.destructive))
                } else if let stored = property.storedKey, stored != property.key {
                    Text("Notes keep their values under \(stored) until you move them.").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }

            Section {
                Button(role: .destructive, action: delete) {
                    KoreRow(glyph: "Trash", title: "Delete field", tint: Tokens.destructive, glyphTint: Tokens.destructive)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("type-field-delete")
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
            } footer: {
                if property.storedKey != nil {
                    Text("Notes keep the values they have; the type stops showing them.").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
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
        .task(id: property.storedKey) {
            // Only stored options can be in use, under the key the notes hold.
            guard property.hasOptions, let key = property.storedKey else { usage = [:]; return }
            let vault = store.vault, tag = ownTag, paths = store.notes.map(\.path)
            usage = await Task.detached(priority: .userInitiated) { vault.optionUsage(key: key, ofType: tag, among: paths) }.value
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
                Text(TypeKinds.label(kind)).font(.kore(.meta, .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(token: on ? Tokens.accent : Tokens.text))
            .frame(maxWidth: .infinity, minHeight: KoreLayout.rowDouble + Tokens.space2)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: on ? Tokens.accentSoft : Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TypeKinds.label(kind))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("type-kind-\(kind)")
    }

    // MARK: Options (options-list-editor.tsx)

    private func notes(_ n: Int?) -> String {
        guard let n else { return "its notes" }
        return "\(n) \(n == 1 ? "note" : "notes")"
    }

    private var optionsSection: some View {
        Section {
            ForEach(property.options.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: Tokens.space2) {
                        colorMenu(i)
                        TextField("Option", text: Binding(get: { property.options[safe: i] ?? "" }, set: { property.renameOption(at: i, to: $0) }))
                            .font(.kore(.row))
                            .accessibilityIdentifier("type-option-\(i)")
                        Button { deleteOption(i) } label: {
                            KoreIcon(name: "Close", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                                .frame(width: KoreLayout.target, height: KoreLayout.target).contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove option")
                        .accessibilityIdentifier("type-option-remove-\(i)")
                    }
                    if let hint = hint(i) {
                        Text(hint).font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                            .padding(.leading, KoreLayout.target)
                    }
                }
                .frame(minHeight: KoreLayout.rowSingle)
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
            }
            .onMove { property.moveOptions(fromOffsets: $0, toOffset: $1) }
            ForEach(property.removedOptions, id: \.original) { removed in
                removedRow(removed)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .listRowInsets(.koreRow)
            }
            TextField("Add an option", text: $newOption)
                .font(.kore(.row))
                .submitLabel(.done)
                .frame(minHeight: KoreLayout.rowSingle)
                .onSubmit {
                    let option = newOption.trimmingCharacters(in: .whitespaces)
                    if !option.isEmpty, !property.options.contains(option) { property.addOption(option) }
                    newOption = ""
                }
                .accessibilityIdentifier("type-add-option")
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
        } header: { SectionTitle(text: "Options") }
    }

    /// The swatch: tap to pick one of Kore's colours, or Automatic.
    private func colorMenu(_ i: Int) -> some View {
        let text = property.options[safe: i]?.trimmingCharacters(in: .whitespaces) ?? ""
        let picked = property.color(at: i)
        let shown = picked ?? OptionColor.palette(property.options, colors: property.colors)[property.options[safe: i] ?? ""] ?? .gray
        return Menu {
            Button { property.setColor(nil, at: i) } label: {
                if picked == nil { Label("Automatic", image: "Check") } else { Text("Automatic") }
            }
            ForEach(OptionColor.allCases, id: \.self) { color in
                Button { property.setColor(color, at: i) } label: {
                    if picked == color { Label(color.label, image: "Check") } else { Text(color.label) }
                }
            }
        } label: {
            Circle().fill(Color(token: Tokens.optionDot(shown)))
                .frame(width: Tokens.space3, height: Tokens.space3)
                .frame(width: KoreLayout.glyphSlot, height: KoreLayout.target)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Color for \(text.isEmpty ? "option" : text)")
        .accessibilityValue(picked?.label ?? "Automatic")
        .accessibilityIdentifier("type-option-color-\(i)")
    }

    /// What an edited option will do (OptionHint): "was X", "merges into X",
    /// "Already in the list".
    private func hint(_ i: Int) -> String? {
        let name = property.options[safe: i]?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !name.isEmpty else { return nil }
        let earlier = property.options.prefix(i).contains { $0.trimmingCharacters(in: .whitespaces) == name }
        if let stored = property.storedOption(i), stored != name {
            let other = property.options.indices.contains { $0 != i && property.options[$0].trimmingCharacters(in: .whitespaces) == name }
            return other ? "merges into \(name)" : "was \(stored)"
        }
        return earlier ? "Already in the list" : nil
    }

    /// Deleting an option some note uses keeps it, struck through, to say
    /// where its values go; one no note uses just leaves. While the count is
    /// still read, it counts as used.
    private func deleteOption(_ i: Int) {
        let stored = property.storedOption(i)
        let used = stored.map { usage == nil || (usage?[$0] ?? 0) > 0 } ?? false
        property.deleteOption(at: i, inUse: used)
        Haptics.selection()
    }

    private func removedRow(_ removed: RemovedOption) -> some View {
        let count = usage?[removed.original]
        let target = removed.moveTo.flatMap(property.optionNamed(by:))
        let kept = property.options.indices.compactMap { i -> (ref: String, name: String)? in
            let name = property.options[i].trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : (property.optionRef(i), name)
        }
        return HStack(spacing: Tokens.space2) {
            Text(removed.original)
                .font(.kore(.row))
                .strikethrough()
                .foregroundStyle(Color(token: Tokens.textMuted))
                .lineLimit(1)
            Spacer(minLength: Tokens.space2)
            Menu {
                Button("Remove from \(notes(count))") { property.moveRemoved(removed.original, to: nil) }
                ForEach(kept, id: \.ref) { option in
                    Button("Move \(notes(count)) to \(option.name)") { property.moveRemoved(removed.original, to: option.ref) }
                }
            } label: {
                HStack(spacing: Tokens.space1) {
                    Text(target.map { "Move \(notes(count)) to \($0)" } ?? "Remove from \(notes(count))").lineLimit(1)
                    KoreIcon(name: "ChevronDown", size: 14)
                }
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(minHeight: KoreLayout.target)
            }
            .accessibilityIdentifier("type-option-fate-\(removed.original)")
            Button { property.restoreOption(removed.original) } label: {
                Text("Undo").font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: KoreLayout.target)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("type-option-undo-\(removed.original)")
        }
        .frame(minHeight: KoreLayout.rowSingle)
    }

    // MARK: Starting value (starting-value-field.tsx)

    @ViewBuilder private var startingValueSection: some View {
        let kinds = StartingValue.kinds(property.type)
        if !kinds.isEmpty {
            let stored = StartingValue.kind(property.defaultValue)
            let kind = kinds.contains(stored) ? stored : .none
            Section {
                Menu {
                    ForEach([StartingValue.Kind.none] + kinds, id: \.self) { entry in
                        Button { setKind(entry) } label: {
                            if entry == kind { Label(StartingValue.label(entry), image: "Check") } else { Text(StartingValue.label(entry)) }
                        }
                    }
                } label: {
                    KoreRow(title: "Starting value", accessory: .value(StartingValue.label(kind)))
                }
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
                .accessibilityIdentifier("type-starting-value")
                if kind == .fixed { fixedValue }
            } header: { SectionTitle(text: "Starting value") } footer: {
                Text("What a note gets here when it joins #\(ownKey) through Kore.").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
    }

    private func setKind(_ kind: StartingValue.Kind) {
        switch kind {
        case .none: property.defaultValue = nil
        case .fixed: if StartingValue.kind(property.defaultValue) != .fixed || property.defaultValue == nil { property.defaultValue = "" }
        default: property.defaultValue = kind.rawValue
        }
    }

    @ViewBuilder private var fixedValue: some View {
        let value = property.defaultValue ?? ""
        if property.type == "checkbox" {
            choiceRow(value: value, choices: [("true", "Checked"), ("false", "Unchecked")])
        } else if property.hasOptions {
            choiceRow(value: value, choices: property.options.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { ($0, $0) })
        } else if property.type == "date" {
            DatePicker("Fixed value", selection: Binding(get: { Self.day.date(from: value) ?? Date() }, set: { property.defaultValue = Self.day.string(from: $0) }), displayedComponents: .date)
                .font(.kore(.row))
                .frame(minHeight: KoreLayout.rowSingle)
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
                .accessibilityIdentifier("type-starting-fixed")
        } else {
            TextField("Fixed value", text: Binding(get: { value }, set: { property.defaultValue = $0 }))
                .font(.kore(.row))
                .keyboardType(["number", "rating"].contains(property.type) ? .decimalPad : .default)
                .textInputAutocapitalization(.never)
                .frame(minHeight: KoreLayout.rowSingle)
                .listRowBackground(Color(token: Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
                .accessibilityIdentifier("type-starting-fixed")
        }
    }

    private func choiceRow(value: String, choices: [(value: String, label: String)]) -> some View {
        Menu {
            ForEach(choices, id: \.value) { choice in
                Button { property.defaultValue = choice.value } label: {
                    if choice.value == value { Label(choice.label, image: "Check") } else { Text(choice.label) }
                }
            }
        } label: {
            KoreRow(title: "Fixed value", accessory: .value(choices.first { $0.value == value }?.label ?? "Pick a value"))
        }
        .listRowBackground(Color(token: Tokens.surface))
        .listRowSeparator(.hidden)
        .listRowInsets(.koreRow)
        .accessibilityIdentifier("type-starting-fixed")
    }

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    // MARK: The kind's settings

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
                    .font(.kore(.control).monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: KoreLayout.rowSingle)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .listRowInsets(.koreRow)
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
            KoreRow(title: title, trailingView: AnyView(Group {
                if let current { TypeChoiceLabel(choice: current, muted: true) } else {
                    Text("Pick a type").font(.kore(.control)).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }))
        }
        .accessibilityIdentifier("type-field-\(title.lowercased())")
        .listRowBackground(Color(token: Tokens.surface))
        .listRowSeparator(.hidden)
        .listRowInsets(.koreRow)
    }

    private func menuRow(_ title: String, value: String, choices: [String], pick: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(choices, id: \.self) { choice in Button(choice) { pick(choice) } }
        } label: {
            KoreRow(title: title, trailingView: AnyView(HStack(spacing: Tokens.space1) {
                Text(value).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textMuted))
                KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
            }))
        }
        .listRowBackground(Color(token: Tokens.surface))
        .listRowSeparator(.hidden)
        .listRowInsets(.koreRow)
    }

    private func textRow(_ title: String, text: Binding<String>, prompt: String) -> some View {
        HStack {
            Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
            TextField(prompt, text: text)
                .font(.kore(.control))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .frame(minHeight: KoreLayout.rowSingle)
        .listRowBackground(Color(token: Tokens.surface))
        .listRowSeparator(.hidden)
        .listRowInsets(.koreRow)
    }
}

extension OptionColor {
    /// The colour menu's names (OPTION_COLOR_LABELS).
    var label: String {
        switch self {
        case .gray: "Gray"
        case .brown: "Brown"
        case .red: "Red"
        case .orange: "Orange"
        case .amber: "Yellow"
        case .green: "Green"
        case .teal: "Teal"
        case .blue: "Blue"
        case .violet: "Purple"
        case .pink: "Pink"
        }
    }
}

/// A type as Target and Of list it: its icon and display name, no "#".
struct TypeChoiceLabel: View {
    let choice: TypeChoice
    var muted = false

    var body: some View {
        HStack(spacing: Tokens.space2) {
            if let icon = choice.icon, icon.hasPrefix("icon:") {
                KoreIcon(name: "Sym-" + icon.dropFirst(5), size: 18)
            } else if let icon = choice.icon, !icon.isEmpty {
                Text(icon).font(.kore(.row))
            } else if choice.key.isEmpty {
                KoreIcon(name: "Note", size: 18)
            }
            Text(choice.name).font(muted ? .kore(.control) : .kore(.row, .medium))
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
                    .frame(minHeight: KoreLayout.rowSingle)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("type-choice-\(choice.key.isEmpty ? "any" : choice.key)")
                .listRowBackground(Color(token: choice.key == selected ? Tokens.accentSoft : Tokens.surface))
                .listRowSeparator(.hidden)
                .listRowInsets(.koreRow)
            }
        }
        .koreList()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension EdgeInsets {
    /// A list row that is only its content: the row's own minimum height
    /// sets it (KoreRow's 44 or 56), with the card's side padding. The
    /// list's default vertical insets doubled every row here.
    static var koreRow: EdgeInsets { EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.cardPadding) }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
