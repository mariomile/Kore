import Foundation

// What a type settings save does to the notes, as Tauri's does it
// (packages/core/src/tags/option-renames.ts, apps/desktop/src/lib/tags/
// schema-renames.ts):
//
// - A renamed or merged select option rewrites that value in the type's own
//   member notes only (another type may use the same key and the same words
//   with its own meaning). All renames of one property land at once, so
//   swapping two names swaps them.
// - A renamed property key leaves every note's value under the old key, so
//   the save first counts the notes that carry it (any note, like Tauri's
//   planPropertyRenames) and, when the user says so, moves each value to the
//   new key. A note that already has the new key gets the old key's value
//   there, and the old key goes.

/// One property's option renames, `from` to `to` (nil: off the notes).
struct OptionRenames: Equatable {
    /// The property's frontmatter key as saved.
    var key: String
    var renames: [OptionRename]
}

/// A key rename and the notes that still hold the old key.
struct KeyMove: Equatable {
    var from: String
    var to: String
    var paths: [String]
}

struct OptionRename: Equatable {
    var from: String
    var to: String?
}

enum OptionRenaming {
    /// What a stored value becomes.
    enum Outcome: Equatable {
        case unchanged
        case removed
        case value(FrontmatterValue)
    }

    /// The rename map, no-ops dropped, the first mapping of a repeated
    /// `from` kept (optionRenameMap).
    static func map(_ renames: [OptionRename]) -> [String: String?] {
        var map: [String: String?] = [:]
        for rename in renames where rename.from != rename.to && map[rename.from] == nil {
            map[rename.from] = .some(rename.to)
        }
        return map
    }

    /// A stored value with `map` applied (renameOptionValue): a single
    /// option is a string; a multi-select list keeps its order, drops a
    /// removed option and a repeat a rename creates, and is removed once
    /// empty. Any other shape is left alone.
    static func renamed(_ value: FrontmatterValue, _ map: [String: String?]) -> Outcome {
        switch value {
        case let .string(s):
            guard let to = map[s] else { return .unchanged }
            guard let to else { return .removed }
            return .value(.string(to))
        case let .list(items):
            var changed = false
            var next: [String] = []
            for entry in items {
                let renamed = map[entry]
                if renamed != nil { changed = true }
                let item: String? = renamed ?? entry
                if let item, !next.contains(item) { next.append(item) } else { changed = true }
            }
            guard changed else { return .unchanged }
            return next.isEmpty ? .removed : .value(.list(next))
        case .number, .bool:
            return .unchanged
        }
    }
}

extension NoteText {
    /// The top-level `key:` in frontmatter `lines` and the lines under it
    /// (indented, `- ` items, blank lines inside), or nil.
    static func frontmatterBlock(_ lines: [String], key: String) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return nil }
        func continues(_ line: String) -> Bool { line.first == " " || line.first == "\t" || line.hasPrefix("- ") || line == "-" }
        var end = start + 1
        while end < lines.count {
            if continues(lines[end]) { end += 1; continue }
            guard lines[end].trimmingCharacters(in: .whitespaces).isEmpty else { break }
            var next = end
            while next < lines.count, lines[next].trimmingCharacters(in: .whitespaces).isEmpty { next += 1 }
            guard next < lines.count, continues(lines[next]) else { break }
            end = next
        }
        return start..<end
    }

    /// `text` with its frontmatter lines replaced, the fences and the body
    /// byte for byte as they were. Nil when `text` has no frontmatter.
    private static func replacingFrontmatter(_ text: String, with lines: [String]) -> String? {
        guard text.hasPrefix("---\n"), let yaml = splitFrontmatter(text).0 else { return nil }
        let close = text.utf8.index(text.utf8.startIndex, offsetBy: 4 + yaml.utf8.count)
        return "---\n" + lines.joined(separator: "\n") + text[close...]
    }

    /// `text` with `key`'s option values renamed by `map`, in place as a
    /// cell edit writes them; nil when nothing in it changes.
    static func renamingOptions(_ text: String, key: String, map: [String: String?]) -> String? {
        guard !map.isEmpty, let value = frontmatterValues(text).first(where: { $0.key == key })?.value else { return nil }
        switch OptionRenaming.renamed(value, map) {
        case .unchanged: return nil
        case .removed: return settingProperty(text, key: key, value: nil)
        case let .value(next): return settingProperty(text, key: key, value: next)
        }
    }

    /// `text` with the value of `old` moved to `new`, its lines exactly as
    /// written: renamed in place, or, when `new` is already there, put where
    /// `new` was (its old value replaced) with `old` gone. Nil when the note
    /// has no `old`.
    static func movingProperty(_ text: String, from old: String, to new: String) -> String? {
        guard old != new, let yaml = splitFrontmatter(text).0 else { return nil }
        var lines = yaml.components(separatedBy: "\n")
        guard let source = frontmatterBlock(lines, key: old) else { return nil }
        var moved = Array(lines[source])
        moved[0] = new + moved[0].dropFirst(old.count)
        if let target = frontmatterBlock(lines, key: new) {
            if target.lowerBound < source.lowerBound {
                lines.removeSubrange(source)
                lines.replaceSubrange(target, with: moved)
            } else {
                lines.replaceSubrange(target, with: moved)
                lines.removeSubrange(source)
            }
        } else {
            lines.replaceSubrange(source, with: moved)
        }
        return replacingFrontmatter(text, with: lines)
    }
}

extension Vault {
    /// The notes among `paths` that would lose a value to each key rename:
    /// those holding the old key (planPropertyRenames). Renames no note
    /// carries are left out.
    func keyMoves(_ renames: [(from: String, to: String)], among paths: [String]) -> [KeyMove] {
        renames.compactMap { rename in
            let holding = self.paths(holding: rename.from, among: paths).sorted()
            return holding.isEmpty ? nil : KeyMove(from: rename.from, to: rename.to, paths: holding)
        }
    }

    /// Moves each note's value from the old key to the new one
    /// (migratePropertyRenames), one save per note. Returns the notes written.
    func moveValues(_ renames: [KeyMove]) throws -> [String] {
        var written: [String] = []
        for rename in renames {
            for path in rename.paths {
                guard let text = try? read(path), let next = NoteText.movingProperty(text, from: rename.from, to: rename.to), next != text else { continue }
                _ = try save(next, to: path, base: text)
                if !written.contains(path) { written.append(path) }
            }
        }
        return written
    }

    /// Rewrites renamed option values on the notes of `tag` among `paths`
    /// (migrateOptionRenames): only its members, a note left without a
    /// value loses the property. Returns the notes written.
    func renameOptions(_ properties: [OptionRenames], ofType tag: String, among paths: [String]) throws -> [String] {
        let maps = properties.map { ($0.key, OptionRenaming.map($0.renames)) }.filter { !$0.1.isEmpty }
        guard !maps.isEmpty else { return [] }
        let key = NoteType.fold(tag)
        // Only notes holding one of the keys are read whole.
        let holding = maps.reduce(into: Set<String>()) { $0.formUnion(self.paths(holding: $1.0, among: paths)) }
        var written: [String] = []
        for path in paths where holding.contains(path) {
            guard let text = try? read(path), Vault.typedTags(text).contains(key) else { continue }
            var next = text
            for (property, map) in maps {
                if let renamed = NoteText.renamingOptions(next, key: property, map: map) { next = renamed }
            }
            guard next != text else { continue }
            _ = try save(next, to: path, base: text)
            written.append(path)
        }
        return written
    }
}
