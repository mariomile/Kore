import SwiftUI

/// The open note's tags and properties under its title, as Tauri's
/// note-field-list: the Tags row, the fields its types declare, a little
/// air, then the loose keys of its frontmatter. Every row is an icon for its
/// kind, its name, and its value edited in place; empty fields fold behind
/// one quiet "N empty" toggle, and "Add a property" sits beside it. Each
/// edit goes through the live editor, so the text, the caret and the save
/// loop stay one.
struct NoteProperties: View {
    let path: String
    let text: String
    /// Whether the pointer is on the title (reveals "Add tag").
    var reveal = true
    /// A bare note keeps the hidden "Add tag" row's height under the title.
    /// Under a `# ` heading inside the text nothing points at it, so it takes
    /// no room there (it would swallow clicks between the title and the
    /// body) until ••• > Add a property asks for it.
    var holdsRoom = true
    @State private var hoveringAdd = false
    /// The note whose folded fields are open: another note folds them again.
    @State private var unfoldedOn: String?
    @State private var adding = false
    private var prefs: PropertyPanelPrefs { .shared }
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let types = store.types(of: path)
        let lines = PropertyLine.lines(values: NoteText.frontmatterValues(text), types: types)
        let tags = store.noteTags[path] ?? []
        let root = store.vault.root
        let hidden = prefs.hidden(in: root)
        let unfolded = unfoldedOn == path
        let fold = PropertyLine.fold(lines, hidden: hidden)
        let shown = unfolded ? lines : fold.shown
        let typed = shown.filter(\.typed)
        let loose = shown.filter { !$0.typed }
        ZStack(alignment: .topLeading) {
            if tags.isEmpty, lines.isEmpty, !holdsRoom, !adding {
                Color.clear.frame(height: 0)
            } else if tags.isEmpty, lines.isEmpty {
                // A plain note stays a title and a body: a quiet "Add tag"
                // shows while the pointer is on the title, holding its height
                // so the body never shifts (Tauri's bare properties).
                HStack(spacing: MacTokens.space1) {
                    TagAdder(carried: tags, label: "Add tag", add: addTag)
                    addButton(types: types)
                }
                .opacity(reveal || hoveringAdd || adding ? 1 : 0.001)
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
                        TagsValue(tags: tags, add: addTag, remove: removeTag)
                    }
                    ForEach(typed) { line in row(line, hidden: hidden.contains(line.key), root: root) }
                    if !typed.isEmpty, !loose.isEmpty { Color.clear.frame(height: MacTokens.space2) }
                    ForEach(loose) { line in row(line, hidden: hidden.contains(line.key), root: root) }
                    HStack(spacing: MacTokens.space1) {
                        addButton(types: types)
                        if let label = fold.label {
                            GhostAction(icon: "ChevronDown", title: unfolded ? "Show less" : label, turned: !unfolded) {
                                PageFold.perform { unfoldedOn = unfolded ? nil : path }
                            }
                        }
                        GhostAction(icon: "EyeClosed", title: "Hide properties") { PageFold.perform { prefs.toggleFold(path) } }
                    }
                    .padding(.top, MacTokens.space1)
                }
                .padding(.bottom, MacTokens.space2)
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

    private func row(_ line: PropertyLine, hidden: Bool, root: URL) -> some View {
        let clear: () -> Void = { set(line.key, nil) }
        var menu = [PropertyMenuItem(icon: hidden ? "Eye" : "EyeClosed", title: hidden ? "Show in notes" : "Hide in notes") {
            prefs.setHidden(line.key, !hidden, in: root)
        }]
        if !line.typed { menu.append(PropertyMenuItem(icon: "Trash", title: "Remove property", action: clear)) }
        else if !line.isEmpty { menu.append(PropertyMenuItem(icon: "Close", title: "Clear value", action: clear)) }
        return PropertyRowView(icon: PropertyKindIcons.of(line.type), name: line.name, menu: menu) {
            PropertyValue(line: line, path: path, set: set)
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
            }
    }

