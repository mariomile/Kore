import Foundation

/// A folder, a type or a live page pinned on the Notes home. Pins are a choice about the
/// vault, so every device shares them: `.kore.json` at the vault root, key
/// `pinned`, in order:
///
///     "pinned": [
///       { "folder": "daily", "label": "Daily" },
///       { "folder": "Active/Projects" },
///       { "type": "person" }
///     ]
///
/// Pages have a list of their own, `"pinnedPages": ["Pages/People.html"]`: an
/// older Kore, which writes back only the pins it knows, leaves it alone.
///
/// `label` renames the row without renaming the folder. Pinned notes stay
/// where Kore keeps them, `pinned:` in the note's frontmatter, and follow the
/// pinned folders and types. Every other key of the file is kept on write.
struct VaultPin: Hashable, Identifiable, Sendable {
    enum Kind: String, Sendable { case folder, type, page }

    let kind: Kind
    /// The folder's or the page's graph-relative path, or the type's folded tag.
    let target: String
    var label: String?

    var id: String { kind.rawValue + ":" + target }

    static let fileKey = "pinned"
    static let pagesKey = "pinnedPages"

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
            guard !path.isEmpty else { return nil }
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
        pins(in: (try? ConnectorSettingsStore.readVaultFile(root: root)) ?? [:])
    }

    private static func pins(in file: [String: Any]) -> [VaultPin] {
        var seen = Set<String>()
        let places = ((file[fileKey] as? [Any]) ?? []).compactMap(VaultPin.init(json:))
        let pages = ((file[pagesKey] as? [Any]) ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }.map { VaultPin(kind: .page, target: $0) }
        return (places + pages).filter { seen.insert($0.id).inserted }
    }

    /// Applies `change` to the pins the file holds now, read right before
    /// writing, so a pin or key another device wrote meanwhile is kept
    /// (`updateVaultPins`). Every other key of the file is kept.
    @discardableResult
    static func update(root: URL, _ change: ([VaultPin]) -> [VaultPin]) throws -> [VaultPin] {
        var next: [VaultPin] = []
        try ConnectorSettingsStore.updateVaultFile(root: root) { file in
            next = change(pins(in: file))
            file[fileKey] = next.filter { $0.kind != .page }.map(\.json)
            let pages = next.filter { $0.kind == .page }.map(\.target)
            file[pagesKey] = pages.isEmpty ? nil : pages
        }
        return next
    }

    static func toggled(_ pin: VaultPin, in pins: [VaultPin]) -> [VaultPin] {
        pins.contains { $0.id == pin.id } ? pins.filter { $0.id != pin.id } : pins + [pin]
    }

    /// `pin` back among `pins`, after the nearest one that `order` lists before it.
    static func placed(_ pin: VaultPin, in pins: [VaultPin], orderedAs order: [String]) -> [VaultPin] {
        guard !pins.contains(where: { $0.id == pin.id }) else { return pins }
        let before = order.prefix { $0 != pin.id }
        let place = pins.lastIndex { before.contains($0.id) }.map { $0 + 1 } ?? 0
        var next = pins
        next.insert(pin, at: place)
        return next
    }

    /// `id` moved to where `target` is (a drag onto that row).
    static func moved(_ id: String, onto target: String, in pins: [VaultPin]) -> [VaultPin] {
        guard id != target, let from = pins.firstIndex(where: { $0.id == id }), let to = pins.firstIndex(where: { $0.id == target }) else { return pins }
        var next = pins
        next.insert(next.remove(at: from), at: to)
        return next
    }
}

// MARK: Types and pins on the store

extension VaultStore {
    /// Reads the types, every note's member tags, the pins and the hidden fields.
    func loadOrganization() async {
        let vault = self.vault
        let (types, tags, pins) = await Task.detached(priority: .userInitiated) {
            (vault.noteTypes(), vault.memberTags(), VaultPin.load(root: vault.root))
        }.value
        self.types = types
        noteTags = tags
        self.pins = pins
        // Read now, not with the rest: a field hidden meanwhile stays hidden.
        reloadHiddenFields()
    }

    func type(_ key: String) -> NoteType? { types.first { $0.key == key } }

    /// The note's types: its typed member tags, in the order it lists them.
    func types(of path: String) -> [NoteType] {
        (noteTags[path] ?? []).compactMap { key in types.first { $0.key == key } }
    }

    /// Every note of a type, of one nested under it (`work` takes
    /// `work/deep`) or of one that builds on it, in the list's order.
    /// `ownOnly` leaves out the types that build on it.
    func notes(ofType key: String, ownOnly: Bool = false) -> [NoteSummary] {
        notes(notes, ofType: key, ownOnly: ownOnly)
    }

