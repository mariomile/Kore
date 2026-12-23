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
                      pick: { set(.string(NoteProperties.isoDay.string(from: $0))) },
                      clear: { set(nil) }, close: close)
        case "rating":
            ChoicePicker(prompt: "Pick a rating…", empty: "No such rating.", rows: ratings, close: close)
                .cardKeys(close: close)
        case "relation", "relations", "person":
            let held = self.held, many = property.type == "relations" || held.count > 1
            ChoicePicker(prompt: "Link a note", empty: "No notes found",
                         rows: { PickerChoice.notes($0, type: property.target, links: held, many: many, store: store) { next in
                             set(next.isEmpty ? nil : many ? .list(next) : .string(next[0]))
                         } },
                         close: close)
                .cardKeys(close: close)
        default:
            let multi = property.type == "multiselect"
            ChoicePicker(prompt: multi ? "Pick options…" : "Pick an option…", empty: "No options yet. Type one.",
                         rows: { PickerChoice.options($0, all: property.options, picked: held, colors: property.shownColors, multi: multi) { next in
                             set(next.isEmpty ? nil : multi ? .list(next) : .string(next[0]))
                         } },
                         close: close, width: ChoicePicker.width(showing: property.options))
                .cardKeys(close: close)
        }
    }

    private func ratings(_ query: String) -> [PickerChoice] {
        let now = value.flatMap { Double($0.text) }.map { Int($0) } ?? 0
        let stars = (1...5).reversed().filter { query.isEmpty || query == "\($0)" }.map { count in
            PickerChoice(id: "\(count)", title: TypeLens.stars(count), face: .icon("Star"), picked: count == now) { set(.number(Double(count))) }
        }
        return stars + (now > 0 && query.isEmpty ? [Self.clear { set(nil) }] : [])
    }

    private static func clear(_ run: @escaping () -> Void) -> PickerChoice {
        PickerChoice(id: "clear", title: "Clear", face: .icon("Close"), run: run)
    }
}
