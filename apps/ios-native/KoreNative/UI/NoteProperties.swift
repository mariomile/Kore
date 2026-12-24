import SwiftUI

/// A note's properties, each edited by what it holds, as Kore's note field
/// list on the iPhone (note-field-list.tsx, mobile-cell-editor-drawer.tsx):
/// a row per field, a tap opens that field's editor, a checkbox flips in
/// place. Writes go to the note's frontmatter as Kore's YAML writer lays it
/// out and are saved like typing.
struct PropertiesSheet: View {
    let model: NoteChromeModel
    @State private var stack: [String]
    @State private var adding = false
    @State private var renaming: NoteField?
    @Environment(\.dismiss) private var dismiss

    init(model: NoteChromeModel, focus: String?) {
        self.model = model
        _stack = State(initialValue: focus.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $stack) {
            List {
                ForEach(model.fields) { field in
                    if field.kind == .checkbox {
                        Toggle(isOn: Binding(get: { field.value == .bool(true) }, set: { model.set(field.key, .bool($0)) })) {
                            Text(field.name).font(.kore(.row, .medium))
                        }
                        .tint(Color(token: Tokens.accent))
                        .frame(minHeight: 44)
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                        .contextMenu { actions(field) }
                    } else {
                        NavigationLink(value: field.key) {
                            HStack(spacing: Tokens.space3) {
                                Text(field.name)
                                    .font(.kore(.row, .medium))
                                    .foregroundStyle(Color(token: Tokens.text))
                                Spacer(minLength: Tokens.space2)
                                Text(field.isEmpty ? "Empty" : field.display)
                                    .font(.kore(.control))
                                    .foregroundStyle(Color(token: field.isEmpty ? Tokens.textMuted : Tokens.textSecondary))
                                    .lineLimit(1)
                            }
                            .frame(minHeight: 44)
                        }
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                        .contextMenu { actions(field) }
                    }
                }
                Button { adding = true } label: {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: "Plus", size: 20)
                        Text("Add a property").font(.kore(.row, .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
            }
            .koreList()
            .overlay {
                if model.fields.isEmpty {
                    EmptyState(title: "No properties", icon: "Sliders", message: "Add one: a date, a number, a checkbox, a choice.")
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Properties")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { key in
                if let field = model.fields.first(where: { $0.key == key }) {
                    PropertyEditor(field: field, model: model)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
            .sheet(isPresented: $adding) { AddPropertySheet(model: model) { stack = [$0] } }
            .renamesProperty($renaming, model: model)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(token: Tokens.surfaceApp))
    }
}

extension PropertiesSheet {
    /// Holding a row: rename a loose key, remove it (a typed field clears).
    @ViewBuilder func actions(_ field: NoteField) -> some View {
        if !field.typed {
            Button { renaming = field } label: { Label("Rename", image: "NoteEdit") }
        }
        Button(role: .destructive) {
            Haptics.impact(.light)
            model.set(field.key, nil)
        } label: { Label(field.typed ? "Clear value" : "Remove property", image: "Trash") }
    }
}

/// A new property: its name and what it holds. The note carries it as a
/// loose key; its type is read back from the value, as Kore does for any
/// property no tag declares.
struct AddPropertySheet: View {
    let model: NoteChromeModel
    let added: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = NoteField.Kind.text
    @FocusState private var focused: Bool

    private static let kinds: [(NoteField.Kind, String)] = [(.text, "Text"), (.number, "Number"), (.checkbox, "Checkbox"), (.date, "Date"), (.multiselect, "List"), (.rating, "Rating"), (.relation, "Link")]

    private var key: String { NoteField.key(for: name) }

    private var valid: Bool { !key.isEmpty && !NoteField.reserved.contains(key) && !model.fields.contains { $0.key == key } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Name", text: $name)
                        .font(.kore(.row))
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(create)
                        .frame(minHeight: 44)
                        .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                } header: { SectionTitle(text: "Name") }
                Section {
                    ForEach(Self.kinds, id: \.0) { item in
                        Button { kind = item.0 } label: {
                            HStack {
                                Text(item.1).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                                Spacer(minLength: 0)
                                if kind == item.0 { KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.accent)) }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color(token: kind == item.0 ? Tokens.accentSoft : Tokens.surface))
                        .listRowSeparator(.hidden)
                    }
                } header: { SectionTitle(text: "Type") }
            }
            .koreList()
            .navigationTitle("Add a property")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Label("Cancel", image: "Close") }
                        .accessibilityLabel("Cancel")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add", action: create).disabled(!valid).fontWeight(.semibold)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.large])
    }

    private func create() {
        guard valid else { return }
        let today = Date.now.formatted(.iso8601.year().month().day())
        let start: FrontmatterValue = switch kind {
        case .checkbox: .bool(false)
        case .number, .rating: .number(kind == .rating ? 1 : 0)
        case .date: .string(today)
        case .multiselect, .relations: .list([])
        default: .string("")
        }
        model.set(key, start)
        Haptics.notify(.success)
        dismiss()
        // A text, link or list starts empty: open it to fill it in.
        if start == .string("") || start == .list([]) { added(key) }
    }
}

/// One field's editor, by the kind of value it holds. A choice writes at
/// once; typed values write when the page goes away.
struct PropertyEditor: View {
    let field: NoteField
    let model: NoteChromeModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            switch field.kind {
            case .text: TextEditorPage(field: field, model: model)
            case .number: NumberEditorPage(field: field, model: model)
            case .checkbox: EmptyView()
            case .date: DateEditorPage(field: field, model: model)
            case .select: ChoiceEditorPage(field: field, model: model, multiple: false)
            case .multiselect: ChoiceEditorPage(field: field, model: model, multiple: true)
            case .rating: RatingEditorPage(field: field, model: model)
            case .relation: RelationEditorPage(field: field, model: model, multiple: false)
            case .relations: RelationEditorPage(field: field, model: model, multiple: true)
            }
        }
        .navigationTitle(field.name)
        .navigationBarTitleDisplayMode(.inline)
        .surfaceBackground()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        Haptics.impact(.light)
                        model.set(field.key, nil)
                        dismiss()
                    } label: { Label(field.typed ? "Clear value" : "Remove property", image: "Trash") }
                } label: { KoreIcon(name: "MoreHorizontal") }
                .accessibilityLabel("Property actions")
            }
        }
    }
}