    private func addTag(_ tag: String) { rewrite { NoteText.addingTag($0, tag: tag) } }
    private func removeTag(_ tag: String) { rewrite { NoteText.removingTag($0, tag: tag) } }

    /// Writes one key through the open editor; the file itself when the
    /// panel outlives its editor for a frame.
    private func set(_ key: String, _ value: FrontmatterValue?) {
        rewrite { NoteText.settingProperty($0, key: key, value: value) }
    }

    /// One change to the note's text: through the open editor, or the file.
    private func rewrite(_ change: @escaping (String) -> String?) {
        if session.livePath == path, let handle = session.liveHandle {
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
            set(key, kind == "checkbox" ? .bool(false) : .string(""))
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
    let type: String
    let value: FrontmatterValue?
    /// Declared by one of the note's types.
    let typed: Bool
    var options: [String] = []
    var colors: [String: String] = [:]
    /// A relation's type: its picker lists only that type's notes.
    var target: String?
    var id: String { key }

    static let readOnly: Set<String> = ["rollup", "reverse", "formula", "created", "updated"]

    /// Nothing to read. Checkboxes never count: unchecked is an answer.
    var isEmpty: Bool {
        guard type != "checkbox" else { return false }
        guard let value else { return true }
        return value.items.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// What the panel lists folded, and its toggle's label (note-field-list
    /// foldFields): empty fields and the fields the vault hides fold away,
    /// `3 empty`, `2 hidden` or `5 more` for both; nil when nothing folds.
    static func fold(_ lines: [PropertyLine], hidden: Set<String>) -> (shown: [PropertyLine], label: String?) {
        var empty = 0, hiddenCount = 0
        var shown: [PropertyLine] = []
        for line in lines {
            if hidden.contains(line.key) { hiddenCount += 1 } else if line.isEmpty { empty += 1 } else { shown.append(line) }
        }
        let label = empty + hiddenCount == 0 ? nil
            : hiddenCount == 0 ? "\(empty) empty"
            : empty == 0 ? "\(hiddenCount) hidden"
            : "\(empty + hiddenCount) more"
        return (shown, label)
    }

    /// The type's fields (each once, the first type's), then the loose keys.
    static func lines(values: [(key: String, value: FrontmatterValue)], types: [NoteType]) -> [PropertyLine] {
        let stored = Dictionary(values.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        var lines: [PropertyLine] = []
        for property in types.flatMap(\.properties) where !NoteField.reserved.contains(property.key) && !lines.contains(where: { $0.key == property.key }) {
            lines.append(PropertyLine(key: property.key, name: property.name, type: property.type, value: stored[property.key],
                                      typed: true, options: property.options, colors: property.colors, target: property.target))
        }
        let rest = values.filter { entry in !lines.contains { $0.key == entry.key } }
        for field in NoteField.fields(values: rest, schemas: []) {
            lines.append(PropertyLine(key: field.key, name: field.name, type: kindName(field.kind), value: field.value, typed: false))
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

    var body: some View {
        // Top-aligned: a value that wraps grows down while its name stays on
        // the first line; one-line values centre in the same 28 pt row.
        HStack(alignment: .top, spacing: MacTokens.space2) {
            label
                .frame(width: 128, alignment: .leading)
                .frame(minHeight: 28, alignment: .topLeading)
            value()
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        }
        .font(MacTokens.row)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var label: some View {
        let face = HStack(spacing: MacTokens.space2) {
            KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textMuted)
            Text(name).lineLimit(1).truncationMode(.tail)
        }
        .help(name)
        .foregroundStyle(hovering && !menu.isEmpty ? MacTokens.text : MacTokens.textSecondary)
        .padding(.horizontal, 6)
        .frame(minHeight: 28)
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

// MARK: Values

/// One field's value, edited in place by its kind (Tauri's PropertyValueEditor).
private struct PropertyValue: View {
    let line: PropertyLine
    let path: String
    let set: (String, FrontmatterValue?) -> Void
    @State private var picking = false

    var body: some View {
        switch line.type {
        case "checkbox":
            Button { set(line.key, .bool(!checked)) } label: {
                PropertyDisplay(value: .bool(checked), field: nil, key: line.key).frame(minHeight: 28)
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel(line.name)
        case "select", "status", "multiselect":
            let multi = line.type == "multiselect"
            // No fixed size: a long list wraps inside the value column. A
            // fixed-size row grew past the page and pushed every other row
            // off its leading edge (an episode's `runs:`).
            Button { picking = true } label: { pills }
                .buttonStyle(.korePlain)
                .accessibilityLabel(line.name)
                .accessibilityValue(items.joined(separator: ", "))
                .popover(isPresented: $picking, arrowEdge: .bottom) {
                    ChoicePicker(prompt: multi ? "Pick options…" : "Pick an option…", empty: "No options yet. Type one.",
                                 rows: { PickerChoice.options($0, all: choices, picked: items, colors: line.colors, multi: multi) { next in
                                     set(line.key, next.isEmpty ? nil : multi ? .list(next) : .string(next[0]))
                                 } },
                                 close: { picking = false })
                }
        case "date":
            Button { picking = true } label: { dateFace }
                .buttonStyle(.korePlain)
                .popover(isPresented: $picking, arrowEdge: .bottom) {
                    DateField(day: NoteProperties.isoDay.date(from: String((line.value?.text ?? "").prefix(10))),
                              pick: { day in set(line.key, .string(NoteProperties.isoDay.string(from: day))) },
                              clear: { set(line.key, nil); picking = false })
                }
        case "rating":
            RatingField(value: rating) { n in set(line.key, n == 0 ? nil : .number(Double(n))) }
        case "relation", "relations", "person":
            RelationField(line: line, set: set)
        case _ where PropertyLine.readOnly.contains(line.type):
            if let value = line.value, !line.isEmpty { PropertyDisplay(value: value, field: nil, key: line.key) } else { empty }
        default:
            InlineField(text: line.value?.text ?? "", numeric: line.type == "number", list: false, wraps: true) { typed in
                let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                if words.isEmpty { set(line.key, line.typed ? nil : .string("")); return }
                set(line.key, line.type == "number" ? (Double(words).map { .number($0) } ?? .string(words)) : .string(words))
            }
        }
    }

    private var checked: Bool {
        switch line.value {
        case .bool(let on): on
        case .none: false
        case .some(let other): ["true", "yes", "1"].contains(other.text.lowercased())
        }
    }

    private var items: [String] { line.value?.items.filter { !$0.isEmpty } ?? [] }

    private var rating: Int {
        if case .number(let n) = line.value { return max(0, min(5, Int(n))) }
        return Int(line.value?.text ?? "") ?? 0
    }

    /// The type's options; a loose field offers the values it holds.
    private var choices: [String] {
        var all = line.options
        for item in items where !all.contains(item) { all.append(item) }
        return all
    }

    @ViewBuilder private var pills: some View {
        let picked = items
        ChipFlow(spacing: MacTokens.space1) {
            if picked.isEmpty { empty }
            ForEach(picked, id: \.self) { OptionBadge(option: $0, colors: line.colors, fits: true) }
        }
        .propertyChipRow()
        .contentShape(Rectangle())
    }

    @ViewBuilder private var dateFace: some View {
        if let raw = line.value?.text, let day = NoteProperties.isoDay.date(from: String(raw.prefix(10))) {
            Text(day.formatted(.dateTime.day().month(.abbreviated).year())).foregroundStyle(MacTokens.text)
                .frame(minHeight: 28).contentShape(Rectangle())
        } else {
            empty.frame(minHeight: 28).contentShape(Rectangle())
        }
    }

    private var empty: some View { Text("Empty").foregroundStyle(MacTokens.textMuted) }
}

/// A relation: its notes as chips (a click opens one, × drops it), then "+"
/// to pick another note, of the field's type when it has one.
private struct RelationField: View {
    let line: PropertyLine
    let set: (String, FrontmatterValue?) -> Void
    @State private var picking = false
    @Environment(MacSession.self) private var session

    private var links: [String] { line.value?.items.filter { !$0.isEmpty } ?? [] }
    private var many: Bool { line.type == "relations" || (line.type != "relation" && line.type != "person") || links.count > 1 }

    var body: some View {
        ChipFlow(spacing: MacTokens.space1) {
            ForEach(links, id: \.self) { link in
                NoteChip(label: NoteField.linkLabel(link), open: { session.openLink(Self.target(link)) }, remove: {
                    let rest = links.filter { $0 != link }
                    set(line.key, rest.isEmpty ? nil : (many ? .list(rest) : .string(rest[0])))
                })
            }
            if links.isEmpty || many {
                Button { picking = true } label: {
                    Group {
                        if links.isEmpty { Text("Empty").foregroundStyle(MacTokens.textMuted) } else {
                            KoreIcon(name: "Plus", size: 12).foregroundStyle(MacTokens.textMuted)
                        }
                    }
                    .frame(minWidth: 24, minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .accessibilityLabel("Add a note to \(line.name)")
                .popover(isPresented: $picking, arrowEdge: .bottom) {
                    NoteLinkPicker(type: line.target) { note in
                        picking = false
                        let link = "[[\(Self.name(of: note))]]"
                        guard !links.contains(link) else { return }
                        set(line.key, many ? .list(links + [link]) : .string(link))
                    }
                }
            }
        }
        .propertyChipRow()
    }

    /// `[[Target|Alias]]` → `Target`.
    static func target(_ link: String) -> String {
        let inner = link.hasPrefix("[[") && link.hasSuffix("]]") ? String(link.dropFirst(2).dropLast(2)) : link
        return inner.components(separatedBy: "|").first ?? inner
    }

    /// A note's link name is its file name (#872).
    static func name(of note: NoteSummary) -> String {
        ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

/// A note in a relation: its icon and title on a soft chip.
private struct NoteChip: View {
    let label: String
    let open: () -> Void
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            Button(action: open) {
                HStack(spacing: MacTokens.space1) {
                    KoreIcon(name: "Note", size: 12).foregroundStyle(MacTokens.textMuted)
                    Text(label).lineLimit(1).foregroundStyle(MacTokens.text)
                }
            }
            .buttonStyle(.korePlain)
            Button(action: remove) { KoreIcon(name: "Close", size: 10).foregroundStyle(MacTokens.textMuted) }
                .buttonStyle(.korePlain)
                .opacity(hovering ? 1 : 0)
                .accessibilityLabel("Remove \(label)")
        }
        .font(MacTokens.secondary)
        .padding(.leading, 6).padding(.trailing, 4).padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
        .onPointer { hovering = $0 }
    }
}

/// The notes a relation can point at: a filter field over the vault (or the
/// field's type), most recent first.
private struct NoteLinkPicker: View {
    let type: String?
    let pick: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @State private var query = ""

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let pool = type.flatMap { $0.isEmpty ? nil : store.notes(ofType: $0) } ?? store.notes
        let notes = q.isEmpty
            ? Array(pool.sorted { $0.modified > $1.modified }.prefix(8))
            : Array(pool.filter { $0.matches(q) }.prefix(8))
        VStack(alignment: .leading, spacing: 2) {
            FilterField(text: $query, placeholder: "Link a note", width: 248)
                .padding(.bottom, MacTokens.space1)
            ForEach(notes) { note in
                PickRow(title: note.displayTitle, trailing: note.folder.isEmpty ? nil : note.folder) { pick(note) }
                    .padding(.horizontal, MacTokens.space1)
            }
            if notes.isEmpty {
                Text("No notes match.").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).padding(MacTokens.space2)
            }
        }
        .padding(MacTokens.space3)
        .frame(width: 272)
    }
}

/// Five stars; the one already picked clears it.
private struct RatingField: View {
    let value: Int
    let pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { n in
                Button { pick(n == value ? 0 : n) } label: {
                    Text(n <= value ? "★" : "☆").foregroundStyle(n <= value ? MacTokens.accent : MacTokens.textMuted)
                        .frame(width: 18, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .accessibilityLabel("\(n) stars")
            }
        }
    }
}

/// The note's tags as chips (× drops one), then the round "+".
private struct TagsValue: View {
    let tags: [String]
    let add: (String) -> Void
    let remove: (String) -> Void

    var body: some View {
        ChipFlow(spacing: MacTokens.space1) {
            ForEach(tags, id: \.self) { tag in TagChip(tag: tag) { remove(tag) } }
            TagAdder(carried: tags, label: tags.isEmpty ? "Add tag" : nil, add: add)
        }
        .propertyChipRow()
    }
}

private struct TagChip: View {
    let tag: String
    let remove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
            TagChips(tags: [tag], max: 1)
            if hovering {
                Button(action: remove) { KoreIcon(name: "Close", size: 10).foregroundStyle(MacTokens.textMuted) }
                    .buttonStyle(.korePlain)
                    .accessibilityLabel("Remove #\(tag)")
            }
        }
        .onPointer { hovering = $0 }
        .contextMenu { Button("Remove #\(tag)", action: remove) }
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

/// A text value typed in place: written on Return or when focus leaves.
/// Long text wraps over as many lines as it needs.
struct InlineField: View {
    let text: String
    let numeric: Bool
    let list: Bool
    /// A note's panel wraps long text over lines; a table cell keeps one.
    var wraps = false
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Empty", text: $draft, axis: wraps ? .vertical : .horizontal)
            .textFieldStyle(.plain)
            .lineLimit(wraps ? 12 : 1)
            .foregroundStyle(MacTokens.text)
            .monospacedDigit()
            .focused($focused)
            .onSubmit { send() }
            .onChange(of: focused) { _, now in if !now { send() } }
            .onAppear { draft = text }
            .onChange(of: text) { _, now in if !focused { draft = now } }
            .frame(minHeight: wraps ? 28 : nil)
            .accessibilityLabel(list ? "List" : numeric ? "Number" : "Text")
    }

    private func send() {
        guard draft != text else { return }
        commit(draft)
    }
}

/// The calendar a date property is picked on.
struct DateField: View {
    let day: Date?
    let pick: (Date) -> Void
    let clear: () -> Void
    @State private var shown = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            DatePicker("", selection: Binding(get: { shown }, set: { shown = $0; pick($0) }), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            if day != nil {
                PickRow(title: "Clear", action: clear)
            }
        }
        .padding(MacTokens.space3)
        .onAppear { shown = day ?? Date() }
    }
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
        .padding(MacTokens.space3)
        .frame(width: 280)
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

/// Adds a tag to a note: the vault's types first, then any name typed.
private struct TagAdder: View {
    let carried: [String]
    /// The pill's words; nil draws only the round "+".
    let label: String?
    let add: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var hovering = false
    @State private var picking = false

    var body: some View {
        Button { picking = true } label: {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: "Plus", size: 12)
                if let label { Text(label).font(MacTokens.row) }
            }
            .foregroundStyle(hovering || picking ? MacTokens.text : MacTokens.textMuted)
            .padding(.horizontal, label == nil ? 0 : MacTokens.space1)
            .frame(minWidth: 24, minHeight: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering || picking ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .fixedSize()
        .onPointer { hovering = $0 }
        .popover(isPresented: $picking, arrowEdge: .bottom) {
            ChoicePicker(prompt: "Add a tag…", empty: "No matching tag.",
                         rows: { PickerChoice.tags($0, carried: carried, store: store, add: add) },
                         close: { picking = false })
        }
        .accessibilityLabel("Add tag")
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
                if let trailing { Text(trailing).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted) }
            }
            .frame(minHeight: MacTokens.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .opacity(hovering ? 0.8 : 1)
        .onPointer { hovering = $0 }
    }
}
