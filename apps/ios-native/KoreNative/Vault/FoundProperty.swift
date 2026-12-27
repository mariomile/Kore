import Foundation

/// A property the notes of a type hold and the type does not declare: how
/// many of them hold it, and what it would be as a field of the type.
struct FoundProperty: Identifiable, Equatable {
    let key: String
    let count: Int
    /// Kore's property type, guessed from the values.
    let type: String
    /// The values a choice would offer, the most used first.
    let options: [String]
    var id: String { key }

    init(key: String, values: [FrontmatterValue]) {
        self.key = key
        count = values.count
        type = Self.type(of: values)
        options = ["select", "multiselect"].contains(type) ? Self.choices(values) : []
    }

    /// "In 48 notes · backlog, active".
    var summary: String {
        "In \(count) \(count == 1 ? "note" : "notes")" + (options.isEmpty ? "" : " \u{00B7} " + options.prefix(3).joined(separator: ", "))
    }

    /// The field the type gets. The values in the notes match it by their key.
    var property: TypeProperty {
        var property = TypeProperty(name: key, key: key, type: type)
        options.forEach { property.addOption($0) }
        return property
    }

    // MARK: Reading the kind from the values

    /// A choice has few, short values that come back from note to note.
    private static let mostOptions = 12, longestOption = 30

    private static func type(of values: [FrontmatterValue]) -> String {
        guard !values.isEmpty else { return "text" }
        if values.allSatisfy({ if case .bool = $0 { true } else { false } }) { return "checkbox" }
        if values.allSatisfy({ if case .number = $0 { true } else { false } }) { return "number" }
        let items = values.flatMap(\.items)
        let isWords = values.allSatisfy { switch $0 { case .string, .list: true; default: false } }
        guard isWords else { return "text" }
        let isList = values.contains { if case .list = $0 { true } else { false } }
        if items.allSatisfy({ $0.hasPrefix("[[") && $0.hasSuffix("]]") }) { return isList ? "relations" : "relation" }
        if isList { return "multiselect" }
        if items.allSatisfy(isDay) { return "date" }
        if items.allSatisfy({ $0.hasPrefix("https://") || $0.hasPrefix("http://") }) { return "url" }
        if items.allSatisfy(isEmail) { return "email" }
        let distinct = Set(items)
        let isChoice = distinct.count <= mostOptions && distinct.count * 2 <= items.count
            && distinct.allSatisfy { $0.count <= longestOption && !$0.contains("\n") }
        return isChoice ? "select" : "text"
    }

    private static func isDay(_ text: String) -> Bool {
        text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    private static func isEmail(_ text: String) -> Bool {
        text.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }

    private static func choices(_ values: [FrontmatterValue]) -> [String] {
        TypeEditing.optionUseCounts(values).sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
    }

    /// The one of `declared` (a type's keys and names) that `key` repeats,
    /// whatever its capitals: beside it, the type would list one field twice.
    static func twin(of key: String, in declared: [String]) -> String? {
        declared.first { $0.lowercased() == key.lowercased() }
    }

    /// Whether `key` can become a field of a type that declares `declared`.
    static func canJoin(_ key: String, declared: [String]) -> Bool {
        let whole = NSRange(key.startIndex..., in: key)
        return !NoteField.reserved.contains(key) && TypeDefinition.keyPattern.firstMatch(in: key, range: whole) != nil
            && twin(of: key, in: declared) == nil
    }
}

extension NoteType {
    /// The names and the keys of its fields, inherited ones too.
    var fieldNames: [String] { properties.flatMap { [$0.name, $0.key] } }

    /// What a note's loose key can do with this type.
    enum Joining: Equatable {
        /// It can become a field of the type.
        case offered
        /// The type has this field, the same but for its capitals.
        case has(String)
    }

    /// Nil when a type can't hold a field of that name.
    func joining(_ key: String) -> Joining? {
        let names = fieldNames
        if let twin = FoundProperty.twin(of: key, in: names) { return .has(twin) }
        return FoundProperty.canJoin(key, declared: names) ? .offered : nil
    }
}

extension NoteField {
    /// Why a new field of `owner` can't be called `name`, nil when it can (or
    /// while nothing is typed). `taken`: the names and keys already in use.
    static func problem(naming name: String, taken: [String], in owner: String) -> String? {
        let key = key(for: name)
        if key.isEmpty { return nil }
        if reserved.contains(key) { return "Kore keeps this name for itself." }
        let twin = FoundProperty.twin(of: key, in: taken) ?? FoundProperty.twin(of: name.trimmingCharacters(in: .whitespaces), in: taken)
        return twin.map { "\(owner) already has \($0)." }
    }
}

extension Vault {
    /// The properties `paths` hold beyond `declared`, the most common first.
    func foundProperties(in paths: [String], declared: [String]) -> [FoundProperty] {
        var values: [String: [FrontmatterValue]] = [:]
        for (_, entries) in frontmatter(of: paths) {
            for (key, value) in entries where !value.items.isEmpty { values[key, default: []].append(value) }
        }
        return values.filter { FoundProperty.canJoin($0.key, declared: declared) }
            .map { FoundProperty(key: $0.key, values: $0.value) }
            .sorted { ($1.count, $0.key) < ($0.count, $1.key) }
    }

