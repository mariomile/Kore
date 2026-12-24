import Foundation

/// A field as a note lists it, whichever app draws the row.
protocol ListedField: Identifiable {
    var key: String { get }
    /// The key of the type that declares it, nil for a loose field.
    var owner: String? { get }
    /// Nothing to read in it. A checkbox never counts: unticked is an answer.
    var isBlank: Bool { get }
}

/// How a note lists its fields. The filled fields of its types stand open;
/// one quiet line under them holds the rest in two closed groups: "3 empty"
/// (the types' fields with nothing to read, or hidden) and "3 not in Person"
/// (what only this note's file carries). A note with no type has only its own
/// fields, so they stand where a type's would and nothing is outside.
struct FieldGroups<Field: ListedField> {
    /// The fields that stand open.
    let shown: [Field]
    /// The empty and hidden fields.
    let folded: [Field]
    /// The fields none of the note's types declares, but for the hidden ones.
    let loose: [Field]
    /// The folded group's toggle, nil when it holds nothing.
    let foldedLabel: String?
    /// The loose group's toggle, nil when it holds nothing.
    let looseLabel: String?

    /// The keys that keep their place while the person works on them, so no
    /// row moves under the pointer or the keyboard: `emptied` stay open,
    /// `filled` stay in the folded group they were filled in.
    init(_ fields: [Field], types: [NoteType], hidden: HiddenNoteFields, emptied: Set<String> = [], filled: Set<String> = []) {
        let hiddenKeys = Set(fields.filter { hidden.hides($0.key, of: $0.owner) }.map(\.key))
        let isOutside = { (field: Field) in !types.isEmpty && field.owner == nil }
        let own = fields.filter { !isOutside($0) }
        let stands = { (field: Field) in
            !hiddenKeys.contains(field.key) && (field.isBlank ? emptied.contains(field.key) : !filled.contains(field.key))
        }
        let folded = own.filter { !stands($0) } + fields.filter { isOutside($0) && hiddenKeys.contains($0.key) }
        let loose = fields.filter { isOutside($0) && !hiddenKeys.contains($0.key) }
        shown = own.filter(stands)
        self.folded = folded
        self.loose = loose
        foldedLabel = folded.isEmpty ? nil
            : "\(folded.count) " + (hiddenKeys.isEmpty ? "empty" : folded.count == hiddenKeys.count ? "hidden" : "empty or hidden")
        looseLabel = loose.isEmpty ? nil : "\(loose.count) not in " + (types.count == 1 ? types[0].name : "its types")
    }
}
