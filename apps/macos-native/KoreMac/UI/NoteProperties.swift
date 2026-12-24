import SwiftUI

/// The open note's tags and properties under its title, as Tauri's
/// note-field-list: the Tags row, then the filled fields its types declare,
/// all at one pitch. Every row is an icon for its kind, its name, and its
/// value edited in place. One quiet line under them opens the rest, "3 empty"
/// and "3 not in Person" (FieldGroups), and "Add a property" ends the panel.
/// Each edit goes through the live editor, so the text, the caret and the
/// save loop stay one.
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
    /// What is open, for the note it was opened on.
    @State private var kept: PropertyPanelState
    @State private var adding = false
    @State private var addingTag = false
    /// The field that just joined the type: its row is washed for a moment.
    @State private var landed: String?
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
        _kept = State(initialValue: PropertyPanelState(path: path, unfolded: unfolded, looseOpen: unfolded))
    }

    /// Another note starts folded, with nothing held in place.
    private var panel: PropertyPanelState {
        get { kept.path == path ? kept : PropertyPanelState(path: path) }
        nonmutating set { kept = newValue }
    }

    var body: some View {
        let types = store.types(of: path)
        let panel = panel
        let lines = PropertyLine.lines(values: NoteText.frontmatterValues(text), types: types, kept: panel.kinds)
        let tags = ownTags ?? store.noteTags[path] ?? []
        let hidden = store.hiddenFields
        let groups = FieldGroups(lines, types: types, hidden: hidden, emptied: panel.emptied, filled: panel.filled)
        let listed = groups.shown + (panel.unfolded ? groups.folded : []) + (panel.looseOpen ? groups.loose : [])
        let order = [Self.tagsKey] + listed.filter { !PropertyLine.readOnly.contains($0.type) }.map(\.key)
        ZStack(alignment: .topLeading) {
            if tags.isEmpty, lines.isEmpty, !holdsRoom, !adding {
                Color.clear.frame(height: 0)
            } else if tags.isEmpty, lines.isEmpty {
                // A plain note stays a title and a body: a quiet "Add tag"
                // shows while the pointer is on the title, holding its height
                // so the body never shifts (Tauri's bare properties).
                HStack(spacing: MacTokens.space1) {
                    TagAdder(carried: tags, label: "Add tag", picking: $addingTag, add: addTag)
                    addButton(types: types, lines: [])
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
                    ForEach(groups.shown) { line in
                        row(line, types: types, hidden: hidden, keyboard: keyboard(line.key, in: order), folded: false)
                    }
                    if groups.foldedLabel != nil || groups.looseLabel != nil {
                        HStack(spacing: MacTokens.space2) {
                            if let label = groups.foldedLabel {
                                foldToggle(label, open: panel.unfolded) { self.panel.toggleFolded() }
                            }
                            if let label = groups.looseLabel {
                                foldToggle(label, open: panel.looseOpen) { self.panel.looseOpen.toggle() }
                            }
                        }
                    }
                    if panel.unfolded {
                        ForEach(groups.folded) { line in
                            row(line, types: types, hidden: hidden, keyboard: keyboard(line.key, in: order), folded: true)
                        }
                    }
                    if panel.looseOpen {
                        ForEach(groups.loose) { line in looseRow(line, types: types, hidden: hidden, keyboard: keyboard(line.key, in: order)) }
                    }
                    HStack(spacing: MacTokens.space1) {
                        addButton(types: types, lines: lines)
                        GhostAction(icon: "EyeClosed", title: "Hide properties") { PageFold.perform { prefs.toggleFold(path) } }
                    }
                    .padding(.top, MacTokens.space1)
                }
                .padding(.bottom, MacTokens.space2)
                .background(PropertyHomeView(home: home))
                // The last line rides with the text below it, on its spring.
                .animation(MacTokens.reduceMotion ? nil : MacTokens.smooth, value: [panel.unfolded, panel.looseOpen])
                .transition(.opacity)
            }
        }
        // The panel's height is the page's to move (`PageFold`): in here the
        // rows and the folded line only fade into each other, and nothing
        // around the panel animates it.
        .animation(MacTokens.smooth, value: prefs.isFolded(path))
        .transaction { $0.animation = nil }
        // Tauri or another device may have hidden a field meanwhile.
        .onChange(of: store.revision) { store.reloadHiddenFields() }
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

    private var actions: NoteFieldActions { NoteFieldActions(path: path, handle: handle, store: store, session: session) }

    private func foldToggle(_ label: String, open: Bool, change: @escaping () -> Void) -> some View {
        GhostAction(icon: "ChevronDown", title: label, ink: MacTokens.textSecondary, turned: !open) { PageFold.perform(.header, change) }
            .accessibilityValue(open ? "Open" : "Closed")
    }

    /// Writes a field's value; its row stays where it is and as it is.
    private func write(_ value: FrontmatterValue?, to line: PropertyLine, folded: Bool = false) {
        panel.wrote(value, to: line.key, kind: line.type, folded: folded)
        actions.set(line.key, value)
    }

    /// A field of the note's types, or of a note that has none.
    private func row(_ line: PropertyLine, types: [NoteType], hidden: HiddenNoteFields, keyboard: PropertyKeyboard, folded: Bool) -> some View {
        let offers = FieldAction.all(for: line, types: types, hidden: hidden)
        return PropertyRowView(icon: PropertyKindIcons.of(line.type), name: line.name, menu: offers.map { item($0, for: line, folded: folded) },
                               washed: landed == line.key) {
            PropertyValue(line: line, keyboard: keyboard) { write($0, to: line, folded: folded) }
        }
        .opacity(hidden.hides(line.key, of: line.owner) ? 0.6 : 1)
    }

    /// A field only this note has: in a quieter ink, with a "+" that adds it
    /// to the type.
    private func looseRow(_ line: PropertyLine, types: [NoteType], hidden: HiddenNoteFields, keyboard: PropertyKeyboard) -> some View {
        let offers = FieldAction.all(for: line, types: types, hidden: hidden)
        let join = offers.first { if case .join = $0.kind { true } else { false } }
        return PropertyRowView(icon: PropertyKindIcons.of(line.type), name: line.name, menu: offers.map { item($0, for: line) },
                               trailing: join.map { item($0, for: line) }) {
            PropertyValue(line: line, keyboard: keyboard) { write($0, to: line) }
        }
        .environment(\.quietPropertyValue, true)
    }

    /// What a field offers, as its menu lists it.
    private func item(_ action: FieldAction, for line: PropertyLine, folded: Bool = false) -> PropertyMenuItem {
        switch action.kind {
        case .hide(let type):
            PropertyMenuItem(icon: "EyeClosed", title: action.title) {
                panel.filled.remove(line.key)
                actions.hide(line, in: type, notice: action.hiddenNotice(line.name))
            }
        case .show(let type):
            PropertyMenuItem(icon: "Eye", title: action.title) {
                panel.filled.remove(line.key)
                actions.show(line, in: type)
            }
        case .join(let type): PropertyMenuItem(icon: "Plus", title: action.title) { join(line, to: type) }
        case .taken: PropertyMenuItem(icon: "Plus", title: action.title, action: nil)
        case .clear:
            PropertyMenuItem(icon: "Close", title: action.title) {
                PropertyDraft.open?.drop()
                write(line.emptied, to: line, folded: folded)
            }
        case .remove:
            PropertyMenuItem(icon: "Trash", title: action.title) {
                PropertyDraft.open?.drop()
                actions.remove(line)
            }
        }
    }

    private func addButton(types: [NoteType], lines: [PropertyLine]) -> some View {
        let type = types.first
        let taken = type?.fieldNames ?? lines.map(\.key)
        let found = lines.filter { $0.owner == nil && type?.joining($0.key) == .offered }
        return GhostAction(icon: "Plus", title: "Add a property") { adding = true }
            .popover(isPresented: $adding, arrowEdge: .bottom) {
                AddPropertyForm(type: type, taken: taken, found: found) { name, kind in
                    adding = false
                    addProperty(name: name, kind: kind, type: type)
                } join: { line in
                    adding = false
                    if let type { join(line, to: type) }
                }
                .cardKeys { adding = false }
            }
    }

    private func addTag(_ tag: String) { actions.rewrite { NoteText.addingTag($0, tag: tag) } }
    private func removeTag(_ tag: String) { actions.rewrite { NoteText.removingTag($0, tag: tag) } }

    /// The note's own field becomes one of the type's, words being typed in it included.
    private func join(_ line: PropertyLine, to type: NoteType) {
        PropertyDraft.open?.write()
        if line.isBlank { panel.emptied.insert(line.key) }
        Task { if await actions.join(line.key, to: type) { land(line.key) } }
    }

    /// A typed note's new field joins its type's schema (Tauri's
    /// addTagProperty), so every note of the type gets it; a note with no
    /// type gets a loose key. Either way the new, empty field shows at once.
    private func addProperty(name: String, kind: String, type: NoteType?) {
        let key = NoteField.key(for: name)
        if let type {
            panel.emptied.insert(key)
            let property = TypeProperty(name: name.trimmingCharacters(in: .whitespaces), key: key, type: kind)
            Task { if await actions.add(property, to: type) { land(key) } }
        } else {
            let line = PropertyLine(key: key, name: name, type: kind, value: nil, owner: nil)
            write(kind == "checkbox" ? .bool(false) : line.emptied, to: line)
        }
    }

    private func land(_ key: String) {
        landed = key
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if landed == key { landed = nil }
        }
    }
}

