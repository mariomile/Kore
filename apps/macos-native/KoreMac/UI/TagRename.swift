import AppKit
import Foundation

/// Renaming a tag across the vault (core tags/tag-rename.ts): every note's
/// frontmatter `tags:`, its body `#hashtags`, the type definitions'
/// `extends:` and relation `target:`, and the definition file itself.
/// Nested tags follow (`type/project/client` → `project/client`); onto a tag
/// that exists it is a merge. Only the tag's characters change.
enum TagRename {
    /// The new name of `tag`, nil when the rename does not reach it.
    static func renamed(_ tag: String, from: String, to: String) -> String? {
        let key = NoteType.fold(tag), f = NoteType.fold(from)
        if key == f { return to }
        if key.hasPrefix(f + "/") { return to + tag.dropFirst(from.count) }
        return nil
    }

    static func problem(_ to: String, from: String) -> String? {
        let name = to.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^#+"#, with: "", options: .regularExpression)
        if name.isEmpty { return "Type a name." }
        if name.range(of: #"^\p{L}[\p{L}\p{N}/_-]*$"#, options: .regularExpression) == nil { return "Use letters, numbers, / _ and - only, starting with a letter." }
        if NoteType.fold(name) == NoteType.fold(from) { return "That is the current name." }
        return nil
    }

    private static let token = try! NSRegularExpression(pattern: #"(^|[\s,"'\[])#?(\p{L}[\p{L}\p{N}/_-]*)"#)
    private static let hashtag = try! NSRegularExpression(pattern: #"(?<![\w/#&])#(\p{L}[\p{L}\p{N}/_-]*)"#)

    /// `source` with the tag renamed, nil when the note does not carry it.
    static func apply(_ source: String, from: String, to: String) -> String? {
        var lines = source.components(separatedBy: "\n")
        var inYAML = lines.first == "---", list: String?, inFence = false
        var i = inYAML ? 1 : 0
        while i < lines.count {
            let line = lines[i]
            if inYAML {
                if line == "---" || line == "..." { inYAML = false; i += 1; continue }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !line.hasPrefix(" "), !line.hasPrefix("-"), let colon = line.firstIndex(of: ":") {
                    let key = String(line[..<colon])
                    let rest = String(line[line.index(after: colon)...])
                    list = ["tags", "extends"].contains(key) && rest.trimmingCharacters(in: .whitespaces).isEmpty ? key : nil
                    if ["tags", "extends"].contains(key) { lines[i] = key + ":" + tokens(rest, from, to) }
                } else if list != nil, trimmed.hasPrefix("- ") {
                    let lead = line.prefix { $0 == " " } + "- "
                    lines[i] = lead + tokens(String(trimmed.dropFirst(2)), from, to)
                } else if trimmed.hasPrefix("target:") {
                    let lead = line.prefix { $0 == " " } + "target:"
                    lines[i] = lead + tokens(String(trimmed.dropFirst(7)), from, to)
                }
            } else {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("```") || t.hasPrefix("~~~") { inFence.toggle() } else if !inFence, line.contains("#") {
                    lines[i] = replace(line, hashtag, group: 1, from, to)
                }
            }
            i += 1
        }
        let next = lines.joined(separator: "\n")
        return next == source ? nil : dedupeTags(next)
    }

    private static func tokens(_ text: String, _ from: String, _ to: String) -> String {
        replace(text, token, group: 2, from, to)
    }

    private static func replace(_ text: String, _ regex: NSRegularExpression, group: Int, _ from: String, _ to: String) -> String {
        let ns = text as NSString
        var out = text
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let r = m.range(at: group)
            let name = ns.substring(with: r)
            if let next = renamed(name, from: from, to: to) {
                out = (out as NSString).replacingCharacters(in: r, with: next)
            }
        }
        return out
    }

    /// A merge can list a tag twice in `tags: [a, a]`: keep one.
    private static func dedupeTags(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard lines.first == "---" else { return text }
        for (i, line) in lines.enumerated().dropFirst() {
            if line == "---" { break }
            guard line.hasPrefix("tags:"), let open = line.firstIndex(of: "["), let close = line.lastIndex(of: "]"), open < close else { continue }
            var seen = Set<String>()
            let items = line[line.index(after: open)..<close].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { seen.insert(NoteType.fold($0.replacingOccurrences(of: "#", with: ""))).inserted }
            lines[i] = "tags: [" + items.joined(separator: ", ") + "]"
        }
        return lines.joined(separator: "\n")
    }

    /// Asks for the new name, then rewrites every note that carries the tag.
    @MainActor static func run(_ tag: String, store: VaultStore, session: MacSession) {
        guard let typed = FileActions.ask("Rename #\(tag)", message: "Every note with this tag gets the new name. Onto a tag that exists, the two merge.", initial: tag, ok: "Rename") else { return }
        if let problem = problem(typed, from: tag) {
            let alert = NSAlert(); alert.messageText = problem; alert.runModal()
            return
        }
        let to = typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^#+"#, with: "", options: .regularExpression)
        let vault = store.vault
        let paths = store.notes.map(\.path) + vault.files().map(\.path).filter { $0.hasPrefix("tags/") && $0.hasSuffix(".md") }
        Task {
            let changed: [String] = await Task.detached(priority: .userInitiated) {
                var changed: [String] = []
                for path in Set(paths) {
                    guard let text = try? vault.read(path), text.localizedCaseInsensitiveContains(tag),
                          let next = apply(text, from: tag, to: to) else { continue }
                    if (try? vault.save(next, to: path, base: text)) != nil { changed.append(path) }
                }
                return changed
            }.value
            // The type's definition follows its tag.
            let old = "tags/\(tag).md", new = "tags/\(to).md"
            if store.exists(old), !store.exists(new) {
                if (try? FileManager.default.moveItem(at: vault.url(for: old), to: vault.url(for: new))) != nil {
                    store.onLocalChange?([old, new])
                }
            }
            for path in changed { store.noteChangedOnDisk(path) }
            await store.load()
            if case .tag = session.route { session.go(.tag(to)) }
            if case .type = session.route { session.go(.type(NoteType.fold(to))) }
        }
    }
}
