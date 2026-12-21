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

    private static let wiki = try! NSRegularExpression(pattern: #"\[\[([^\[\]\r\n]+)\]\]"#)
    /// `[text](href rest)` / `![alt](<href> "title")`: prefix, href, suffix.
    private static let markdown = try! NSRegularExpression(pattern: #"(!?\[[^\]\r\n]*\]\(\s*)(<[^>\r\n]*>|[^\s)]+)([^)\r\n]*\))"#)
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
        for match in Self.wiki.matches(in: text, range: all) where !inCode(match.range) {
            if let next = wiki(ns.substring(with: match.range(at: 1))) { edits.append((match.range(at: 1), next)) }
        }
        for match in Self.markdown.matches(in: text, range: all) where !inCode(match.range) {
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
