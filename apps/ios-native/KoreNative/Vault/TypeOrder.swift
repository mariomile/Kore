import Foundation

/// The order the vault's types are listed in, as the pins a choice about the
/// vault: `.kore.json`, key `typeOrder`, the types' folded tags. A type it does
/// not name (a new one, one renamed) follows the others, by name.
enum TypeOrder {
    static let fileKey = "typeOrder"

    static func load(root: URL) -> [String] {
        keys(in: (try? ConnectorSettingsStore.readVaultFile(root: root)) ?? [:])
    }

    private static func keys(in file: [String: Any]) -> [String] {
        var seen = Set<String>()
        return ((file[fileKey] as? [Any]) ?? []).compactMap { $0 as? String }.map(NoteType.fold).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func sorted(_ types: [NoteType], by order: [String]) -> [NoteType] {
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return types.sorted { first, second in
            let (one, other) = (place[first.key] ?? .max, place[second.key] ?? .max)
            return one != other ? one < other : first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    /// `key` moved to where `target` is (a drag onto that row).
    static func moved(_ key: String, onto target: String, in types: [NoteType]) -> [NoteType] {
        guard key != target, let from = types.firstIndex(where: { $0.key == key }), let to = types.firstIndex(where: { $0.key == target }) else { return types }
        var next = types
        next.insert(next.remove(at: from), at: to)
        return next
    }

    /// Moves `key` in the order the file holds now, so what another device
    /// moved meanwhile stays moved. `types` is every type there is.
    static func move(_ key: String, onto target: String, among types: [NoteType], root: URL) throws {
        try ConnectorSettingsStore.updateVaultFile(root: root) { file in
            file[fileKey] = moved(key, onto: target, in: sorted(types, by: keys(in: file))).map(\.key)
        }
    }
}
