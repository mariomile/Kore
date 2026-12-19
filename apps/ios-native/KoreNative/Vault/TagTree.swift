import Foundation

/// Nested tags (`#domain/ai`) as a tree, Tauri's tag-tree.ts: a tag is the
/// parent of every tag that extends it by a `/` segment, and a parent stands
/// for its whole subtree, so its count covers notes carrying any descendant.
/// A parent need not be used on its own to show.
struct TagNode: Identifiable, Hashable, Sendable {
    /// Folded path, what the tag filter compares on (`domain/ai`).
    let key: String
    /// Display path, what a row opens (`Domain/ai`).
    let tag: String
    /// What the row shows: the last segment, or the full path for a type's
    /// sub-tag lifted to the top.
    var name: String
    /// Non-daily notes carrying this tag or one below it, each once.
    let count: Int
    /// A note carries this exact tag, not only one below it.
    let direct: Bool
    var children: [TagNode]
    var id: String { key }

    /// One prefix of the hierarchy, as the vault counts it.
    struct Row: Hashable, Sendable {
        let key: String
        let tag: String
        let count: Int
        let direct: Bool
    }

    /// buildTagTree: rows in any order; a row whose parent prefix is missing
    /// hangs from its nearest present ancestor, an empty last segment drops.
    static func tree(_ rows: [Row]) -> [TagNode] {
        var present: [String: Row] = [:]
        for row in rows where present[row.key] == nil && !last(row.tag).isEmpty { present[row.key] = row }
        var children: [String: [String]] = [:]
        var roots: [String] = []
        for key in present.keys.sorted() {
            if let parent = TagCount.prefixes(key).dropLast().reversed().first(where: { present[$0] != nil }) {
                children[parent, default: []].append(key)
            } else {
                roots.append(key)
            }
        }
        func node(_ key: String) -> TagNode {
            let row = present[key]!
            return TagNode(key: row.key, tag: row.tag, name: last(row.tag), count: row.count, direct: row.direct,
                           children: (children[key] ?? []).map(node))
        }
        return roots.map(node)
    }

    /// splitTagTree's Tags half: every tag that is not a type. A type's
    /// sub-tags come up to the top named by their full path (`book/sci-fi`);
    /// a wrapper no note carries, left with nothing under it, drops.
    static func shelf(_ nodes: [TagNode], types: Set<String>) -> [TagNode] {
        var lifted: [TagNode] = []
        func keep(_ node: TagNode) -> TagNode? {
            if types.contains(node.key) {
                for child in node.children { lift(child) }
                return nil
            }
            var node = node
            let had = !node.children.isEmpty
            node.children = node.children.compactMap(keep)
            if had, node.children.isEmpty, !node.direct { return nil }
            return node
        }
        func lift(_ node: TagNode) {
            guard var kept = keep(node) else { return }
            kept.name = kept.tag
            lifted.append(kept)
        }
        let kept = nodes.compactMap(keep)
        return (kept + lifted).sorted { $0.key < $1.key }
    }

    /// filterTagTree: a tag whose name holds the query stays whole; one that
    /// only leads to matches keeps those and opens. Nil when nothing matches.
    static func filter(_ nodes: [TagNode], _ query: String) -> (nodes: [TagNode], expand: Set<String>)? {
        let needle = query.trimmingCharacters(in: .whitespaces)
        if needle.isEmpty { return (nodes, []) }
        var expand = Set<String>()
        func prune(_ node: TagNode) -> TagNode? {
            if node.name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return node }
            let found = node.children.compactMap(prune)
            guard !found.isEmpty else { return nil }
            expand.insert(node.key)
            var node = node
            node.children = found
            return node
        }
        let found = nodes.compactMap(prune)
        return found.isEmpty ? nil : (found, expand)
    }

    private static func last(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? path
    }
}
