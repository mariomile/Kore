import Foundation

/// The links of a converted Obsidian vault, pointed at where the conversion
/// moved their targets: Kore's `obsidian-import/rewrite.ts` and
/// `importLinkMap` (plan.ts). A link to a daily becomes Kore's date link
/// (`[[2026-10-09]]`, named by path or by its old file name); a wiki link or
/// embed to a moved template or attachment by path follows it; a Markdown
/// link or image to a moved attachment is written vault-root relative, as
/// Kore writes `assets/…`. A bare attachment name stays as written (the file
/// keeps its name). Display text, `#fragments`, links inside code and
/// everything else stay byte for byte. Pure.
struct ObsidianImportLinks: Sendable {
    /// Folded source path → its move.
    private let byPath: [String: ObsidianImport.Move]
    /// Folded daily file stem (`09-10-2026`) → ISO date.
    private let dailyByName: [String: String]

    init(_ plan: ObsidianImport.Plan) {
        var byPath: [String: ObsidianImport.Move] = [:]
        var dailyByName: [String: String] = [:]
        for move in plan.moves {
            byPath[ObsidianImport.fold(move.from)] = move
            if move.kind == .daily {
                dailyByName[ObsidianImport.fold(Self.stem(move.from))] = Self.stem(move.to)
            }
        }
        self.byPath = byPath
        self.dailyByName = dailyByName
    }

    var isEmpty: Bool { byPath.isEmpty }

    private static let wikiPattern = try! NSRegularExpression(pattern: #"\[\[([^\[\]\r\n]+)\]\]"#)
    /// `[text](href rest)` / `![alt](<href> "title")`: prefix, href, suffix.
    private static let markdownPattern = try! NSRegularExpression(pattern: #"(!?\[[^\]\r\n]*\]\(\s*)(<[^>\r\n]*>|[^\s)]+)([^)\r\n]*\))"#)
    private static let scheme = try! NSRegularExpression(pattern: #"^[a-z][a-z0-9+.-]*:"#, options: .caseInsensitive)

    /// `text` (the note at vault path `note`) with its links rewritten, and
    /// how many changed.
    func rewrite(_ text: String, note: String) -> (text: String, links: Int) {
        guard !byPath.isEmpty, text.contains("[") else { return (text, 0) }
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        let code = BlockModel.protectedRanges(ns).fences + BlockMoveLinks.codeSpan.matches(in: text, range: all).map(\.range)
        func inCode(_ range: NSRange) -> Bool { code.contains { NSLocationInRange(range.location, $0) } }
        var edits: [(range: NSRange, text: String)] = []
        for match in Self.wikiPattern.matches(in: text, range: all) where !inCode(match.range) {
            if let next = wiki(ns.substring(with: match.range(at: 1))) { edits.append((match.range(at: 1), next)) }
        }
        for match in Self.markdownPattern.matches(in: text, range: all) where !inCode(match.range) {
            if let next = markdown(ns.substring(with: match.range(at: 2)), note: note) { edits.append((match.range(at: 2), next)) }
        }
        guard !edits.isEmpty else { return (text, 0) }
        let out = NSMutableString(string: text)
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) { out.replaceCharacters(in: edit.range, with: edit.text) }
        return (out as String, edits.count)
    }

    // MARK: Wiki links

    /// The new inside of `[[inner]]`, or nil when no move touches it.
    private func wiki(_ inner: String) -> String? {
        let pipe = inner.firstIndex(of: "|")
        let target = pipe.map { String(inner[..<$0]) } ?? inner
        let display = pipe.map { String(inner[$0...]) } ?? ""
        let hash = target.firstIndex(of: "#")
        let path = (hash.map { String(target[..<$0]) } ?? target).trimmingCharacters(in: .whitespaces)
        let fragment = hash.map { String(target[$0...]) } ?? ""
        guard !path.isEmpty, let next = wikiTarget(path) else { return nil }
        return next + fragment + display
    }

    private func wikiTarget(_ path: String) -> String? {
        let filename = (path as NSString).lastPathComponent
        if VaultPath.classify(filename) == .attachment {
            let rooted = path.hasPrefix("/") ? String(path.dropFirst()) : path
            return byPath[ObsidianImport.fold(rooted)]?.to
        }
        guard !path.contains("://"), !path.contains("\\") else { return nil }
        let rooted = path.hasPrefix("/")
        let body = rooted ? String(path.dropFirst()) : path
        let pathShaped = body.contains("/") && body.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespaces) }
        if rooted || pathShaped {
            if let resolved = Self.notePath(body), let move = byPath[ObsidianImport.fold(resolved)] {
                return move.kind == .daily ? Self.stem(move.to) : String(move.to.dropLast(3))
            }
            if rooted { return nil }
        }
        let key = path.lowercased().hasSuffix(".md") ? String(path.dropLast(3)) : path
        return dailyByName[ObsidianImport.fold(key)]
    }