// MARK: Text and number

private extension View {
    /// Writes what was typed once: when the editor asks (`writeTyped`), else
    /// as the page leaves the screen.
    func writesTyped(into model: NoteChromeModel, _ commit: @escaping () -> Void) -> some View {
        modifier(WritesTyped(model: model, commit: commit))
    }
}

private struct WritesTyped: ViewModifier {
    let model: NoteChromeModel
    let commit: () -> Void
    @State private var written = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                written = false
                model.writeTyped = write
            }
            .onDisappear {
                write()
                // The closure holds the model.
                model.writeTyped = {}
            }
    }

    private func write() {
        guard !written else { return }
        written = true
        commit()
    }
}

private struct TextEditorPage: View {
    let field: NoteField
    let model: NoteChromeModel
    @State private var text: String
    @FocusState private var focused: Bool

    init(field: NoteField, model: NoteChromeModel) {
        self.field = field
        self.model = model
        _text = State(initialValue: field.value?.text ?? "")
    }

    var body: some View {
        ScrollView {
            TextField(field.name, text: $text, axis: .vertical)
                .font(.kore(.body))
                .focused($focused)
                .padding(Tokens.space4)
                .frame(minHeight: 120, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                .padding(Tokens.space4)
        }
        .onAppear { focused = true }
        .writesTyped(into: model, commit)
    }

    private func commit() {
        // Removed from the menu while open: nothing to write back.
        guard text != (field.value?.text ?? ""), model.fields.first(where: { $0.key == field.key })?.value == field.value else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        model.set(field.key, trimmed.isEmpty ? nil : .string(trimmed))
    }
}

private struct NumberEditorPage: View {
    let field: NoteField
    let model: NoteChromeModel
    @State private var text: String
    @FocusState private var focused: Bool

    init(field: NoteField, model: NoteChromeModel) {
        self.field = field
        self.model = model
        _text = State(initialValue: field.value?.text ?? "")
    }

    var body: some View {
        ScrollView {
            TextField(field.name, text: $text)
                .font(.kore(.body))
                .keyboardType(.decimalPad)
                .focused($focused)
                .padding(Tokens.space4)
                .frame(minHeight: 56, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                .padding(Tokens.space4)
        }
        .onAppear { focused = true }
        .writesTyped(into: model, commit)
    }

    private func commit() {
        let typed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard typed != (field.value?.text ?? ""), model.fields.first(where: { $0.key == field.key })?.value == field.value else { return }
        // Something that is not a number leaves the value as it was.
        if typed.isEmpty { model.set(field.key, nil) } else if let number = Double(typed), number.isFinite { model.set(field.key, .number(number)) }
    }
}

// MARK: Date and rating

private struct DateEditorPage: View {
    let field: NoteField
    let model: NoteChromeModel

