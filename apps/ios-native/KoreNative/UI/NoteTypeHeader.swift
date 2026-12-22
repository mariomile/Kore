import SwiftUI

/// Under a note's title (vault v2, np1/np2/ph3): one row with the note's
/// types (accent pills), its other frontmatter tags (grey pills) and "+";
/// "Move to <folder>" when a type keeps its notes elsewhere (never moved by
/// itself); then the types' fields in a card, grouped under each type's name
/// when there are two. Empty fields fold behind "N empty", fields agents
/// write behind "N from agents".
struct TypedNoteHeader: View {
    static func plural(_ word: String, _ count: Int) -> String {
        count == 1 || word.hasSuffix("s") ? word : word == "person" ? "people" : word.hasSuffix("y") && !word.hasSuffix("ay") ? String(word.dropLast()) + "ies" : word + "s"
    }

    let model: NoteChromeModel
    let folder: String
    @Environment(VaultStore.self) private var store
    /// Tauri's phone folds a typed note's properties into one line of pills
    /// (note-field-summary.tsx); the title's chevron, or a tap, opens the panel.
    private var open: Bool { model.propertiesOpen }

    var body: some View {
        let types = model.types
        let typed = Set(types.map(\.key))
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if !types.isEmpty && !open {
                summary(types, tags: model.tags.filter { !typed.contains(NoteType.fold($0)) })
            } else if !types.isEmpty || model.tags.contains(where: { !typed.contains(NoteType.fold($0)) }) {
                // A note with no type and no tag keeps a clean page, as Tauri's
                // phone does: types and tags are added from ⋯ (and # on the keyboard bar).
                row(types)
            }
            if let misplaced = NoteType.home(of: types.filter { $0.path != model.path }, outside: folder) {
                moveBar(misplaced)
            }
            if model.isPrivate { privateMark }
            if open {
                if types.isEmpty { NoteFieldList(model: model) } else { TypedFieldsCard(model: model, types: types) }
            }
        }
        .onChange(of: model.titleFold, initial: true) { model.titleFoldChanged() }
    }

    // MARK: Folded summary

    /// The folded line: each type and tag as a tinted `# name` pill, the first
    /// two filled fields, and the chevron that opens the panel.
    private func summary(_ types: [NoteType], tags: [String]) -> some View {
        let tints = [Tokens.accentSoft, Tokens.optionWash(.green), Tokens.optionWash(.orange), Tokens.optionWash(.pink)]
        let previews = Self.previews(types: types, values: model.values)
        // A nested tag by its last part, the row being narrow.
        let names = types.map { $0.name.lowercased() } + tags.map { $0.split(separator: "/").last.map(String.init) ?? $0 }
        return Button {
            model.toggleProperties()
        } label: {
            HStack(spacing: Tokens.space2) {
                FlowLayout(spacing: 6) {
                    ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                        Text("# \(name)")
                            .font(.kore(.secondary, .medium))
                            .foregroundStyle(Color(token: Tokens.text))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color(token: tints[index % tints.count])))
                    }
                    ForEach(previews, id: \.key) { item in preview(item) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !model.foldsFromTitle {
                    KoreIcon(name: "ChevronDown", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier("properties-summary")
        .accessibilityLabel("Properties")
        .accessibilityValue((types.map(\.name) + tags + previews.map(\.text)).joined(separator: ", "))
        .accessibilityHint("Shows the note's properties")
    }

    @ViewBuilder private func preview(_ item: (key: String, kind: String, text: String, colors: [String: String])) -> some View {
        switch item.kind {
        case "status":
            let color = OptionColor.of(item.text, colors: item.colors)
            HStack(spacing: 4) {
                Circle().fill(Color(token: Tokens.optionDot(color))).frame(width: 6, height: 6)
                Text(item.text).lineLimit(1)
            }
            .font(.kore(.secondary, .medium))
            .foregroundStyle(Color(token: Tokens.optionInk(color)))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color(token: Tokens.optionWash(color))))
            .frame(maxWidth: 160, alignment: .leading)
        case "select":
            OptionBadge(option: item.text, colors: item.colors).frame(maxWidth: 160, alignment: .leading)
        default:
            Text(item.text)
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .lineLimit(1)
                .frame(maxWidth: 144, alignment: .leading)
        }
    }

    /// The first two filled fields of the note's types, as the folded line
    /// reads them (a ticked checkbox by its name, a date short).
    static func previews(types: [NoteType], values: [(key: String, value: FrontmatterValue)]) -> [(key: String, kind: String, text: String, colors: [String: String])] {
        var seen = Set<String>()
        var out: [(key: String, kind: String, text: String, colors: [String: String])] = []
        for property in types.flatMap(\.properties) where seen.insert(property.key).inserted {
            let value = values.first { $0.key == property.key }?.value
            let reading = TypeLens.cell(value, property)
            guard !reading.mismatch else { continue }
            if property.type == "checkbox" {
                if reading.checked { out.append((property.key, "checkbox", property.name, [:])) }
            } else if !reading.text.isEmpty {
                let text = ["select", "status"].contains(property.type) ? reading.text : TypeTable.text(value, property.type)
                out.append((property.key, property.type, text.isEmpty ? reading.text : text, property.colors))
            }
            if out.count == 2 { break }
        }
        return out
    }

    // MARK: Type and tag row

    private func row(_ types: [NoteType]) -> some View {
        let typed = Set(types.map(\.key))
        let tags = model.tags.filter { !typed.contains(NoteType.fold($0)) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.space2) {
                ForEach(types) { type in typeMenu(type) }
                ForEach(tags, id: \.self) { tag in
                    Button {
                        NotificationCenter.default.post(name: .koreOpenTag, object: tag)
                    } label: {
                        HStack(spacing: 2) {
                            Text("#").foregroundStyle(Color(token: Tokens.textMuted))
                            Text(tag).lineLimit(1)
                        }
                        .font(.kore(.control, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, Tokens.space3)
                        .padding(.vertical, Tokens.space2)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(PressScaleStyle())
                    .contextMenu {
                        Button(role: .destructive) { model.removeTag(tag) } label: { Label("Remove tag", image: "Close") }
                    }
                    .accessibilityLabel("Tag \(tag)")
                    .accessibilityHint("Shows the notes with this tag")
                    .accessibilityAction(named: "Remove tag") { model.removeTag(tag) }
                }
                Menu {
                    Button { model.present(.types) } label: { Label(types.isEmpty ? "Add a type" : "Add another type", image: "Sym-widget") }
                    Button { model.addTag() } label: { Label("Add tag", image: "Hash") }
                } label: {
                    KoreIcon(name: "Plus", size: 18)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Add a type or a tag")
                if open, !types.isEmpty, !model.foldsFromTitle {
                    Button {
                        model.toggleProperties()
                    } label: {
                        KoreIcon(name: "ChevronDown", size: 16)
                            .rotationEffect(.degrees(180))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityIdentifier("properties-fold")
                    .accessibilityLabel("Hide properties")
                }
            }
        }
        .scrollClipDisabled()
        .accessibilityAction(named: "Hide properties") { if open { model.toggleProperties() } }
    }

    /// A type pill: search or add types, edit the type's fields, open all its notes, remove it.
    private func typeMenu(_ type: NoteType) -> some View {
        let count = store.noteCount(ofType: type.key)
        return Menu {
            Button { model.present(.types) } label: { Label("Search types", image: "Search") }
            Button { model.present(.types) } label: { Label("Add a type", image: "Plus") }
            Button {
                if let definition = store.note(at: type.path) ?? store.vault.summary(of: type.path) { model.openNote(definition) }
            } label: { Label("Edit \(type.name) fields", image: "Sliders") }
            Button {
                NotificationCenter.default.post(name: .koreOpenType, object: type.key)
            } label: { Label("Open all \(count) \(Self.plural(type.name.lowercased(), count))", image: type.symbol ?? "Sym-widget") }
            Divider()
            Button(role: .destructive) {
                model.removeTag(type.tag)
            } label: { Label("Remove \(type.name)", image: "Close") }
        } label: {
            TypePill(type: type).frame(minHeight: 44)
        }
        .accessibilityHint("Type actions")
    }

    // MARK: Move

    private func moveBar(_ type: NoteType) -> some View {
        let home = type.folder(forNew: (((model.path as NSString).lastPathComponent) as NSString).deletingPathExtension)
        let name = store.folderLabel(type.homeFolder ?? home)
        return HStack(spacing: Tokens.space2) {
            KoreIcon(name: type.symbol ?? "Sym-widget", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
            Text(type.summary ?? "A \(type.name.lowercased()).")
                .font(.kore(.control))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .lineLimit(1)
            Spacer(minLength: Tokens.space1)
            Button {
                Haptics.impact(.light)
                model.moveTo(home)
            } label: {
                HStack(spacing: Tokens.space1) {
                    if model.relocating {
                        ProgressView().controlSize(.mini).frame(width: 16, height: 16)
                    } else {
                        KoreIcon(name: "FolderMove", size: 16)
                    }
                    Text("Move to \(name)").lineLimit(1)
                }
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .padding(.horizontal, Tokens.space3)
                .frame(minHeight: 36)
                .background(Capsule().fill(Color(token: Tokens.surface)))
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(model.relocating)
            .accessibilityHint("Moves the note to where \(type.name.lowercased()) notes live")
        }
        .padding(.leading, Tokens.space3)
        .padding(.trailing, Tokens.space1)
        .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
    }

    private var privateMark: some View {
        HStack(spacing: Tokens.space1) {
            KoreIcon(name: "Lock", size: 14).foregroundStyle(Color(token: Tokens.textSecondary))
            Text("Private").foregroundStyle(Color(token: Tokens.text))
        }
        .font(.kore(.secondary, .medium))
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: 32)
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
        .frame(minHeight: 44)
    }
}

/// The types' fields in one card. Folded: empty fields ("N empty") and
/// the bookkeeping agents write, or keys the vault hides from the page
/// ("N from agents"); any other key of the note's own sits after the types'.
struct TypedFieldsCard: View {
    let model: NoteChromeModel
    let types: [NoteType]
    @State private var showEmpty = false
    @State private var showAgents = false
    @State private var renaming: NoteField?

    /// Keys agents write for their own bookkeeping (cyber-brain, connectors).
    static let agentKeys: Set<String> = ["created", "updated", "created_by", "updated_by", "createdBy", "updatedBy", "agent", "source", "session", "model", "confidence", "origin", "imported", "synced", "granola_id", "readwise_id", "url_hash"]

    var body: some View {
        let fields = model.fields
        let typedKeys = Set(types.flatMap(\.properties).map(\.key))
        let loose = fields.filter { !typedKeys.contains($0.key) }
        let agentLoose = loose.filter { Self.agentKeys.contains($0.key) }
        let ownLoose = loose.filter { !Self.agentKeys.contains($0.key) }
        let empty = fields.filter { typedKeys.contains($0.key) && $0.isEmpty && $0.kind != .checkbox }
        let groups = types.indices.map { index in
            (type: types[index], rows: types[index].properties.compactMap { property in fields.first { $0.key == property.key } }
                .filter { showEmpty || !$0.isEmpty || $0.kind == .checkbox }
                // A key two types share shows once, under the first.
                .filter { field in !types.prefix(index).contains { $0.properties.contains { $0.key == field.key } } })
        }.filter { !$0.rows.isEmpty }
        let hasCard = !groups.isEmpty || !ownLoose.isEmpty || (showAgents && !agentLoose.isEmpty)
        VStack(alignment: .leading, spacing: Tokens.space1) {
            // Every field empty and folded away: no card, only the footer.
            if hasCard {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(groups.enumerated()), id: \.element.type.id) { index, group in
                        if types.count > 1 {
                            HStack(spacing: Tokens.space1) {
                                KoreIcon(name: group.type.symbol ?? "Sym-widget", size: 14)
                                Text(group.type.name)
                            }
                            .font(.kore(.secondary, .medium))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .padding(.top, index == 0 ? 0 : Tokens.space3)
                            .padding(.bottom, Tokens.space1)
                        }
                        ForEach(group.rows) { row($0) }
                    }
                    if !ownLoose.isEmpty {
                        ForEach(ownLoose) { row($0) }
                    }
                    if showAgents {
                        ForEach(agentLoose) { row($0) }
                    }
                }
                .padding(.horizontal, Tokens.space4)
                .padding(.vertical, Tokens.space3)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl * 1.25, style: .continuous).fill(Color(token: Tokens.surface)))
            }
            // Tauri's footer: Add a property, then the folds. A fold opens in
            // one step, the text below moving with it (an animated card
            // would grow over the text first).
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space1) {
                    fold("Add a property", icon: "Plus", turned: false) { model.present(.addProperty) }
                        .accessibilityIdentifier("add-property")
                    if !empty.isEmpty {
                        fold(showEmpty ? "Hide empty" : "\(empty.count) empty", icon: "ChevronRight", turned: showEmpty) {
                            showEmpty.toggle()
                        }
                    }
                    if !agentLoose.isEmpty {
                        fold(showAgents ? "Hide agent fields" : "\(agentLoose.count) from agents", icon: "Bot", turned: false) {
                            showAgents.toggle()
                        }
                    }
                }
            }
            .scrollClipDisabled()
            // With no card above it, the footer starts on the text's own edge.
            .padding(.leading, hasCard ? 0 : -Tokens.space2)
        }
        .renamesProperty($renaming, model: model)
    }

    private func row(_ field: NoteField) -> some View {
        HStack(alignment: .top, spacing: Tokens.space3) {
            PropertyLabelMenu(field: field, model: model, renaming: $renaming) {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: field.icon, size: 16)
                    Text(field.name).lineLimit(1)
                }
                .font(.kore(.control))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .frame(width: NoteFieldList.labelWidth, height: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            Button { tap(field) } label: {
                PropertyValue(field: field)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(field.name), \(field.isEmpty ? "empty" : field.display)")
            .accessibilityHint(field.kind == .checkbox ? "Toggles" : "Edits the property")
        }
    }

    private func fold(_ title: String, icon: String, turned: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: icon, size: 16).rotationEffect(.degrees(turned ? 90 : 0))
                Text(title)
            }
            .font(.kore(.control, .medium))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(.horizontal, Tokens.space2)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }

    private func tap(_ field: NoteField) {
        if field.kind == .checkbox {
            Haptics.impact(.light)
            model.set(field.key, .bool(!(field.value == .bool(true))))
        } else {
            model.present(.properties(field.key))
        }
    }
}