    /// A wiki path as the note file it names: `.md` added, `.` and `..`
    /// resolved; nil when it climbs out, hides, or names another kind of file.
    private static func notePath(_ authored: String) -> String? {
        let ext = (authored as NSString).pathExtension.lowercased()
        guard ext.isEmpty || ext == "md" || VaultPath.classify((authored as NSString).lastPathComponent) == nil else { return nil }
        let withExtension = authored.lowercased().hasSuffix(".md") ? authored : authored + ".md"
        guard let path = resolve([], withExtension) else { return nil }
        return VaultPath.isNote(path) ? path : nil
    }

    // MARK: Markdown links

    /// The new href of a Markdown link or image, or nil when it names no moved attachment.
    private func markdown(_ raw: String, note: String) -> String? {
        let bracketed = raw.hasPrefix("<")
        let href = bracketed ? String(raw.dropFirst().dropLast()) : raw
        guard let move = Self.attachmentCandidates(note: note, href).lazy.compactMap({ self.byPath[ObsidianImport.fold($0)] }).first else { return nil }
        return bracketed ? "<\(move.to)>" : Self.href(move.to)
    }

    /// Where an attachment href may point (`attachmentReferenceCandidates`):
    /// the note's folder first, then the vault root, for a bare relative one.
    private static func attachmentCandidates(note: String, _ reference: String) -> [String] {
        let range = NSRange(location: 0, length: (reference as NSString).length)
        guard scheme.firstMatch(in: reference, range: range) == nil, !reference.hasPrefix("//") else { return [] }
        let raw = reference.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let beforeQuery = raw.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let authored = beforeQuery.removingPercentEncoding ?? beforeQuery
        guard !authored.isEmpty else { return [] }
        let parent = Array(note.split(separator: "/").dropLast().map(String.init))
        let candidates: [String?]
        if authored.hasPrefix("/") {
            candidates = [resolve([], String(authored.dropFirst()))]
        } else if authored.hasPrefix("./") || authored.hasPrefix("../") {
            candidates = [resolve(parent, authored)]
        } else {
            candidates = [resolve(parent, authored), resolve([], authored)]
        }
        return candidates.compactMap { $0 }.filter { VaultPath.classify($0) == .attachment }
    }

    /// Percent-encodes a path for a Markdown href, keeping its slashes (`encodeURIComponent` per segment).
    private static func href(_ path: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
            .joined(separator: "/")
    }

    // MARK: Paths

    /// `authored` resolved against `base` lexically; nil when it climbs out of the vault.
    private static func resolve(_ base: [String], _ authored: String) -> String? {
        var segments = base
        for segment in authored.split(separator: "/", omittingEmptySubsequences: false).map(String.init) {
            switch segment {
            case "", ".": continue
            case "..": if segments.popLast() == nil { return nil }
            default: segments.append(segment)
            }
        }
        return segments.isEmpty ? nil : segments.joined(separator: "/")
    }

