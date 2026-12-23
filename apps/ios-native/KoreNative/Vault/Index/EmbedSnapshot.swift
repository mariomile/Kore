import Foundation

/// The post or video kept in a comment beside its image
/// (packages/core/src/markdown/embed-snapshot.ts).
enum EmbedSnapshot {
    /// All its words, a quoted post's included: what the index searches.
    static func words(_ comment: String) -> String? {
        guard let (kind, data) = parse(comment) else { return nil }
        switch kind {
        case "x-post": return (post(data) + post(data["quote"] as? [String: Any] ?? [:])).joined(separator: " ")
        case "youtube-video": return [data["title"], data["author_name"]].compactMap(text).joined(separator: " ")
        default: return nil
        }
    }

    /// It on one line: `Ada Lovelace · The post's words`, or a video's title.
    static func title(_ comment: String) -> String? {
        guard let (kind, data) = parse(comment) else { return nil }
        switch kind {
        case "x-post":
            let author = data["author"] as? [String: Any]
            let line = [text(author?["name"]) ?? text(author?["handle"]).map { "@" + $0 }, body(data)].compactMap { $0 }.joined(separator: " · ")
            return line.isEmpty ? nil : oneLine(line)
        case "youtube-video": return text(data["title"]).map(oneLine)
        default: return nil
        }
    }

    /// The JSON inside a snapshot comment: its kind (`x-post`, `youtube-video`) and data.
    static func parse(_ line: String) -> (kind: String, data: [String: Any])? {
        guard let start = line.range(of: "<!--"), let end = line.range(of: "-->", options: .backwards), start.upperBound <= end.lowerBound else { return nil }
        let body = line[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespaces)
        guard let data = body.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let snapshot = json["snapshot"] as? [String: Any],
              let kind = snapshot["kind"] as? String, let payload = snapshot["data"] as? [String: Any] else { return nil }
        return (kind, payload)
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
