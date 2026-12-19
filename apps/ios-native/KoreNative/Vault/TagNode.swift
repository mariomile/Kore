import Foundation

/// A tag and the tags nested under it (`#domain/ai` under `#domain`), as
/// Kore's `buildTagTree` and `splitTypesFromTags` (packages/core,
/// indexing/tag-tree.ts): a parent stands for its whole subtree, and shows
/// even when no note carries it on its own.
struct TagNode: Identifiable, Hashable, Sendable {
    /// Folded path, `domain/ai`.
    let key: String
    /// The same path as written, `Domain/AI`.
    let tag: String
    /// What its row says: the last step, or the whole path when its parent
    /// is a type and so listed elsewhere.
    var name: String
    /// Notes with this tag or any under it, each counted once.
    let count: Int
    /// Some note carries this very tag, not only one under it.
    let isUsed: Bool
    var children: [TagNode] = []
    var id: String { key }

    init(key: String, tag: String, count: Int, isUsed: Bool) {
        (self.key, self.tag, self.count, self.isUsed) = (key, tag, count, isUsed)
        name = tag.lastIndex(of: "/").map { String(tag[tag.index(after: $0)...]) } ?? tag
    }

    /// The tags that are not types, nested. A type has no sub-types: the
    /// plain tags under it move to the top, named by their full path. A
    /// parent nobody carries goes away when all it led to are types.
    static func tree(_ tags: [TagNode], types: Set<String>) -> [TagNode] {
        // `#a/` has no name of its own: its notes are in `a`.
        let named = tags.filter { !$0.name.isEmpty }
        let keys = Set(named.map(\.key))
        var under: [String: [TagNode]] = [:]
        for tag in named { under[parent(of: tag.key, in: keys) ?? "", default: []].append(tag) }

        var lifted: [TagNode] = []
        func kept(_ key: String) -> [TagNode] {
            (under[key] ?? []).compactMap { tag in
                let children = kept(tag.key)
                if types.contains(tag.key) {
                    lifted += children.map { child in
                        var child = child
                        child.name = child.tag
                        return child
                    }
                    return nil
                }
                if !tag.isUsed, children.isEmpty, under[tag.key] != nil { return nil }
                var tag = tag
                tag.children = children.sorted { $0.key < $1.key }
                return tag
            }
        }
        let top = kept("")
        return (top + lifted).sorted { $0.key.localizedCompare($1.key) == .orderedAscending }
    }

    /// The nearest tag above `key` that is there.
    private static func parent(of key: String, in keys: Set<String>) -> String? {
        var path = key[...]
        while let slash = path.lastIndex(of: "/") {
            path = path[..<slash]
            if keys.contains(String(path)) { return String(path) }
        }
        return nil
    }
}