    /// The ones of `listed` that `notes(ofType:)` takes.
    func notes(_ listed: [NoteSummary], ofType key: String, ownOnly: Bool = false) -> [NoteSummary] {
        let span = ownOnly ? [key] : [key] + types.building(on: key)
        return listed.filter { carries($0.path, anyOf: span) }
    }

    /// The notes of the type `key`, as `notes(ofType:)` counts them.
    func members(of key: String) -> [String] {
        let span = [key] + types.building(on: key)
        return noteTags.keys.filter { carries($0, anyOf: span) }
    }

    private func carries(_ path: String, anyOf keys: [String]) -> Bool {
        noteTags[path]?.contains { tag in keys.contains { tag == $0 || tag.hasPrefix($0 + "/") } } == true
    }

    /// `notes(ofType:).count`, from one pass over the list for every type:
    /// the Notes home asks for each type on every redraw. An empty key asks
    /// for the notes with no type.
    func noteCount(ofType key: String) -> Int {
        // Read both, so a view asking is redrawn when either changes.
        let (notes, noteTags, known) = (notes, noteTags, Set(types.map(\.key)))
        if let typeCounts { return typeCounts[key] ?? 0 }
        var counts: [String: Int] = [:]
        let bases = types.bases
        for note in notes {
            let own = (noteTags[note.path] ?? []).flatMap(TagCount.prefixes)
            for type in Set(own + own.flatMap { bases[$0] ?? [] }) { counts[type, default: 0] += 1 }
            if noteTags[note.path]?.contains(where: known.contains) != true { counts["", default: 0] += 1 }
        }
        typeCounts = counts
        return counts[key] ?? 0
    }

    /// The type whose home is `folder`, when one is linked to it.
    func type(homedIn folder: String) -> NoteType? {
        let wanted = NoteType.fold(folder)
        return types.first { $0.homeFolder.map(NoteType.fold) == wanted }
    }

    func reloadTypes() async {
        let vault = self.vault
        types = await Task.detached(priority: .userInitiated) { vault.noteTypes() }.value
    }

    // MARK: Pins

    func isPinned(folder: String) -> Bool { pins.contains { $0.kind == .folder && $0.target == folder } }
    func isPinned(type key: String) -> Bool { pins.contains { $0.kind == .type && $0.target == key } }

    func isPinned(page path: String) -> Bool { pins.contains { $0.kind == .page && $0.target == path } }

    /// The pins drawn on the home: a pin whose folder or page is gone
    /// (renamed or deleted on another device) is left out, its entry kept
    /// in the file so it comes back with it.
    var shownPins: [VaultPin] {
        pins.filter { pin in
            guard pin.kind != .type else { return true }
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: vault.root.appendingPathComponent(pin.target).path, isDirectory: &directory) && directory.boolValue == (pin.kind == .folder)
        }
    }

    func pin(_ pin: VaultPin) {
        updatePins { $0.contains { $0.id == pin.id } ? $0 : $0 + [pin] }
    }

    /// Pins `pin` again where it stood in `order`: after the nearest of the
    /// pins before it that is still there.
    func pin(_ pin: VaultPin, orderedAs order: [String]) {
        updatePins { VaultPin.placed(pin, in: $0, orderedAs: order) }
    }

    func unpin(_ id: String) {
        updatePins { $0.filter { $0.id != id } }
    }

    func togglePin(_ pin: VaultPin) {
        updatePins { VaultPin.toggled(pin, in: $0) }
    }

    func movePin(_ id: String, onto target: String) {
        updatePins { VaultPin.moved(id, onto: target, in: $0) }
    }

    /// A folder renamed or moved: its pins, and those of what is inside, follow it.
    func movePins(under folder: String, to destination: String) {
        let prefix = folder + "/"
        updatePins { pins in
            pins.map { pin in
                guard pin.kind != .type, pin.target == folder || pin.target.hasPrefix(prefix) else { return pin }
                return VaultPin(kind: pin.kind, target: destination + pin.target.dropFirst(folder.count), label: pin.label)
            }
        }
    }

    /// Shows `change` at once, then writes it over the file's own pins. The
    /// writes go one after the other, and only the last one's answer is shown.
    private func updatePins(_ change: @escaping @Sendable ([VaultPin]) -> [VaultPin]) {
        pins = change(pins)
        let root = vault.root, before = pinWrite
        pinEdits += 1
        let edit = pinEdits
        pinWrite = Task {
            await before?.value
            if let written = try? await Task.detached(priority: .userInitiated, operation: { try VaultPin.update(root: root, change) }).value,
               edit == pinEdits, written != pins {
                pins = written
            }
        }
        onLocalChange?(nil)
    }
}