    /// `key` as a field of a type, its kind read from what the notes at
    /// `paths` hold. The note in front of the person counts with the `value`
    /// it shows, which may not be in its file yet.
    func foundProperty(_ key: String, in paths: [String], shown value: FrontmatterValue?, at path: String) -> FoundProperty {
        let others = frontmatter(of: paths.filter { $0 != path }).values.compactMap { $0[key] }
        return FoundProperty(key: key, values: ([value].compactMap { $0 } + others).filter { !$0.items.isEmpty })
    }

    /// Adds `property` to `type`. Only the type's note is written. Nil when
    /// the type already has the key.
    func declare(_ property: TypeProperty, on type: NoteType) throws -> DeclaredProperty? {
        let before = try read(type.path)
        var definition = TypeDefinition.read(tag: type.tag, text: before)
        guard !definition.properties.contains(where: { $0.key == property.key }) else { return nil }
        definition.properties.append(property)
        let after = try definition.written(over: before)
        _ = try save(after, to: type.path, base: before)
        return DeclaredProperty(key: property.key, type: type, before: before, after: after)
    }

    /// Takes a declared property back off its type: the type's note as it
    /// was, or without the property alone when it was edited since. The
    /// values stay in the notes.
    func undo(_ declared: DeclaredProperty) throws {
        let now = try read(declared.type.path)
        var text = declared.before
        if now != declared.after {
            var definition = TypeDefinition.read(tag: declared.type.tag, text: now)
            definition.properties.removeAll { $0.key == declared.key }
            text = try definition.written(over: now)
        }
        _ = try save(text, to: declared.type.path, base: now)
    }
}

/// A property a type was just given, and what its note was before.
struct DeclaredProperty {
    let key: String
    let type: NoteType
    fileprivate let before: String
    fileprivate let after: String
}

extension TypeDefinition {
    /// The found properties that still have a place: not the ones this
    /// draft, or a type of `types` it builds on, already has.
    func open(_ found: [FoundProperty], types: [NoteType]) -> [FoundProperty] {
        let inherited = types.filter { parents.contains($0.key) }.flatMap(\.fieldNames)
        let declared = properties.flatMap { [$0.name, $0.key] } + inherited
        return found.filter { FoundProperty.canJoin($0.key, declared: declared) }
    }
}

extension VaultStore {
    /// The notes of the type `key` itself, not of one nested under it.
    private func notes(ofExactly key: String) -> [String] {
        noteTags.filter { $0.value.contains(key) }.map(\.key)
    }

    /// What the notes of the type `key` hold beyond `declared`.
    func foundProperties(ofType key: String, declared: [String]) async -> [FoundProperty] {
        let vault = self.vault, paths = notes(ofExactly: key)
        return await Task.detached(priority: .userInitiated) { vault.foundProperties(in: paths, declared: declared) }.value
    }

    /// Makes a key the note at `path` holds, with the `value` it shows, a
    /// field of `type`.
    func declare(looseKey key: String, shown value: FrontmatterValue?, at path: String, on type: NoteType) async throws -> DeclaredProperty? {
        let vault = self.vault, paths = notes(ofExactly: type.key)
        let found = await Task.detached(priority: .userInitiated) { vault.foundProperty(key, in: paths, shown: value, at: path) }.value
        return try await declare(found.property, on: type)
    }

    /// Nil when the type already had the field: nothing was written.
    func declare(_ property: TypeProperty, on type: NoteType) async throws -> DeclaredProperty? {
        let declared = try vault.declare(property, on: type)
        await typeChanged(type)
        return declared
    }

    func undo(_ declared: DeclaredProperty) async throws {
        try vault.undo(declared)
        await typeChanged(declared.type)
    }

    private func typeChanged(_ type: NoteType) async {
        noteChangedOnDisk(type.path)
        await reloadTypes()
    }
}
