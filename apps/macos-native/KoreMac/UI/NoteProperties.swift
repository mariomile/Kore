import SwiftUI

/// The open note's tags and properties under its title, as Tauri's
/// note-field-list: the Tags row, the fields its types declare, then the
/// loose keys of its frontmatter, all at one pitch. Every row is an icon for
/// its kind, its name, and its value edited in place; empty fields fold behind
/// one quiet "N empty" toggle, and "Add a property" sits beside it. Each
/// edit goes through the live editor, so the text, the caret and the save
/// loop stay one.
struct NoteProperties: View {
    let path: String
    let text: String
    /// The editor holding the note when it is not the open page's (a type
    /// table's peek): edits go through it.
    var handle: EditorHandle?
    /// Whether the pointer is on the title (reveals "Add tag").
    var reveal: Bool
    /// A bare note keeps the hidden "Add tag" row's height under the title.
    /// Under a `# ` heading inside the text nothing points at it, so it takes
    /// no room there (it would swallow clicks between the title and the
    /// body) until ••• > Add a property asks for it.
    var holdsRoom: Bool
    /// The tags of a file outside the vault, which the vault's list has not.
    var ownTags: [String]?
    @State private var hoveringAdd = false
    /// The note whose folded fields are open: another note folds them again.
    @State private var unfoldedOn: String?
    @State private var adding = false
    @State private var addingTag = false
    /// Fields emptied or added by hand while the note is open, with their
    /// kind: they fold with the empty ones at the next fold, not under the
    /// pointer or the keyboard, and till then stay the row they were.
    @State private var emptied: [String: String] = [:]
    /// The value the keyboard is sent to, and the way back to the note.
    @State private var cursor: PropertyCursor?
    /// Set while the keyboard moved last: where the pointer stood then.
    @State private var rest: PointerRest?
    @State private var home = PropertyHome()
    private var prefs: PropertyPanelPrefs { .shared }
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    /// The Tags row's place in the keyboard's order; no field can take the key.
    private static let tagsKey = "tags"

    init(path: String, text: String, handle: EditorHandle? = nil, reveal: Bool = true, holdsRoom: Bool = true, ownTags: [String]? = nil, unfolded: Bool = false) {
        self.path = path
        self.text = text
        self.handle = handle
        self.reveal = reveal
        self.holdsRoom = holdsRoom
        self.ownTags = ownTags
        _unfoldedOn = State(initialValue: unfolded ? path : nil)
    }

