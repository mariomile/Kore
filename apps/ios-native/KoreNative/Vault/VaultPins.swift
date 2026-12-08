import Foundation

/// A folder or a type pinned on the Notes home. Pins are a choice about the
/// vault, so every device shares them: `.kore.json` at the vault root, key
/// `pinned`, in order:
///
///     "pinned": [
///       { "folder": "daily", "label": "Daily" },
///       { "folder": "Active/Projects" },
///       { "type": "person" }
///     ]
///
/// `label` renames the row without renaming the folder. Pinned notes stay
/// where Kore keeps them, `pinned:` in the note's frontmatter, and follow the
/// pinned folders and types. Every other key of the file is kept on write.
struct VaultPin: Hashable, Identifiable, Sendable {
    enum Kind: String, Sendable { case folder, type }

    let kind: Kind
    /// The folder's graph-relative path, or the type's folded tag.
    let target: String
    var label: String?

    var id: String { kind.rawValue + ":" + target }

    static let fileKey = "pinned"

    init(kind: Kind, target: String, label: String? = nil) {
        self.kind = kind
        self.target = target
        self.label = label
    }

    init?(json: Any) {
        guard let map = json as? [String: Any] else { return nil }
        let label = (map["label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if let folder = map["folder"] as? String {
            let path = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            self.init(kind: .folder, target: path, label: label)
        } else if let type = map["type"] as? String, !type.isEmpty {
            self.init(kind: .type, target: NoteType.fold(type), label: label)
        } else {
            return nil
        }
    }

    var json: [String: Any] {
        var map: [String: Any] = [kind.rawValue: target]
        if let label { map["label"] = label }
        return map
    }

    static func load(root: URL) -> [VaultPin] {
        let file = (try? ConnectorSettingsStore.readVaultFile(root: root)) ?? [:]
        var seen = Set<String>()
        return ((file[fileKey] as? [Any]) ?? []).compactMap(VaultPin.init(json:)).filter { seen.insert($0.id).inserted }
    }

    /// Writes `pins` in place of the file's `pinned`, every other key kept.
    static func save(_ pins: [VaultPin], root: URL) throws {
        var file = try ConnectorSettingsStore.readVaultFile(root: root)
        file[fileKey] = pins.map(\.json)
        let text = JSONText.stringify(file) + "\n"
        let url = root.appendingPathComponent(ConnectorSettingsStore.vaultFile)
        if (try? String(contentsOf: url, encoding: .utf8)) != text { try text.write(to: url, atomically: true, encoding: .utf8) }
    }
}

// MARK: Types and pins on the store

extension VaultStore {
    /// Reads the types, every note's frontmatter tags and the pins. Cheap
    /// enough to rerun after a sync: `tags/` is small and only note heads are read.
    func loadOrganization() async {
        let vault = self.vault
        let paths = notes.map(\.path)
        let (types, tags, pins) = await Task.detached(priority: .userInitiated) {
            (vault.noteTypes(), vault.frontmatterTags(of: paths), VaultPin.load(root: vault.root))
        }.value
        self.types = types
        noteTags = tags
        self.pins = pins
    }

    func type(_ key: String) -> NoteType? { types.first { $0.key == key } }

    /// The note's types: its typed frontmatter tags, in the order it lists them.
    func types(of path: String) -> [NoteType] {
        (noteTags[path] ?? []).compactMap { key in types.first { $0.key == key } }
    }

    /// Every note of a type, in the list's order.
    func notes(ofType key: String) -> [NoteSummary] {
        notes.filter { noteTags[$0.path]?.contains(key) == true }
    }

    /// The type whose home is `folder`, when one is linked to it.
    func type(homedIn folder: String) -> NoteType? {
        let wanted = NoteType.fold(folder)
        return types.first { $0.homeFolder.map(NoteType.fold) == wanted }
    }

    /// A saved note's tags may have changed: its row in the map follows.
    func noteTagsChanged(path: String, text: String) {
        let tags = Vault.typedTags(String(text.prefix(4096)))
        if noteTags[path] != (tags.isEmpty ? nil : tags) { noteTags[path] = tags.isEmpty ? nil : tags }
        if path.hasPrefix("tags/") { Task { await reloadTypes() } }
    }

    func reloadTypes() async {
        let vault = self.vault
        types = await Task.detached(priority: .userInitiated) { vault.noteTypes() }.value
    }

    // MARK: Pins

    func isPinned(folder: String) -> Bool { pins.contains { $0.kind == .folder && $0.target == folder } }
    func isPinned(type key: String) -> Bool { pins.contains { $0.kind == .type && $0.target == key } }

    func pin(_ pin: VaultPin) {
        guard !pins.contains(where: { $0.id == pin.id }) else { return }
        savePins(pins + [pin])
    }

    func unpin(_ id: String) {
        savePins(pins.filter { $0.id != id })
    }

    func movePins(from source: IndexSet, to destination: Int) {
        var next = pins
        next.move(fromOffsets: source, toOffset: destination)
        savePins(next)
    }

    func savePins(_ next: [VaultPin]) {
        pins = next
        let root = vault.root
        Task.detached(priority: .userInitiated) { try? VaultPin.save(next, root: root) }
        onLocalChange?()
    }
}
