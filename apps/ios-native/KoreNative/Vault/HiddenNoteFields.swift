import Foundation

/// The fields the person hid from the notes' properties, Notion's "Hide in
/// page". A choice about the vault, so every device agrees: `.kore.json` at
/// the vault root,
///
///     "properties": {
///       "hiddenInNote": ["created_by", "updated"],
///       "hiddenInType": { "person": ["company"] }
///     }
///
/// `hiddenInNote` hides a key from every note (core `tags/note-fields.ts`,
/// which the Tauri app reads too); `hiddenInType` only from the notes of one
/// type. Hidden fields fold with the empty ones: they never vanish, so a
/// hidden field can always be shown again.
struct HiddenNoteFields: Equatable {
    /// Hidden in every note.
    var everywhere: Set<String> = []
    /// Hidden in the notes of a type, by the type's key.
    var inType: [String: Set<String>] = [:]

    /// Whether the field `key` is hidden, `type` being the key of the type
    /// that declares it (nil: a loose field).
    func hides(_ key: String, of type: String?) -> Bool {
        everywhere.contains(key) || type.map { inType[$0]?.contains(key) == true } == true
    }

    // MARK: The vault's file

    private static let fileKey = "properties"

    static func load(root: URL) -> HiddenNoteFields {
        HiddenNoteFields(file: (try? ConnectorSettingsStore.readVaultFile(root: root)) ?? [:])
    }

    init(everywhere: Set<String> = [], inType: [String: Set<String>] = [:]) {
        self.everywhere = everywhere
        self.inType = inType
    }

    private init(file: [String: Any]) {
        let entry = file[Self.fileKey] as? [String: Any]
        everywhere = Self.keys(entry?["hiddenInNote"])
        for (type, keys) in entry?["hiddenInType"] as? [String: Any] ?? [:] {
            inType[NoteType.fold(type), default: []].formUnion(Self.keys(keys))
        }
    }

    private static func keys(_ value: Any?) -> Set<String> {
        Set((value as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    /// Hides `key`, or shows it again: in the notes of `type`, or in every
    /// note when nil.
    @discardableResult
    static func set(_ key: String, hidden: Bool, in type: String?, root: URL) throws -> HiddenNoteFields {
        try update(root: root) { fields in
            func change(_ keys: inout Set<String>) { if hidden { keys.insert(key) } else { keys.remove(key) } }
            if let type { change(&fields.inType[type, default: []]) } else { change(&fields.everywhere) }
        }
    }

    /// A type's tag was renamed: what its notes hide follows it.
    static func typeRenamed(from old: String, to new: String, root: URL) throws {
        guard load(root: root).inType[old] != nil else { return }
        try update(root: root) { fields in
            if let keys = fields.inType.removeValue(forKey: old) { fields.inType[new, default: []].formUnion(keys) }
        }
    }

    /// Applies `change` to what the file holds now, read right before
    /// writing, so what another device hid meanwhile stays, as does every
    /// other key of the file. Lists are stored sorted, as core writes them.
    @discardableResult
    private static func update(root: URL, _ change: (inout HiddenNoteFields) -> Void) throws -> HiddenNoteFields {
        var file = try ConnectorSettingsStore.readVaultFile(root: root)
        var fields = HiddenNoteFields(file: file)
        change(&fields)
        fields.inType = fields.inType.filter { !$0.value.isEmpty }
        var entry = file[fileKey] as? [String: Any] ?? [:]
        if !fields.everywhere.isEmpty || entry["hiddenInNote"] != nil { entry["hiddenInNote"] = fields.everywhere.sorted() }
        entry["hiddenInType"] = fields.inType.isEmpty ? nil : fields.inType.mapValues { $0.sorted() }
        file[fileKey] = entry
        let text = JSONText.stringify(file) + "\n"
        let url = root.appendingPathComponent(ConnectorSettingsStore.vaultFile)
        if (try? String(contentsOf: url, encoding: .utf8)) != text {
            try text.write(to: url, atomically: true, encoding: .utf8)
            Vault.wrote(url)
        }
        return fields
    }
}

extension VaultStore {
    /// Hides a field, or shows it, in the notes of `type` (nil: in every note).
    func setHidden(_ key: String, _ hidden: Bool, in type: String?) throws {
        hiddenFields = try HiddenNoteFields.set(key, hidden: hidden, in: type, root: vault.root)
        onLocalChange?(nil)
    }

    /// Reads the hidden fields again: another device may have changed them.
    func reloadHiddenFields() {
        let now = HiddenNoteFields.load(root: vault.root)
        if hiddenFields != now { hiddenFields = now }
    }
}