/// What the person opened in a note's panel, and the fields they are working on.
struct PropertyPanelState: Equatable {
    let path: String
    /// The empty and hidden fields are open.
    var unfolded = false
    /// The fields outside the note's types are open.
    var looseOpen = false
    /// Fields emptied, or filled among the empty ones: they change place at
    /// the next fold, not under the pointer or the keyboard.
    var emptied: Set<String> = []
    var filled: Set<String> = []
    /// The kind of each field emptied or added by hand: an empty loose key
    /// has none to read, and its row, or the picker open on it, stays.
    var kinds: [String: String] = [:]

    /// A row in the open group, or the `folded` one, was given `value`.
    mutating func wrote(_ value: FrontmatterValue?, to key: String, kind: String, folded: Bool) {
        let isEmpty = value?.text.isEmpty ?? true
        if isEmpty { kinds[key] = kind }
        if folded { filled.insert(key) } else if isEmpty { emptied.insert(key) }
    }

    mutating func toggleFolded() {
        unfolded.toggle()
        emptied = []
        filled = []
    }
}

// MARK: The rows

/// One field as the panel lists it: declared by a type, or a loose key whose
/// kind is read from its value (core's inferred property types).
struct PropertyLine: ListedField, Equatable {
    let key: String
    let name: String
    /// Kore's property type (`text`, `select`, `relations`…).
    var type: String
    let value: FrontmatterValue?
    /// The key of the note's type that declares it, nil for a loose key.
    let owner: String?
    var options: [String] = []
    var colors: [String: String] = [:]
    /// A relation's type: its picker lists only that type's notes.
    var target: String?
    var id: String { key }

