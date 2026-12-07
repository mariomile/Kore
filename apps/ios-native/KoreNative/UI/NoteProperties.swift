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
                            Text(field.name).font(.inter(16, .medium))
                        }
                        .tint(Color(token: Tokens.accent))
                        .frame(minHeight: 44)
                        .listRowBackground(Color(token: Tokens.surface))
                    } else {
                        NavigationLink(value: field.key) {
                            HStack(spacing: Tokens.space3) {
                                Text(field.name)
                                    .font(.inter(16, .medium))
                                    .foregroundStyle(Color(token: Tokens.text))
                                Spacer(minLength: Tokens.space2)
                                Text(field.isEmpty ? "Empty" : field.display)
                                    .font(.inter(15))
                                    .foregroundStyle(Color(token: field.isEmpty ? Tokens.textMuted : Tokens.textSecondary))
                                    .lineLimit(1)
                            }
                            .frame(minHeight: 44)
                        }
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                }
                Button { adding = true } label: {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: "Plus", size: 20)
                        Text("Add a property").font(.inter(16, .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color(token: Tokens.surface))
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
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(token: Tokens.surfaceApp))
    }
}

/// A new property: its name and what it holds. The note carries it as a
/// loose key; its type is read back from the value, as Kore does for any
/// property no tag declares.
private struct AddPropertySheet: View {
    let model: NoteChromeModel
    let added: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = NoteField.Kind.text
    @FocusState private var focused: Bool

    private static let kinds: [(NoteField.Kind, String)] = [(.text, "Text"), (.number, "Number"), (.checkbox, "Checkbox"), (.date, "Date"), (.multiselect, "List"), (.rating, "Rating"), (.relation, "Link")]

    /// The frontmatter key for a name ("Read on" is `read-on`), as core's `propertyKeyForName`.
    private var key: String {
        name.precomposedStringWithCanonicalMapping.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
    }

    private var valid: Bool { !key.isEmpty && !NoteField.reserved.contains(key) && !model.fields.contains { $0.key == key } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Name", text: $name)
                        .font(.inter(16))
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(create)
                        .frame(minHeight: 44)
                        .listRowBackground(Color(token: Tokens.surface))
                } header: { SectionTitle(text: "Name") }
                Section {
                    ForEach(Self.kinds, id: \.0) { item in
                        Button { kind = item.0 } label: {
                            HStack {
                                Text(item.1).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                                Spacer(minLength: 0)
                                if kind == item.0 { KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.accent)) }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color(token: kind == item.0 ? Tokens.accentSoft : Tokens.surface))
                    }
                } header: { SectionTitle(text: "Type") }
            }
            .koreList()
            .navigationTitle("New property")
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
        UINotificationFeedbackGenerator().notificationOccurred(.success)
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
        .background(Color(token: Tokens.surfaceApp))
    }
}

// MARK: Text and number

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
                .font(.inter(17))
                .focused($focused)
                .padding(Tokens.space4)
                .frame(minHeight: 120, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                .padding(Tokens.space4)
        }
        .onAppear { focused = true }
        .onDisappear { commit() }
    }

    private func commit() {
        guard text != (field.value?.text ?? "") else { return }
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
                .font(.inter(17))
                .keyboardType(.decimalPad)
                .focused($focused)
                .padding(Tokens.space4)
                .frame(minHeight: 56, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                .padding(Tokens.space4)
        }
        .onAppear { focused = true }
        .onDisappear { commit() }
    }

    private func commit() {
        let typed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard typed != (field.value?.text ?? "") else { return }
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
        ScrollView {
            VStack(spacing: Tokens.space3) {
                DatePicker("Date", selection: Binding(get: { picked ?? .now }, set: { model.set(field.key, .string(Self.format.string(from: $0))) }), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(Color(token: Tokens.accent))
                if !field.isEmpty {
                    Button(role: .destructive) { model.set(field.key, nil) } label: {
                        Text("Clear").font(.inter(16, .medium)).frame(maxWidth: .infinity, minHeight: 44)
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
                        UISelectionFeedbackGenerator().selectionChanged()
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
                            Text(option).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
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
                    .font(.inter(16))
                    .submitLabel(.done)
                    .onSubmit(addTyped)
                    .frame(minHeight: 44)
                    .listRowBackground(Color(token: Tokens.surface))
            }
            if !chosen.isEmpty {
                Section {
                    Button(role: .destructive) { clear() } label: {
                        Text("Clear").font(.inter(16, .medium)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .listRowBackground(Color(token: Tokens.surface))
                }
            }
        }
        .koreList()
    }

    private func toggle(_ option: String, chosen: Set<String>) {
        UISelectionFeedbackGenerator().selectionChanged()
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
        let notes = store.notes
            .filter { note in targets.map { $0.contains(note.path) } ?? true }
            .filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            .prefix(60)
        List {
            if !linked.isEmpty {
                Section {
                    ForEach(linked, id: \.self) { link in
                        Button { unlink(link, linked: linked) } label: {
                            HStack {
                                Text(NoteField.linkLabel(link)).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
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
                            .font(.inter(16, .medium))
                            .foregroundStyle(Color(token: Tokens.text))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color(token: Tokens.surface))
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

    private func link(_ note: NoteSummary, linked: [String]) {
        UISelectionFeedbackGenerator().selectionChanged()
        let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let value = "[[\(stem)]]"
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
