import SwiftUI

/// The two questions a new relation asks, each in Kore's picker at the
/// pointer: what the relation is called, then which note it is with.
@MainActor
struct RelationPicker {
    let near: Nearby
    let editor: RelationEditor
    let store: VaultStore
    /// Notes listed before a search narrows them.
    static let shown = 8

    /// `end` is the note it is with, when that is known; `current` the one to change.
    func pickRelation(with end: RelationGroup.End? = nil, insteadOf current: RelationGroup.Written? = nil, _ then: @escaping (RelationGroup.Written) -> Void) {
        let used = near.relations, center = near.center.note.displayTitle
        let replaced = end.map { editor.replacements(with: $0) } ?? { _ in nil }
        ChoicePopover.show(prompt: "Relation name…", empty: RelationChoice.nothing(used: used),
                           note: { RelationChoice.refusal(of: $0, used: used) }) { query in
            RelationChoice.matching(query, used: used, center: center, except: current).map { choice in
                PickerChoice(id: choice.id, section: choice.section, title: choice.title, face: .icon(choice.isNew ? "Plus" : "WikiLink"),
                             trailing: replaced(choice.written).map { "Replaces “\($0)”" } ?? choice.count.map(String.init)) { then(choice.written) }
            }
        }
    }

    func pickNote(for relation: RelationGroup.Written, _ then: @escaping (RelationGroup.End) -> Void) {
        let held = near.holds(relation).union([near.center.id])
        let replaced = editor.replacements()(relation)
        ChoicePopover.show(prompt: "\(Relation.label(relation.relation, relation.side)): which note?", empty: "No note with that name.",
                           note: { _ in replaced.map { "Holds one note: this replaces “\($0)”." } }) { query in
            PickerChoice.notes(query, limit: Self.shown, in: store, without: held) { note in
                let vault = store.vault
                Task {
                    if let linked = await cancellableDetached({ vault.linkedNote(note.path) }) { then(.note(linked)) }
                }
            }
        }
    }
}

extension PickerChoice {
    /// Notes by name, the newest first, each with its folder: asked of the
    /// index, so a key costs the same in a large vault.
    @MainActor static func notes(_ query: String, limit: Int, in store: VaultStore, without left: Set<String> = [],
                                 pick: @escaping (NoteSummary) -> Void) -> [PickerChoice] {
        store.vault.titled(query, limit: limit + left.count).filter { !left.contains($0.path) }.prefix(limit).map { note in
            PickerChoice(id: note.path, title: note.displayTitle, face: .icon("Note"), trailing: note.folder.isEmpty ? nil : note.folder) { pick(note) }
        }
    }
}