    var body: some View {
        let types = store.types(of: path)
        let lines = PropertyLine.lines(values: NoteText.frontmatterValues(text), types: types, kept: emptied)
        let tags = ownTags ?? store.noteTags[path] ?? []
        let root = store.vault.root
        let hidden = prefs.hidden(in: root)
        let unfolded = unfoldedOn == path
        let fold = PropertyLine.fold(lines, hidden: hidden, kept: Set(emptied.keys))
        let shown = unfolded ? lines : fold.shown
        let order = [Self.tagsKey] + shown.filter { !PropertyLine.readOnly.contains($0.type) }.map(\.key)
        ZStack(alignment: .topLeading) {
            if tags.isEmpty, lines.isEmpty, !holdsRoom, !adding {
                Color.clear.frame(height: 0)
            } else if tags.isEmpty, lines.isEmpty {
                // A plain note stays a title and a body: a quiet "Add tag"
                // shows while the pointer is on the title, holding its height
                // so the body never shifts (Tauri's bare properties).
                HStack(spacing: MacTokens.space1) {
                    TagAdder(carried: tags, label: "Add tag", picking: $addingTag, add: addTag)
                    addButton(types: types)
                }
                .opacity(reveal || hoveringAdd || adding || addingTag ? 1 : 0.001)
                .onPointer { hoveringAdd = $0 }
            } else if prefs.isFolded(path) {
                // The whole panel folded to one quiet line (••• > Hide
                // properties, or its own toggle): the note reads as text.
                GhostAction(icon: "ChevronDown", title: Self.count(lines.count + (tags.isEmpty ? 0 : 1)), turned: true) {
                    PageFold.perform { prefs.toggleFold(path) }
                }
                .accessibilityLabel("Show properties")
                .padding(.bottom, MacTokens.space2)
                .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    PropertyRowView(icon: "Hash", name: "Tags", menu: []) {
                        TagsValue(tags: tags, keyboard: keyboard(Self.tagsKey, in: order), add: addTag, remove: removeTag)
                    }
                    ForEach(shown) { line in
                        row(line, hidden: hidden.contains(line.key), root: root, keyboard: keyboard(line.key, in: order))
                    }
                    HStack(spacing: MacTokens.space1) {
                        addButton(types: types)
                        if let label = fold.label {
                            GhostAction(icon: "ChevronDown", title: unfolded ? "Show less" : label, turned: !unfolded) {
                                PageFold.perform { unfoldedOn = unfolded ? nil : path; emptied = [:] }
                            }
                        }
                        GhostAction(icon: "EyeClosed", title: "Hide properties") { PageFold.perform { prefs.toggleFold(path) } }
                    }
                    .padding(.top, MacTokens.space1)
                }
                .padding(.bottom, MacTokens.space2)
                .background(PropertyHomeView(home: home))
                // The last line rides with the text below it, on its spring.
                .animation(MacTokens.reduceMotion ? nil : MacTokens.smooth, value: unfolded)
                .transition(.opacity)
            }
        }
        // The panel's height is the page's to move (`PageFold`): in here the
        // rows and the folded line only fade into each other, and nothing
        // around the panel animates it.
        .animation(MacTokens.smooth, value: prefs.isFolded(path))
        .transaction { $0.animation = nil }
        // Tauri or another device may have hidden a field meanwhile.
        .onChange(of: store.revision) { prefs.reload(root) }
        // ••• > Add a property: the form opens here, under the title.
        .onChange(of: session.addingPropertyOn, initial: true) { _, on in
            guard on == path else { return }
            session.addingPropertyOn = nil
            if prefs.isFolded(path) { PageFold.perform { prefs.toggleFold(path) } }
            adding = true
        }
    }

    /// "14 properties": the folded panel's line.
    static func count(_ n: Int) -> String { n == 1 ? "1 property" : "\(n) properties" }

    private func keyboard(_ key: String, in order: [String]) -> PropertyKeyboard {
        func send(to key: String) { cursor = PropertyCursor(key: key, asked: (cursor?.asked ?? 0) + 1) }
        func lead() { rest = PointerRest() }
        func move(_ step: PropertyStep) {
            lead()
            switch PropertyCursor.step(step, from: key, in: order) {
            case .value(let next): send(to: next)
            case .note: home.takeKeyboard()
            case .stay: break
            }
        }
        return PropertyKeyboard(asked: cursor?.key == key ? cursor?.asked ?? 0 : 0, leads: rest != nil,
                                take: { send(to: key) }, step: move, lead: lead, point: { if rest?.moved() == true { rest = nil } })
    }

    private func row(_ line: PropertyLine, hidden: Bool, root: URL, keyboard: PropertyKeyboard) -> some View {
        let clear: () -> Void = {
            PropertyDraft.open?.drop()
            set(line.key, line.type, nil)
        }
        var menu = [PropertyMenuItem(icon: hidden ? "Eye" : "EyeClosed", title: hidden ? "Show in notes" : "Hide in notes") {
            prefs.setHidden(line.key, !hidden, in: root)
        }]
        if !line.typed { menu.append(PropertyMenuItem(icon: "Trash", title: "Remove property", action: clear)) }
        else if !line.isEmpty { menu.append(PropertyMenuItem(icon: "Close", title: "Clear value", action: clear)) }
        return PropertyRowView(icon: PropertyKindIcons.of(line.type), name: line.name, menu: menu) {
            PropertyValue(line: line, keyboard: keyboard) { set(line.key, line.type, $0) }
        }
        .opacity(hidden ? 0.6 : 1)
    }

    private func addButton(types: [NoteType]) -> some View {
        GhostAction(icon: "Plus", title: "Add a property") { adding = true }
            .popover(isPresented: $adding, arrowEdge: .bottom) {
                AddPropertyForm(typeName: types.first.map { "#" + $0.tag }) { name, kind in
                    adding = false
                    addProperty(name: name, kind: kind, type: types.first)
                }
                .cardKeys { adding = false }
            }
    }

    private func addTag(_ tag: String) { rewrite { NoteText.addingTag($0, tag: tag) } }
    private func removeTag(_ tag: String) { rewrite { NoteText.removingTag($0, tag: tag) } }

    /// Writes one key through the open editor; the file itself when the
    /// panel outlives its editor for a frame.
    private func set(_ key: String, _ kind: String, _ value: FrontmatterValue?) {
        if value?.text.isEmpty ?? true { emptied[key] = kind }
        rewrite { NoteText.settingProperty($0, key: key, value: value) }
    }

    /// One change to the note's text: through the open editor, or the file.
    private func rewrite(_ change: @escaping (String) -> String?) {
        if let handle = handle ?? session.liveEditor(of: path) {
            handle.rewrite { change($0) ?? $0 }
            return
        }
        let vault = store.vault
        guard let text = try? vault.read(path), let next = change(text), next != text,
              (try? vault.save(next, to: path, base: text)) != nil else { return }
        store.noteChangedOnDisk(path)
    }

    /// A typed note's new field joins its type's schema (Tauri's
    /// addTagProperty), so every note of the type gets it; a note with no
    /// type gets a loose key. Either way the new, empty field shows at once.
    private func addProperty(name: String, kind: String, type: NoteType?) {
        let key = NoteField.key(for: name)
        guard !key.isEmpty, !NoteField.reserved.contains(key) else { return }
        unfoldedOn = path
        if let type {
            var definition = store.vault.typeDefinition(type.tag)
            guard !definition.properties.contains(where: { $0.key == key }) else { return }
            definition.properties.append(TypeProperty(name: name.trimmingCharacters(in: .whitespaces), key: key, type: kind))
            guard (try? store.vault.save(definition)) != nil else { return }
            store.noteChangedOnDisk(definition.path)
            Task { await store.reloadTypes() }
        } else {
            set(key, kind, kind == "checkbox" ? .bool(false) : .string(""))
        }
    }
}