    static let readOnly: Set<String> = ["rollup", "reverse", "formula", "created", "updated"]

    /// What it is emptied to: nothing when its type declares it, its bare key
    /// when only the note does, so the row stays to be filled in again.
    var emptied: FrontmatterValue? {
        owner != nil ? nil : ["multiselect", "relations"].contains(type) ? .list([]) : .string("")
    }

    /// What it holds, one by one: its options or its links.
    var items: [String] { value?.items.filter { !$0.isEmpty } ?? [] }

    /// Nothing to read. Checkboxes never count: unchecked is an answer.
    var isBlank: Bool {
        guard type != "checkbox" else { return false }
        guard let value else { return true }
        return value.items.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// The type's fields (each once, the first type's), then the loose keys.
    /// An empty loose key has no kind to read: it is the one in `kept`.
    static func lines(values: [(key: String, value: FrontmatterValue)], types: [NoteType], kept: [String: String] = [:]) -> [PropertyLine] {
        let stored = Dictionary(values.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        var lines: [PropertyLine] = []
        for (type, property) in types.flatMap({ type in type.properties.map { (type, $0) } }) where !NoteField.reserved.contains(property.key) && !lines.contains(where: { $0.key == property.key }) {
            lines.append(PropertyLine(key: property.key, name: property.name, type: property.type, value: stored[property.key],
                                      owner: type.key, options: property.options, colors: property.shownColors, target: property.target))
        }
        let rest = values.filter { entry in !lines.contains { $0.key == entry.key } }
        for field in NoteField.fields(values: rest, schemas: []) {
            lines.append(PropertyLine(key: field.key, name: field.name, type: field.isEmpty ? kept[field.key] ?? kindName(field.kind) : kindName(field.kind),
                                      value: field.value, owner: nil))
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
    /// Nil for a line that only says why something can't be done.
    let action: (() -> Void)?
    var id: String { title }
}

/// A row: the kind's glyph and the field's name (a menu when the field can be
/// cleared or removed), then its value, and a round button at its end while
/// the pointer is on the row.
private struct PropertyRowView<Value: View>: View {
    let icon: String
    let name: String
    let menu: [PropertyMenuItem]
    var trailing: PropertyMenuItem?
    /// Washed in the accent: the field just landed here.
    var washed = false
    @ViewBuilder let value: () -> Value
    @State private var hovering = false
    @State private var hoveringRow = false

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
            // Its room is held, so nothing wraps again when it shows.
            if let trailing, let action = trailing.action {
                RoundRowButton(icon: trailing.icon, title: trailing.title, action: action).opacity(hoveringRow ? 1 : 0)
            }
        }
        .font(MacTokens.row)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(washed ? MacTokens.accentSoft : .clear))
        .animation(MacTokens.reduceMotion ? nil : MacTokens.smooth, value: washed)
        .animation(MacTokens.snappy, value: hoveringRow)
        .onPointer { hoveringRow = $0 }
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
                    Button { item.action?() } label: { Label { Text(item.title) } icon: { KoreIcon(name: item.icon, size: 14) } }
                        .disabled(item.action == nil)
                }
            } label: { face }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .onPointer { hovering = $0 }
        } else {
            face.fixedSize()
        }
    }
}

/// The round button at a row's end, as tall as the row.
private struct RoundRowButton: View {
    let icon: String
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 14)
                .foregroundStyle(hovering ? MacTokens.text : MacTokens.textSecondary)
                .frame(width: MacTokens.space6, height: MacTokens.space6)
                .background(Circle().fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
                .frame(width: PropertyRowMetrics.height, height: PropertyRowMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .iconHelp(title)
        .onPointer { hovering = $0 }
    }
}

/// The quiet ghost actions under the fields: Add a property, N empty.
private struct GhostAction: View {
    let icon: String
    let title: String
    var ink = MacTokens.textMuted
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
            .foregroundStyle(hovering ? MacTokens.text : ink)
            .padding(.horizontal, 6)
            .frame(minHeight: PropertyRowMetrics.height)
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
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.tagFill))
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