/// Search types, add one: every type of the vault; a tap adds it to the note's tags.
struct TypePickerSheet: View {
    let model: NoteChromeModel
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            let carried = Set(model.tags.map(NoteType.fold))
            let shown = store.types.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.tag.localizedStandardContains(query) }
            List {
                ForEach(shown) { type in
                    let has = carried.contains(type.key)
                    Button {
                        guard !has else { return }
                        Haptics.impact(.light)
                        let fields = store.vault.startingFields(for: type.tag, members: store.members(of: type.key))
                        model.edit { NoteText.joining($0, tag: type.tag, fields: fields) }
                        dismiss()
                    } label: {
                        HStack(spacing: Tokens.space3) {
                            KoreGlyph(name: type.symbol ?? "Sym-widget")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(type.name).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                                Text("\(type.properties.count) fields" + (type.homeFolder.map { " · in \($0)" } ?? ""))
                                    .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                            }
                            Spacer()
                            if has { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color(token: has ? Tokens.accentSoft : Tokens.surface))
                }
            }
            .koreList()
            .overlay {
                if store.types.isEmpty {
                    EmptyState(title: "No types yet", icon: "Sym-widget", message: "A type is a tag with fields, like Person or Project. Make one in Kore on the Mac, or ask Chat.")
                }
            }
            .navigationTitle("Types")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search types")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension NoteChromeModel {
    /// Folds the note's properties to their line of pills, or opens them.
    func toggleProperties() {
        Haptics.selection()
        withAnimation(Animation.koreSmooth.reduced(UIAccessibility.isReduceMotionEnabled)) { propertiesFolded = propertiesOpen }
    }
}