// MARK: The rows

/// One field as the panel lists it: declared by a type, or a loose key whose
/// kind is read from its value (core's inferred property types).
struct PropertyLine: Identifiable, Equatable {
    let key: String
    let name: String
    /// Kore's property type (`text`, `select`, `relations`…).
    var type: String
    let value: FrontmatterValue?
    /// Declared by one of the note's types.
    let typed: Bool
    var options: [String] = []
    var colors: [String: String] = [:]
    /// A relation's type: its picker lists only that type's notes.
    var target: String?
    var id: String { key }

    static let readOnly: Set<String> = ["rollup", "reverse", "formula", "created", "updated"]

    /// What it is emptied to: nothing when its type declares it, its bare key
    /// when only the note does, so the row stays to be filled in again.
    var emptied: FrontmatterValue? {
        typed ? nil : ["multiselect", "relations"].contains(type) ? .list([]) : .string("")
    }

    /// What it holds, one by one: its options or its links.
    var items: [String] { value?.items.filter { !$0.isEmpty } ?? [] }

    /// Nothing to read. Checkboxes never count: unchecked is an answer.
    var isEmpty: Bool {
        guard type != "checkbox" else { return false }
        guard let value else { return true }
        return value.items.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// What the panel lists folded, and its toggle's label (note-field-list
    /// foldFields): empty fields and the fields the vault hides fold away,
    /// `3 empty`, `2 hidden` or `5 more` for both; nil when nothing folds.
    /// The empty fields in `kept` stay.
    static func fold(_ lines: [PropertyLine], hidden: Set<String>, kept: Set<String> = []) -> (shown: [PropertyLine], label: String?) {
        var empty = 0, hiddenCount = 0
        var shown: [PropertyLine] = []
        for line in lines {
            if hidden.contains(line.key) { hiddenCount += 1 } else if line.isEmpty, !kept.contains(line.key) { empty += 1 } else { shown.append(line) }
        }
        let label = empty + hiddenCount == 0 ? nil
            : hiddenCount == 0 ? "\(empty) empty"
            : empty == 0 ? "\(hiddenCount) hidden"
            : "\(empty + hiddenCount) more"
        return (shown, label)
    }

    /// The type's fields (each once, the first type's), then the loose keys.
    /// An empty loose key has no kind to read: it is the one in `kept`.
    static func lines(values: [(key: String, value: FrontmatterValue)], types: [NoteType], kept: [String: String] = [:]) -> [PropertyLine] {
        let stored = Dictionary(values.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        var lines: [PropertyLine] = []
        for property in types.flatMap(\.properties) where !NoteField.reserved.contains(property.key) && !lines.contains(where: { $0.key == property.key }) {
            lines.append(PropertyLine(key: property.key, name: property.name, type: property.type, value: stored[property.key],
                                      typed: true, options: property.options, colors: property.shownColors, target: property.target))
        }
        let rest = values.filter { entry in !lines.contains { $0.key == entry.key } }
        for field in NoteField.fields(values: rest, schemas: []) {
            lines.append(PropertyLine(key: field.key, name: field.name, type: field.isEmpty ? kept[field.key] ?? kindName(field.kind) : kindName(field.kind),
                                      value: field.value, typed: false))
        }
        return lines
    }

    private static func kindName(_ kind: NoteField.Kind) -> String {
        switch kind {
        case .text: "text"
        case .number: "number"
        case .checkbox: "checkbox"
        case .date: "date"
        case .select: "select"
        case .multiselect: "multiselect"
        case .rating: "rating"
        case .relation: "relation"
        case .relations: "relations"
        }
    }
}

/// One entry of a field's name menu.
struct PropertyMenuItem: Identifiable {
    let icon: String
    let title: String
    let action: () -> Void
    var id: String { title }
}

/// A row: the kind's glyph and the field's name (a menu when the field can be
/// cleared or removed), then its value.
private struct PropertyRowView<Value: View>: View {
    let icon: String
    let name: String
    let menu: [PropertyMenuItem]
    @ViewBuilder let value: () -> Value
    @State private var hovering = false

    private static var labelWidth: CGFloat { 128 }
    private static var labelInset: CGFloat { 6 }
    private static var iconSize: CGFloat { 14 }
    private static var nameWidth: CGFloat { labelWidth - 2 * labelInset - iconSize - MacTokens.space2 }

    var body: some View {
        // Top-aligned: a value that wraps grows down while its name stays on
        // the first line; one-line values centre in the same row.
        HStack(alignment: .top, spacing: MacTokens.space2) {
            label
                .frame(width: Self.labelWidth, alignment: .leading)
            value()
                .frame(maxWidth: .infinity, minHeight: PropertyRowMetrics.height, alignment: .leading)
        }
        .font(MacTokens.row)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var label: some View {
        let face = HStack(spacing: MacTokens.space2) {
            KoreIcon(name: icon, size: Self.iconSize).foregroundStyle(MacTokens.textMuted)
            // Cut before the value: at its own width a long name ran over it.
            WidthCap(width: Self.nameWidth) { Text(name).lineLimit(1).truncationMode(.tail) }
        }
        .help(name)
        .foregroundStyle(hovering && !menu.isEmpty ? MacTokens.text : MacTokens.textSecondary)
        .padding(.horizontal, Self.labelInset)
        .frame(minHeight: PropertyRowMetrics.height)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)
            .fill(hovering && !menu.isEmpty ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
        if !menu.isEmpty {
            Menu {
                ForEach(menu) { item in
                    Button(action: item.action) { Label { Text(item.title) } icon: { KoreIcon(name: item.icon, size: 14) } }
                }
            } label: { face }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .onPointer { hovering = $0 }
        } else {
            face.fixedSize()
        }
    }
}

/// The quiet ghost actions under the fields: Add a property, N empty.
private struct GhostAction: View {
    let icon: String
    let title: String
    /// The fold chevron points right while the fields are folded.
    var turned = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: icon, size: 14).rotationEffect(.degrees(turned ? -90 : 0))
                Text(title)
            }
            .font(MacTokens.row)
            .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
            .padding(.horizontal, 6)
            .frame(minHeight: 28)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .animation(MacTokens.snappy, value: turned)
    }
}

