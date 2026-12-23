import SwiftUI

/// What opens over a cell being edited when words typed in place would not
/// do: a field's options, a calendar, the notes a relation can point at, or
/// the stars.
struct CollectionCellEditor: View {
    let property: SchemaProperty
    let value: FrontmatterValue?
    let set: (FrontmatterValue?) -> Void
    /// The popover closed, whoever closed it.
    let done: () -> Void
    @Environment(VaultStore.self) private var store
    @State private var shown = false

    /// Whether the cell itself takes the typing (Title, which has no property, does).
    static func isInline(_ property: SchemaProperty?) -> Bool {
        guard let property else { return true }
        return !["select", "status", "multiselect", "date", "relation", "relations", "person", "rating"].contains(property.type)
    }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .popover(isPresented: $shown, arrowEdge: .bottom) { picker }
            .onAppear { shown = true }
            .onChange(of: shown) { if !shown { done() } }
    }

    private func close() { shown = false }

    private var held: [String] { value?.items.filter { !$0.isEmpty } ?? [] }

    @ViewBuilder private var picker: some View {
        switch property.type {
        case "date":
            DateField(day: NoteProperties.isoDay.date(from: String((value?.text ?? "").prefix(10))),
                      pick: { set(.string(NoteProperties.isoDay.string(from: $0))); close() },
                      clear: { set(nil); close() })
        case "rating":
            ChoicePicker(prompt: "Pick a rating…", empty: "No such rating.", rows: ratings, close: close)
        case "relation", "relations", "person":
            ChoicePicker(prompt: "Link a note…", empty: "No notes match.", rows: links, close: close)
        default:
            let multi = property.type == "multiselect"
            ChoicePicker(prompt: multi ? "Pick options…" : "Pick an option…", empty: "No options yet. Type one.",
                         rows: { PickerChoice.options($0, all: property.options, picked: held, colors: property.shownColors, multi: multi) { next in
                             set(next.isEmpty ? nil : multi ? .list(next) : .string(next[0]))
                         } },
                         close: close, width: ChoicePicker.width(showing: property.options))
        }
    }

    private func ratings(_ query: String) -> [PickerChoice] {
        let now = value.flatMap { Double($0.text) }.map { Int($0) } ?? 0
        let stars = (1...5).reversed().filter { query.isEmpty || query == "\($0)" }.map { count in
            PickerChoice(id: "\(count)", title: TypeLens.stars(count), face: .icon("Star"), picked: count == now) { set(.number(Double(count))) }
        }
        return stars + (now > 0 && query.isEmpty ? [Self.clear { set(nil) }] : [])
    }

    /// The notes the relation holds, then the latest ones it could: of the
    /// field's own type when it names one.
    private func links(_ query: String) -> [PickerChoice] {
        let many = property.type == "relations" || held.count > 1
        let holds = Set(held.map(RelationLink.target))
        let pool = property.target.flatMap { $0.isEmpty ? nil : store.notes(ofType: $0) } ?? store.notes
        let notes = pool.filter { query.isEmpty || $0.matches(query) }.sorted { $0.modified > $1.modified }
        let (linked, others) = (notes.filter { holds.contains(RelationLink.name(of: $0)) }, notes.filter { !holds.contains(RelationLink.name(of: $0)) })
        let rows = (linked + others.prefix(12)).map { note in
            let name = RelationLink.name(of: note), on = holds.contains(name)
            return PickerChoice(id: note.path, title: note.displayTitle, face: .icon("Note"), trailing: note.folder.isEmpty ? nil : note.folder,
                                picked: on, keepsOpen: many) {
                let rest = held.filter { RelationLink.target($0) != name }
                let next = on ? rest : (many ? rest : []) + ["[[\(name)]]"]
                set(next.isEmpty ? nil : many ? .list(next) : .string(next[0]))
            }
        }
        return rows + (!held.isEmpty && query.isEmpty ? [Self.clear { set(nil) }] : [])
    }

    private static func clear(_ run: @escaping () -> Void) -> PickerChoice {
        PickerChoice(id: "clear", title: "Clear", face: .icon("Close"), run: run)
    }
}
