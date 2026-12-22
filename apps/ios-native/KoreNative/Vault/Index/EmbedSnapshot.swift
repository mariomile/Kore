import Foundation

/// The post or video kept in a comment beside its image
/// (packages/core/src/markdown/embed-snapshot.ts).
enum EmbedSnapshot {
    /// All its words, a quoted post's included: what the index searches.
    static func words(_ comment: String) -> String? {
        guard let (kind, data) = read(comment) else { return nil }
        switch kind {
        case "x-post": return (post(data) + post(data["quote"] as? [String: Any] ?? [:])).joined(separator: " ")
        case "youtube-video": return [data["title"], data["author_name"]].compactMap(text).joined(separator: " ")
        default: return nil
        }
    }

    /// It on one line: `Ada Lovelace · The post's words`, or a video's title.
    static func title(_ comment: String) -> String? {
        guard let (kind, data) = read(comment) else { return nil }
        switch kind {
        case "x-post":
            let author = data["author"] as? [String: Any]
            let line = [text(author?["name"]) ?? text(author?["handle"]).map { "@" + $0 }, body(data)].compactMap { $0 }.joined(separator: " · ")
            return line.isEmpty ? nil : oneLine(line)
        case "youtube-video": return text(data["title"]).map(oneLine)
        default: return nil
        }
    }

    /// The comment is a stored snapshot, not one the user wrote.
    static func holds(_ comment: String) -> Bool { read(comment) != nil }

    private static func read(_ comment: String) -> (kind: String, data: [String: Any])? {
        guard comment.utf8.starts(with: "<!--".utf8), comment.hasSuffix("-->"), comment.utf8.count >= 7,
              let magic = (try? JSONSerialization.jsonObject(with: Data(comment.dropFirst(4).dropLast(3).utf8))) as? [String: Any],
              let snapshot = magic["snapshot"] as? [String: Any], let kind = snapshot["kind"] as? String,
              let data = snapshot["data"] as? [String: Any] else { return nil }
        return (kind, data)
    }

    private static func oneLine(_ text: String) -> String { TextRules.string(TextRules.collapse(Array(text.utf16))) }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String, !TextRules.trim(text).isEmpty else { return nil }
        return text
    }

    private static func body(_ post: [String: Any]) -> String? {
        text((post["body"] as? [Any])?.compactMap { text(($0 as? [String: Any])?["text"]) }.joined())
    }

    private static func post(_ post: [String: Any]) -> [String] {
        let author = post["author"] as? [String: Any]
        return [text(author?["name"]), text(author?["handle"]).map { "@" + $0 }, body(post)].compactMap { $0 }
    }
}
