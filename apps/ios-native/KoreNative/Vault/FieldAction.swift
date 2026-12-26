import Foundation

/// One thing a note's page offers for a field, in the words both apps use.
/// The apps only draw it and carry it out.
struct FieldAction: Equatable {
    enum Kind: Equatable {
        /// In the notes of the type with this key, or in every note (nil).
        case hide(in: String?), show(in: String?)
        /// The field becomes one of the type's.
        case join(NoteType)
        /// The type has the field in other capitals: said, never done.
        case taken
        /// Takes the value away; the type keeps the field.
        case clear
        /// Takes the field out of this note.
        case remove
    }

    let kind: Kind
    let title: String
    /// It takes a value out of the note.
    var isDestructive: Bool { kind == .clear || kind == .remove }

    /// What `field` offers in a note of `types`. A field of a type, or of a
    /// note with none, can hide; one from outside the types can join them. A
    /// field hidden in every note can only be shown again in every note.
    static func all<Field: ListedField>(for field: Field, types: [NoteType], hidden: HiddenNoteFields) -> [FieldAction] {
        let type = types.first { $0.key == field.owner }
        let everywhere = hidden.everywhere.contains(field.key)
        var actions: [FieldAction] = []
        if type != nil || types.isEmpty || everywhere {
            let scope = everywhere ? nil : type?.key
            let place = types.isEmpty ? "notes" : everywhere ? "all notes" : "\(type?.name ?? "") notes"
            actions.append(hidden.hides(field.key, of: field.owner)
                ? FieldAction(kind: .show(in: scope), title: "Show in \(place)")
                : FieldAction(kind: .hide(in: scope), title: "Hide in \(place)"))
        }
        if type == nil {
            for type in types {
                switch type.joining(field.key) {
                case .offered?: actions.append(FieldAction(kind: .join(type), title: "Add to all \(type.name) notes"))
                case .has(let twin)?: actions.append(FieldAction(kind: .taken, title: "\(type.name) already has \(twin)"))
                case nil: break
                }
            }
            actions.append(FieldAction(kind: .remove, title: types.isEmpty ? "Remove property" : "Remove from this note"))
        } else if !field.isBlank {
            actions.append(FieldAction(kind: .clear, title: "Clear value"))
        }
        return actions
    }

    /// What the page says once `name` is hidden: "Company hidden in Person notes".
    func hiddenNotice(_ name: String) -> String { name + title.replacingOccurrences(of: "Hide in ", with: " hidden in ") }
}