extension NoteProperties {
    static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// Tauri's AddPropertyPopover: a name and a kind. On a typed note the
/// field joins the type (named in the placeholder).
private struct AddPropertyForm: View {
    let typeName: String?
    let add: (String, String) -> Void
    @State private var name = ""
    @State private var kind = "text"
    @FocusState private var focused: Bool

    private static let kinds: [(String, String)] = [
        ("text", "Text"), ("number", "Number"), ("checkbox", "Checkbox"), ("date", "Date"),
        ("select", "Select"), ("multiselect", "Multi-select"), ("status", "Status"), ("relation", "Relation"),
        ("relations", "Relations"), ("url", "URL"), ("email", "Email"), ("rating", "Rating"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            TextField(typeName.map { "New \($0) property" } ?? "Property name", text: $name)
                .textFieldStyle(.plain)
                .font(MacTokens.row)
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surfaceHover))
                .focused($focused)
                .onSubmit(submit)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 2) {
                ForEach(Self.kinds, id: \.0) { entry in
                    // Typeless notes keep a value in the file, so only kinds a loose key can hold.
                    if typeName != nil || ["text", "number", "checkbox", "date"].contains(entry.0) {
                        KindOption(icon: PropertyKindIcons.of(entry.0), label: entry.1, picked: kind == entry.0) { kind = entry.0 }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Add", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(NoteField.key(for: name).isEmpty)
            }
        }
        .popoverCard(width: 280)
        .onAppear { focused = true }
    }

