import SwiftUI

/// A new property: its name and what it holds. On a typed note it joins the
/// type, which the sheet says first, and the fields this note already has
/// outside the type are one tap away. On a note with no type the note
/// carries it as a loose key, its kind read back from the value.
struct AddPropertySheet: View {
    let model: NoteChromeModel
    let added: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = "text"
    @State private var adding = false
    @FocusState private var focused: Bool

    /// The kinds a value alone can say.
    private static let looseKinds = ["text", "number", "checkbox", "date", "multiselect", "rating", "relation"]

    private var type: NoteType? { model.types.first }
    private var key: String { NoteField.key(for: name) }
    private var taken: [String] { type?.fieldNames ?? model.fields.map(\.key) }
    private var problem: String? { NoteField.problem(naming: name, taken: taken, in: type?.name ?? "This note") }
    private var valid: Bool { !key.isEmpty && problem == nil && !adding }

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
                        .accessibilityIdentifier("property-name")
                } header: { SectionTitle(text: "Name") } footer: {
                    if let problem {
                        note(problem, Tokens.destructive)
                    } else if let type {
                        note("Every \(type.name) note gets it.", Tokens.textSecondary)
                    }
                }
                if let type { found(type) }
                Section {
                    ForEach(type == nil ? Self.looseKinds : TypeKinds.onTypedNote, id: \.self) { entry in
                        Button { kind = entry } label: {
                            KoreRow(glyph: TypeKinds.icon(entry), title: TypeKinds.label(entry), accessory: kind == entry ? .check : .none, glyphTint: Tokens.textMuted)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(.koreRow)
                        .listRowBackground(Color(token: kind == entry ? Tokens.accentSoft : Tokens.surface))
                        .listRowSeparator(.hidden)
                        .accessibilityAddTraits(kind == entry ? .isSelected : [])
                    }
                } header: { SectionTitle(text: "Type") }
            }
            .koreList()
            .navigationTitle(type.map { "New property in \($0.name)" } ?? "Add a property")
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

    private func note(_ text: String, _ ink: UIColor) -> some View {
        Text(text).font(.kore(.meta)).foregroundStyle(Color(token: ink))
    }

    /// What this note has and the type doesn't: a tap adds it to the type.
    @ViewBuilder private func found(_ type: NoteType) -> some View {
        let fields = model.fields.filter { !$0.typed && type.joining($0.key) == .offered }
        if !fields.isEmpty {
            Section {
                ForEach(fields) { field in
                    Button {
                        dismiss()
                        Task { await model.join(field, to: type) }
                    } label: {
                        KoreRow(glyph: field.icon, title: field.name, accessory: .value(field.display), glyphTint: Tokens.textMuted)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(.koreRow)
                    .listRowBackground(Color(token: Tokens.surface))
                    .listRowSeparator(.hidden)
                    .accessibilityHint("Adds it to all \(type.name) notes")
                }
            } header: { SectionTitle(text: "Already in this note") }
        }
    }

    private func create() {
        guard valid else { return }
        if let type { join(type) } else { addToNote() }
    }

    private func join(_ type: NoteType) {
        adding = true
        let property = TypeProperty(name: name.trimmingCharacters(in: .whitespaces), key: key, type: kind)
        Task {
            let joined = await model.add(property, to: type)
            adding = false
            dismiss()
            // Empty in this note: open it to fill it in.
            if joined, kind != "checkbox" { added(property.key) }
        }
    }

    private func addToNote() {
        let today = Date.now.formatted(.iso8601.year().month().day())
        let start: FrontmatterValue = switch kind {
        case "checkbox": .bool(false)
        case "number": .number(0)
        case "rating": .number(1)
        case "date": .string(today)
        case "multiselect": .list([])
        default: .string("")
        }
        model.set(key, start)
        Haptics.notify(.success)
        dismiss()
        // A text, link or list starts empty: open it to fill it in.
        if start == .string("") || start == .list([]) { added(key) }
    }
}
