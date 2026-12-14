import SwiftUI

/// The open note's properties in the rail, editable as in Tauri's
/// properties panel: every field its types declare (empty ones too, so a
/// value can be set), then the loose keys of its frontmatter. Each edit
/// goes through the live editor, so the text, the caret and the save loop
/// stay one.
struct NoteProperties: View {
    let path: String
    let text: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    /// The page's chrome (the note header), not properties.
    private static let chrome: Set<String> = ["icon", "cover", "cover_y"]

    var body: some View {
        let values = Dictionary(NoteText.frontmatterValues(text).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        let order = NoteText.frontmatterValues(text).map(\.key).filter { !Self.chrome.contains($0) }
        let fields = Self.unique(store.types(of: path).flatMap(\.properties))
        let loose = order.filter { key in !fields.contains { $0.key == key } }
        if !fields.isEmpty || !loose.isEmpty || session.livePath == path {
            RailSection(title: "Properties") {
                ForEach(fields, id: \.key) { field in
                    row(label: field.name, key: field.key) {
                        PropertyEditor(key: field.key, field: field, value: values[field.key], set: set)
                    }
                }
                ForEach(loose, id: \.self) { key in
                    row(label: RailProperty.label(key), key: key) {
                        PropertyEditor(key: key, field: nil, value: values[key], set: set)
                    }
                }
                RailRow(title: "Add property") { addProperty() }
            }
        }
    }

    private func row(label: String, key: String, @ViewBuilder editor: () -> some View) -> some View {
        HStack(alignment: .center, spacing: MacTokens.space3) {
            Text(label).foregroundStyle(MacTokens.textSecondary)
                .frame(width: 80, alignment: .leading).lineLimit(1)
            editor()
            Spacer(minLength: 0)
        }
        .font(MacTokens.row)
        .frame(minHeight: MacTokens.rowSingle)
        .padding(.horizontal, MacTokens.space2)
        .contextMenu {
            Button("Remove \(label)") { set(key, nil) }
        }
    }

    /// Writes one key through the open editor; the file itself when the
    /// rail outlives its editor for a frame.
    private func set(_ key: String, _ value: FrontmatterValue?) {
        if session.livePath == path, let handle = session.liveHandle {
            handle.rewrite { NoteText.settingProperty($0, key: key, value: value) }
            return
        }
        let vault = store.vault
        guard let text = try? vault.read(path) else { return }
        let next = NoteText.settingProperty(text, key: key, value: value)
        guard next != text, (try? vault.save(next, to: path, base: text)) != nil else { return }
        store.noteChangedOnDisk(path)
    }

    private func addProperty() {
        guard let name = FileActions.ask("Add property", message: "A name for the new property.", ok: "Add") else { return }
        let key = NoteField.key(for: name)
        guard !key.isEmpty, !Self.chrome.contains(key) else { return }
        set(key, .string(""))
    }

    /// A field two types both declare shows once, the first type's.
    private static func unique(_ fields: [SchemaProperty]) -> [SchemaProperty] {
        var seen = Set<String>()
        return fields.filter { seen.insert($0.key).inserted && !chrome.contains($0.key) }
    }
}

/// One property's value, edited in place by its kind.
private struct PropertyEditor: View {
    let key: String
    let field: SchemaProperty?
    let value: FrontmatterValue?
    let set: (String, FrontmatterValue?) -> Void
    @State private var picksDate = false

    private var kind: String {
        if let field { return field.type }
        switch value {
        case .bool: return "checkbox"
        case .number: return "number"
        case .list: return key == "tags" ? "tags" : "list"
        default: return "text"
        }
    }

    var body: some View {
        switch kind {
        case "checkbox":
            let on = checked
            Button { set(key, .bool(!on)) } label: { RailProperty(value: .bool(on), field: field, key: key) }
                .buttonStyle(.plain)
        case "select", "status":
            Menu {
                ForEach(field?.options ?? [], id: \.self) { option in
                    Toggle(option, isOn: Binding(get: { value?.text == option }, set: { _ in set(key, .string(option)) }))
                }
                if value != nil, value?.text.isEmpty == false {
                    Divider()
                    Button("Clear") { set(key, nil) }
                }
            } label: { shown }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
        case "multiselect":
            let picked = items
            Menu {
                ForEach(field?.options ?? [], id: \.self) { option in
                    Toggle(option, isOn: Binding(get: { picked.contains(option) }, set: { on in
                        let next = on ? picked + [option] : picked.filter { $0 != option }
                        set(key, next.isEmpty ? nil : .list(next))
                    }))
                }
            } label: { shown }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
        case "date":
            Button { picksDate = true } label: { shown }
                .buttonStyle(.plain)
                .popover(isPresented: $picksDate, arrowEdge: .leading) {
                    DateField(day: Self.isoDay.date(from: value?.text ?? ""),
                              pick: { day in set(key, .string(Self.isoDay.string(from: day))) },
                              clear: { set(key, nil); picksDate = false })
                }
        case "tags", "relation", "person", "formula", "rollup", "reverse", "created", "modified":
            if let value, !value.text.isEmpty { RailProperty(value: value, field: field, key: key) } else { empty }
        default:
            InlineField(text: value?.text ?? "", numeric: kind == "number", list: kind == "list") { typed in
                let words = typed.trimmingCharacters(in: .whitespaces)
                if words.isEmpty { set(key, field == nil ? .string("") : nil); return }
                switch kind {
                case "number": set(key, Double(words).map { .number($0) } ?? .string(words))
                case "list": set(key, .list(words.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }))
                default: set(key, .string(words))
                }
            }
        }
    }

    private var checked: Bool {
        switch value {
        case .bool(let on): return on
        case .none: return false
        case .some(let other): return !other.text.isEmpty && other.text != "false"
        }
    }

    private var items: [String] {
        switch value {
        case .list(let items): return items
        case .string(let text) where !text.isEmpty: return [text]
        default: return []
        }
    }

    @ViewBuilder private var shown: some View {
        if let value, !value.text.isEmpty { RailProperty(value: value, field: field, key: key) } else { empty }
    }

    private var empty: some View {
        Text("Empty").foregroundStyle(MacTokens.textMuted)
    }

    static var isoDay: DateFormatter { NoteProperties.isoDay }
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
struct InlineField: View {
    let text: String
    let numeric: Bool
    let list: Bool
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Empty", text: $draft)
            .textFieldStyle(.plain)
            .foregroundStyle(MacTokens.text)
            .monospacedDigit()
            .focused($focused)
            .onSubmit { send() }
            .onChange(of: focused) { _, now in if !now { send() } }
            .onAppear { draft = text }
            .onChange(of: text) { _, now in if !focused { draft = now } }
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
                RailRow(title: "Clear", action: clear)
            }
        }
        .padding(MacTokens.space3)
        .onAppear { shown = day ?? Date() }
    }
}