    private static let format: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format
    }()

    var body: some View {
        let picked = field.value.flatMap { Self.format.date(from: $0.text) }
        PageScroll {
            VStack(spacing: Tokens.space3) {
                DatePicker("Date", selection: Binding(get: { picked ?? .now }, set: { model.set(field.key, .string(Self.format.string(from: $0))) }), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(Color(token: Tokens.accent))
                if !field.isEmpty {
                    Button(role: .destructive) { model.set(field.key, nil) } label: {
                        Text("Clear").font(.kore(.row, .medium)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .tint(Color(token: Tokens.destructive))
                }
            }
            .padding(Tokens.space4)
        }
    }
}

private struct RatingEditorPage: View {
    let field: NoteField
    let model: NoteChromeModel

    var body: some View {
        let current: Int = { if case let .number(n) = field.value { Int(n) } else { 0 } }()
        VStack(spacing: Tokens.space4) {
            HStack(spacing: Tokens.space2) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        Haptics.selection()
                        // The same star again clears the rating.
                        model.set(field.key, star == current ? nil : .number(Double(star)))
                    } label: {
                        KoreIcon(name: "Star", size: 32)
                            .foregroundStyle(Color(token: star <= current ? Tokens.accent : Tokens.textMuted))
                            .frame(width: 52, height: 52)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel("\(star) of 5")
                }
            }
            .padding(.top, Tokens.space6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: Choices and links

/// One choice from a list (select) or any of them (multi-select). A field no
/// tag declares offers the values it holds and lets a new one be typed.
private struct ChoiceEditorPage: View {
    let field: NoteField
    let model: NoteChromeModel
    let multiple: Bool
    @State private var added = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let chosen = Set(field.value?.items ?? [])
        let options = field.options + chosen.filter { !field.options.contains($0) }.sorted()
        List {
            Section {
                ForEach(options, id: \.self) { option in
                    Button { toggle(option, chosen: chosen) } label: {
                        HStack {
                            Text(option).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                            Spacer(minLength: 0)
                            if chosen.contains(option) { KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.accent)) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color(token: chosen.contains(option) ? Tokens.accentSoft : Tokens.surface))
                }
                // A choice the tag does not list can still be typed, as the value is free text in the file.
                TextField(multiple ? "Add a value" : "Other value", text: $added)
                    .font(.kore(.row))
                    .submitLabel(.done)
                    .onSubmit(addTyped)
                    .frame(minHeight: 44)
                    .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
            }
            if !chosen.isEmpty {
                Section {
                    Button(role: .destructive) { clear() } label: {
                        Text("Clear").font(.kore(.row, .medium)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                }
            }
        }
        .koreList()
    }

    private func toggle(_ option: String, chosen: Set<String>) {
        Haptics.selection()
        if multiple {
            var items = field.value?.items ?? []
            if let at = items.firstIndex(of: option) { items.remove(at: at) } else { items.append(option) }
            model.set(field.key, items.isEmpty ? nil : .list(items))
        } else {
            model.set(field.key, chosen.contains(option) ? nil : .string(option))
            dismiss()
        }
    }

    private func addTyped() {
        let value = added.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        added = ""
        model.set(field.key, multiple ? .list((field.value?.items ?? []) + [value]) : .string(value))
        if !multiple { dismiss() }
    }

    private func clear() {
        model.set(field.key, nil)
    }
}

/// A link to another note, written as `[[Title]]`; a list for several.
/// A tag-declared target limits the notes offered to that tag.
private struct RelationEditorPage: View {
    let field: NoteField
    let model: NoteChromeModel
    let multiple: Bool
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var targets: Set<String>?

    var body: some View {
        let linked = field.value?.items ?? []
        let linkedStems = Set(linked.map(Self.target))
        let notes = store.notes
            .filter { note in targets.map { $0.contains(note.path) } ?? true }
            .filter { !linkedStems.contains(Self.stem(of: $0).lowercased()) }
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            .prefix(60)
        List {
            if !linked.isEmpty {
                Section {
                    ForEach(linked, id: \.self) { link in
                        Button { unlink(link, linked: linked) } label: {
                            HStack {
                                Text(NoteField.linkLabel(link)).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                                Spacer(minLength: 0)
                                KoreIcon(name: "Close", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color(token: Tokens.accentSoft))
                    }
                } header: { SectionTitle(text: "Linked") }
            }
            Section {
                ForEach(Array(notes)) { note in
                    Button { link(note, linked: linked) } label: {
                        Text(note.displayTitle)
                            .font(.kore(.row, .medium))
                            .foregroundStyle(Color(token: Tokens.text))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color(token: Tokens.surface))
                        .listRowSeparator(.hidden)
                }
            } header: { SectionTitle(text: field.target.map { "#" + $0 } ?? "Notes") }
        }
        .koreList()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a note")
        .task(id: field.target) {
            guard let tag = field.target else { targets = nil; return }
            targets = Set(await store.notes(tagged: tag).map(\.path))
        }
    }

    /// The linked note's file name, lowercased: `[[CRM/Ada|Ada L.]]` is `ada`.
    private static func target(_ link: String) -> String {
        var inner = Substring(link)
        if inner.hasPrefix("[["), inner.hasSuffix("]]") { inner = inner.dropFirst(2).dropLast(2) }
        let name = inner.split(separator: "|", maxSplits: 1).first.map(String.init) ?? ""
        return (name as NSString).lastPathComponent.lowercased()
    }

    private static func stem(of note: NoteSummary) -> String {
        ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private func link(_ note: NoteSummary, linked: [String]) {
        Haptics.selection()
        let value = "[[\(Self.stem(of: note))]]"
        if multiple {
            guard !linked.contains(value) else { return }
            model.set(field.key, .list(linked + [value]))
        } else {
            model.set(field.key, .string(value))
            dismiss()
        }
    }

    private func unlink(_ link: String, linked: [String]) {
        let rest = linked.filter { $0 != link }
        model.set(field.key, rest.isEmpty ? nil : multiple ? .list(rest) : .string(rest[0]))
    }
}

// MARK: On the page

/// The note's properties above the title, as Kore's note field list on the
/// iPhone (note-field-list.tsx): a row per field, its name with the kind's
/// glyph on the left, the whole value on the right. A tap on the value edits
/// it (a checkbox flips in place); the name opens rename and remove. Empty
/// fields fold behind "N empty"; "Add a property" ends the list.
struct NoteFieldList: View {
    let model: NoteChromeModel
    @State private var unfolded = false
    @State private var renaming: NoteField?

    var body: some View {
        let fields = model.fields
        let shown = fields.filter { !$0.isEmpty || $0.kind == .checkbox }
        let folded = fields.count - shown.count
        if !fields.isEmpty || !model.tags.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(unfolded ? fields : shown) { NotePropertyRow(field: $0, model: model, renaming: $renaming) }
                HStack(spacing: Tokens.space1) {
                    footerButton("Add a property", icon: "Plus") { model.present(.addProperty) }
                    if folded > 0 {
                        footerButton(unfolded ? "Show less" : "\(folded) empty", icon: "ChevronDown", turned: !unfolded) {
                            model.folds { unfolded.toggle() }
                        }
                    }
                }
                .padding(.leading, -Tokens.space2)
            }
            .renamesProperty($renaming, model: model)
        }
    }

    private func footerButton(_ title: String, icon: String, turned: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: icon, size: 16).rotationEffect(.degrees(turned ? -90 : 0))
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
}

/// One property of a note: its name on the left, its value on the right. A
/// row of one line is 44 pt for every kind of value, and a value that wraps
/// keeps its first line level with the name.
struct NotePropertyRow: View {
    let field: NoteField
    let model: NoteChromeModel
    @Binding var renaming: NoteField?
    @Environment(\.displayScale) private var displayScale

    private static let labelWidth: CGFloat = 112

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.space3) {
            PropertyLabelMenu(field: field, model: model, renaming: $renaming) {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: field.icon, size: 16)
                    Text(field.name).lineLimit(1)
                }
                .font(.kore(.control))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .frame(width: Self.labelWidth, height: KoreLayout.rowSingle, alignment: .leading)
                .contentShape(Rectangle())
            }
            Button(action: tap) {
                PropertyValue(field: field)
                    .padding(.vertical, inset)
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.rowSingle, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(field.name), \(field.isEmpty ? "empty" : field.display)")
            .accessibilityHint(field.kind == .checkbox ? "Toggles" : "Edits the property")
        }
    }

    /// What centres the value's first line in the row, a line of text being
    /// laid out in whole pixels.
    private var inset: CGFloat {
        let line = (PropertyValue.lineHeight(of: field) * displayScale).rounded(.up) / displayScale
        return max(0, (KoreLayout.rowSingle - line) / 2)
    }

    private func tap() {
        if field.kind == .checkbox {
            Haptics.impact(.light)
            model.set(field.key, .bool(!(field.value == .bool(true))))
        } else {
            model.present(.properties(field.key))
        }
    }
}

/// A field's value as its row shows it: a date in words, choices as pills,
/// links in the accent, a checkbox as its tick.
struct PropertyValue: View {
    let field: NoteField

    private static let chipHeight: CGFloat = 24
    private static let tickSize: CGFloat = 20

    /// The height of the value's first line, which its row centres.
    static func lineHeight(of field: NoteField) -> CGFloat {
        if field.kind == .checkbox { return tickSize }
        if !field.isEmpty, field.kind == .select || field.kind == .multiselect {
            return max(chipHeight, Tokens.role(.secondary, .medium).lineHeight)
        }
        return Tokens.role(.control).lineHeight
    }

    var body: some View {
        if field.kind == .checkbox {
            let on = field.value == .bool(true)
            KoreIcon(name: on ? "CheckCircle" : "Circle", size: Self.tickSize)
                .foregroundStyle(Color(token: on ? Tokens.accent : Tokens.textMuted))
        } else if field.isEmpty {
            Text("Empty").font(.kore(.control)).foregroundStyle(Color(token: Tokens.textMuted))
        } else {
            switch field.kind {
            case .select, .multiselect:
                FlowLayout(spacing: Tokens.space1) {
                    // Each option in its colour, as the type's table shows it.
                    ForEach(Array((field.value?.items ?? []).enumerated()), id: \.offset) { _, item in
                        let color = OptionColor.of(item, colors: field.colors)
                        Text(item)
                            .font(.kore(.secondary, .medium))
                            .lineLimit(1)
                            .foregroundStyle(Color(token: Tokens.optionInk(color)))
                            .padding(.horizontal, Tokens.space2)
                            .frame(minHeight: Self.chipHeight)
                            .background(Capsule().fill(Color(token: Tokens.optionWash(color))))
                    }
                }
            case .relation, .relations:
                Text(field.display).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.accent))
            case .date:
                Text(Self.date(field.display)).font(.kore(.control)).foregroundStyle(Color(token: Tokens.text))
            default:
                Text(field.display)
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(6)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    /// `2026-12-12` as "12 Dec 2026"; anything else as written.
    static func date(_ raw: String) -> String {
        guard let day = try? Date(raw, strategy: .iso8601.year().month().day()) else { return raw }
        return day.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// A property's name, holding its actions: edit, rename (a loose key) and
/// remove (a typed field only clears, its tag declares it).
struct PropertyLabelMenu<Label: View>: View {
    let field: NoteField
    let model: NoteChromeModel
    @Binding var renaming: NoteField?
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            if field.kind != .checkbox {
                Button { model.present(.properties(field.key)) } label: { SwiftUI.Label("Edit", image: "Pencil") }
            }
            if !field.typed {
                Button { renaming = field } label: { SwiftUI.Label("Rename", image: "NoteEdit") }
            }
            Button(role: .destructive) {
                Haptics.impact(.light)
                model.set(field.key, nil)
            } label: { SwiftUI.Label(field.typed ? "Clear value" : "Remove property", image: "Trash") }
        } label: { label() }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel(field.name)
        .accessibilityHint("Rename or remove")
    }
}

extension View {
    /// The rename prompt for a loose property, shown while `field` is set.
    func renamesProperty(_ field: Binding<NoteField?>, model: NoteChromeModel) -> some View {
        modifier(RenameProperty(field: field, model: model))
    }
}

private struct RenameProperty: ViewModifier {
    @Binding var field: NoteField?
    let model: NoteChromeModel
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: field) { _, next in name = next?.name ?? "" }
            .alert("Rename property", isPresented: Binding(get: { field != nil }, set: { if !$0 { field = nil } })) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) { field = nil }
                Button("Rename") {
                    if let field, model.rename(field.key, to: name) { Haptics.notify(.success) } else { Haptics.notify(.warning) }
                    field = nil
                }
            } message: {
                Text("Letters and numbers; spaces become dashes.")
            }
    }
}

/// Lays its children out in rows, wrapping to the next row when one is full.
/// A child wider than a whole row gets the row's width and cuts itself short:
/// the layout is never wider than it was offered.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // The rows it was measured with: `bounds` can be a hair narrower than
        // the row that filled it, whose last chip would wrap with no room kept.
        for row in rows(width: proposal.width ?? .infinity, subviews: subviews) {
            var x = bounds.minX
            for (index, size) in row.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width { size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].width += spacing + size.width
            } else {
                rows.append(Row(width: size.width))
            }
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
            rows[rows.count - 1].items.append((index, size))
        }
        return rows
    }
}