    /// A file's name without its folder and extension.
    private static func stem(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

/// The copy's `.obsidian` settings pointed at the folders the conversion
/// moved things into (`convertObsidianSettings`), so Kore and Obsidian both
/// find today's note in `daily/` and new attachments in `assets/`.
enum ObsidianSettingsRewrite {
    /// The settings files of the copy at `root` that change, with their new contents.
    static func files(in root: URL, mapping: ObsidianImportMapping) -> [(path: String, contents: Data)] {
        func repoint(_ value: String) -> String {
            movePrefix(movePrefix(value, mapping.templates, "templates"), mapping.attachments, "assets")
        }
        var writes: [(String, Data)] = []
        func rewrite(_ path: String, _ change: (inout [String: Any]) -> Void) {
            guard let data = try? Data(contentsOf: root.appending(path: path)),
                  let before = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            var after = before
            change(&after)
            guard !NSDictionary(dictionary: after).isEqual(to: before),
                  let out = try? JSONSerialization.data(withJSONObject: after, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return }
            writes.append((path, out + Data("\n".utf8)))
        }
        rewrite(".obsidian/daily-notes.json") { daily in
            if mapping.daily != nil, mapping.dailyProblem == nil {
                daily["folder"] = "daily"
                daily["format"] = "YYYY-MM-DD"
            }
            if let template = daily["template"] as? String { daily["template"] = repoint(template) }
        }
        rewrite(".obsidian/app.json") { app in
            for key in ["attachmentFolderPath", "newFileFolderPath"] {
                if let value = app[key] as? String { app[key] = repoint(value) }
            }
            if let filters = app["userIgnoreFilters"] as? [Any] {
                // The old entry stays beside the repointed one: what Obsidian kept
                // out of the attachment folder doesn't move with the attachments.
                var seen = Set<String>()
                app["userIgnoreFilters"] = filters.flatMap { filter -> [Any] in
                    guard let text = filter as? String else { return [filter] }
                    return (repoint(text) == text ? [text] : [repoint(text), text]).filter { seen.insert($0).inserted }
                }
            }
        }
        rewrite(".obsidian/templates.json") { templates in
            if let folder = templates["folder"] as? String { templates["folder"] = repoint(folder) }
        }
        return writes
    }

    /// `value` with a leading `from` folder replaced by `to` (`movePrefix`).
    static func movePrefix(_ value: String, _ from: String?, _ to: String) -> String {
        guard let from, !from.isEmpty else { return value }
        var trimmed = Substring(value)
        while trimmed.hasPrefix("/") { trimmed = trimmed.dropFirst() }
        if trimmed == from || trimmed == from + "/" { return trimmed.hasSuffix("/") ? to + "/" : to }
        return trimmed.hasPrefix(from + "/") ? to + "/" + trimmed.dropFirst(from.count + 1) : value
    }
}

/// A `.base` file with the folders and files the conversion moved repointed
/// (`convertBaseFile`): `file.inFolder("Journal")` reads
/// `file.inFolder("daily")`, a path in a view's list follows its file. Only
/// whole quoted strings and plain YAML list items that name a moved folder,
/// something under it, or a moved file change; formulas stay as written. Pure.
enum ObsidianBaseRewrite {
    // Double and single quotes in separate passes: a YAML string in single
    // quotes often holds an expression with double-quoted folders inside.
    private static let patterns = [#""([^"\n\\]+)""#, #"'([^'\n\\]+)'"#, ##"^\s*-\s+([^\s"'#\[{|>&*!%@`][^#\n]*?)\s*$"##]
        .map { try! NSRegularExpression(pattern: $0, options: .anchorsMatchLines) }

    static func rewrite(_ text: String, mapping: ObsidianImportMapping, moves: [String: String]) -> String {
        func repoint(_ value: String) -> String {
            if let moved = moves[value] { return moved }
            if mapping.dailyProblem == nil, let daily = mapping.daily?.folder, !daily.isEmpty, value == daily { return "daily" }
            for (from, to) in [(mapping.attachments, "assets"), (mapping.templates, "templates")] {
                guard let from, !from.isEmpty else { continue }
                if value == from || value.hasPrefix(from + "/") { return to + value.dropFirst(from.count) }
            }
            return value
        }
        return patterns.reduce(text) { text, pattern in
            let out = NSMutableString(string: text)
            for match in pattern.matches(in: text, range: NSRange(location: 0, length: out.length)).reversed() {
                let range = match.range(at: 1), value = out.substring(with: range), next = repoint(value)
                if next != value { out.replaceCharacters(in: range, with: next) }
            }
            return out as String
        }
    }
}
