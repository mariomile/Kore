import Foundation

/// What a link names, before asking whether a note answers to it
/// (packages/core/src/graph/note-reference.ts, markdown/asset-paths.ts).
enum NoteReference: Equatable {
    /// One file, by its vault path.
    case path(String)
    /// A title, an alias, a day or a file name, folded.
    case key(String)
    /// `[[Folder/Note]]`: the file when it exists, else a note named so.
    case pathOrKey(path: String, key: String)
    /// `[[#Heading]]`: the note it is written in.
    case itself

    var key: String? {
        switch self {
        case .key(let key), .pathOrKey(_, let key): key
        default: nil
        }
    }

    var path: String? {
        switch self {
        case .path(let path), .pathOrKey(let path, _): path
        default: nil
        }
    }

    private static let authority = UnitPattern("[a-zA-Z][a-zA-Z0-9+.-]*://")
    private static let scheme = UnitPattern("[a-zA-Z][a-zA-Z0-9+.-]*:")

    /// A `[[target]]` (`wikiNoteReference`).
    static func wiki(_ target: String) -> NoteReference? {
        let trimmed = TextRules.trim(target)
        let path = TextRules.trim(TextRules.split(trimmed, "#")[0])
        if path.isEmpty { return TextRules.contains(target, "#") ? .itself : nil }
        if authority.length(in: path as NSString, at: 0) != nil || TextRules.contains(path, "\\") || TextRules.contains(path, "\0") { return nil }
        let rooted = path.unicodeScalars.first == "/"
        let body = rooted ? String(path.unicodeScalars.dropFirst()) : path
        let segments = TextRules.split(body, "/")
        if rooted || (segments.count > 1 && segments.allSatisfy { !$0.isEmpty && $0 == TextRules.trim($0) }) {
            guard !body.isEmpty, let resolved = notePath(from: [], body) else { return nil }
            if rooted { return .path(resolved) }
            let key = TextRules.fold(TextRules.withoutExtension(path))
            return key.isEmpty ? .path(resolved) : .pathOrKey(path: resolved, key: key)
        }
        let key = TextRules.fold(TextRules.withoutExtension(path))
        return key.isEmpty ? nil : .key(key)
    }

    /// A `[text](href)` written in the note at `source` (`markdownNoteReference`).
    static func markdown(_ href: String, in source: String) -> NoteReference? {
        let trimmed = TextRules.trim(href)
        if trimmed.isEmpty || scheme.length(in: trimmed as NSString, at: 0) != nil || trimmed.utf8.starts(with: "//".utf8) { return nil }
        let before = TextRules.split(trimmed, "#")[0]
        guard !TextRules.contains(before, "?"), let decoded = before.removingPercentEncoding else { return nil }
        let path = TextRules.trim(decoded)
        if path.isEmpty { return trimmed.utf8.first == 35 ? .itself : nil }
        let rooted = path.unicodeScalars.first == "/"
        return notePath(from: rooted ? [] : parents(of: source), rooted ? String(path.unicodeScalars.dropFirst()) : path).map { .path($0) }
    }

    private static func notePath(from base: [String], _ authored: String) -> String? {
        guard !authored.isEmpty else { return nil }
        let filename = TextRules.split(authored, "/").last ?? authored
        let isMarkdown = TextRules.withoutExtension(filename) != filename
        if !isMarkdown, let dot = filename.unicodeScalars.lastIndex(of: "."), dot > filename.unicodeScalars.startIndex { return nil }
        guard let path = resolve(base, isMarkdown ? authored : authored + ".md"), VaultPath.isNote(path) else { return nil }
        return path
    }

    private static func parents(of source: String) -> [String] { TextRules.split(source, "/").dropLast() }

    private static func resolve(_ base: [String], _ authored: String) -> String? {
        if TextRules.contains(authored, "\\") || TextRules.contains(authored, "\0") { return nil }
        var segments = base
        for segment in TextRules.split(authored, "/") where !segment.isEmpty && segment != "." {
            if segment == ".." {
                if segments.popLast() == nil { return nil }
            } else if segment.unicodeScalars.first == "." {
                return nil
            } else {
                segments.append(segment)
            }
        }
        return segments.isEmpty ? nil : segments.joined(separator: "/")
    }

    private static func isAttachment(_ path: String) -> Bool { VaultPath.classify(path) == .attachment }

    /// The files an `href` may mean, beside the note first
    /// (`attachmentReferenceCandidates`); none for a link to a note or the web.
    static func attachments(_ href: String, in source: String) -> [String] {
        if scheme.length(in: href as NSString, at: 0) != nil || href.utf8.starts(with: "//".utf8) { return [] }
        let before = TextRules.split(TextRules.split(href, "#")[0], "?")[0]
        let authored = before.removingPercentEncoding ?? before
        if authored.isEmpty { return [] }
        var found: [String?]
        if authored.unicodeScalars.first == "/" {
            found = [resolve([], String(authored.unicodeScalars.dropFirst()))]
        } else if authored.utf8.starts(with: "./".utf8) || authored.utf8.starts(with: "../".utf8) {
            found = [resolve(parents(of: source), authored)]
        } else {
            found = [resolve(parents(of: source), authored), resolve([], authored)]
        }
        if found.count == 2, found[0] == found[1] { found.removeLast() }
        return found.compactMap { $0 }.filter(isAttachment)
    }

    /// The file of an `![[embed]]`; nil when it embeds a note (`wikiEmbedAssetPath`).
    static func embeddedAttachment(_ target: String) -> String? {
        guard !target.isEmpty, isAttachment(TextRules.split(target, "/").last ?? target) else { return nil }
        let body = target.unicodeScalars.first == "/" ? String(target.unicodeScalars.dropFirst()) : target
        guard let path = resolve([], body), isAttachment(path) else { return nil }
        return path
    }
}
