import Foundation

/// A type about to be made: its name and the ready schema it starts from.
struct NewType {
    var name = ""
    var preset: TypePreset?

    /// The tag its notes carry.
    var tag: String { NoteType.fold(name).split(whereSeparator: \.isWhitespace).joined(separator: "-") }

    /// Why it can't be made under this name; nil when it can, or while the
    /// name is empty.
    func problem(among types: [NoteType]) -> String? {
        if tag.isEmpty { return nil }
        if types.contains(where: { $0.key == tag }) { return "You already have a type called \(name.trimmingCharacters(in: .whitespaces))." }
        return TagRename.isTagName(tag) ? nil : "Start with a letter, then letters, numbers, - or _."
    }

    func canCreate(among types: [NoteType]) -> Bool { !tag.isEmpty && problem(among: types) == nil }

    /// Picking a schema names the type after it, unless the person named it.
    mutating func pick(_ next: TypePreset) {
        if name.trimmingCharacters(in: .whitespaces).isEmpty || name == preset?.name { name = next.name }
        preset = next
    }
}

extension VaultStore {
    /// Writes the type's definition and reads the types again. A tag note
    /// already there keeps its words.
    func create(_ new: NewType) async throws -> String {
        var definition = vault.typeDefinition(new.tag)
        definition.tag = new.tag
        if let preset = new.preset {
            definition.properties = preset.seeded
            definition.icon = definition.icon ?? preset.storedIcon
        }
        try vault.save(definition)
        noteChangedOnDisk(definition.path)
        await reloadTypes()
        return new.tag
    }
}