    private func submit() {
        guard !NoteField.key(for: name).isEmpty else { return }
        add(name, kind)
    }
}

private struct KindOption: View {
    let icon: String
    let label: String
    let picked: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: icon, size: 14).foregroundStyle(picked ? MacTokens.accent : MacTokens.textMuted)
                Text(label).foregroundStyle(MacTokens.text)
                Spacer(minLength: 0)
            }
            .font(MacTokens.row)
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)
                .fill(picked ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}

/// A property's value as Kore shows it: tags as tag chips, a select in its
/// colour, a [[link]] as a link, a date in words, a yes/no as a box.
struct PropertyDisplay: View {
    let value: FrontmatterValue
    let field: SchemaProperty?
    let key: String
    @Environment(MacSession.self) private var session

    static func label(_ key: String) -> String { key.prefix(1).uppercased() + key.dropFirst() }

    var body: some View {
        switch value {
        case .bool(let on):
            ZStack {
                Circle().strokeBorder(on ? .clear : MacTokens.textSecondary, lineWidth: 1.25)
                if on { Circle().fill(MacTokens.accentFill); KoreIcon(name: "Check", size: 10).foregroundStyle(MacTokens.textOnAccent) }
            }
            .frame(width: 14, height: 14)
        case .list(let items) where key == "tags":
            chips(items.map { "#" + $0 })
        case .list(let items):
            if field.map({ ["select", "multiselect", "status"].contains($0.type) }) == true {
                ChipFlow(spacing: MacTokens.space1) { ForEach(items, id: \.self) { OptionBadge(option: $0, colors: field?.colors ?? [:]) } }
            } else {
                Text(items.joined(separator: ", ")).foregroundStyle(MacTokens.text).lineLimit(2)
            }
        case .string(let text) where key == "tags":
            chips(text.split(separator: ",").map { "#" + $0.trimmingCharacters(in: .whitespaces) })
        case .string(let text):
            if let field, ["select", "status"].contains(field.type), !text.isEmpty {
                OptionBadge(option: text, colors: field.colors)
            } else if text.hasPrefix("[["), text.hasSuffix("]]") {
                let target = String(text.dropFirst(2).dropLast(2)).components(separatedBy: "|")
                Button { session.openLink(target[0]) } label: {
                    Text(target.last ?? target[0]).foregroundStyle(MacTokens.accent).lineLimit(1)
                }
                .buttonStyle(.korePlain)
            } else if let day = Self.isoDay.date(from: text) {
                Text(day.formatted(.dateTime.day().month(.abbreviated).year())).foregroundStyle(MacTokens.text)
            } else {
                Text(text).foregroundStyle(MacTokens.text).lineLimit(3).textSelection(.enabled)
            }
        case .number:
            Text(value.text).foregroundStyle(MacTokens.text).monospacedDigit()
        }
    }

    private func chips(_ tags: [String]) -> some View {
        ChipFlow(spacing: MacTokens.space1) {
            ForEach(tags, id: \.self) { tag in
                Text(tag).font(MacTokens.control).foregroundStyle(MacTokens.accentSoftText)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.accentSoft))
            }
        }
    }

    private static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// A row in a picker list: a title and a muted trailing label.
struct PickRow: View {
    let title: String
    var trailing: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                if let trailing { Text(trailing).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1) }
            }
            .frame(minHeight: MacTokens.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .opacity(hovering ? 0.8 : 1)
        .onPointer { hovering = $0 }
    }
}
