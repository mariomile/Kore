import Foundation

/// A post, video or picture inside a task. Lists show it as one short line
/// under the task's words, never as the Markdown and the snapshot it is
/// stored as.
struct TaskEmbed: Hashable, Sendable {
    enum Kind: Sendable { case post, video, picture }
    let kind: Kind
    /// `Ada Lovelace · The post's words`, a video's title, a picture's name.
    let label: String
}

/// Reads the embeds of a task's Markdown, and keeps their stored snapshots
/// out of the fields a task is edited in.
enum TaskEmbeds {
    /// `![alt](address)` with the snapshot comment that may follow it, or `![[file]]`.
    private static let pattern = try! NSRegularExpression(
        pattern: #"!\[([^\]\n]*)\]\(((?:[^()\n]|\([^()\n]*\))+)\)(<!--.*?-->)?|!\[\[([^\]\n]+)\]\]"#)

    /// The Markdown without its embeds and comments, and the embeds in order.
    /// An embedded note or recording stays as its name, among the words.
    static func split(_ markdown: String) -> (words: String, embeds: [TaskEmbed]) {
        guard markdown.contains("![") || markdown.contains("<!--") else { return (markdown, []) }
        let ns = markdown as NSString
        var words = "", embeds: [TaskEmbed] = [], at = 0
        for match in matches(in: markdown) {
            words += ns.substring(with: NSRange(location: at, length: match.range.location - at))
            at = NSMaxRange(match.range)
            if let embed = embed(match, in: ns) {
                embeds.append(embed)
                words += " "
            } else {
                words += name(match, in: ns)
            }
        }
        words += ns.substring(from: at)
        let rules = [(#"<!--.*?-->"#, " "), (#"[ \t]{2,}"#, " "), (#"[ \t]+(?=[,.;:](?:\s|$))"#, "")]
        for (pattern, template) in rules { words = words.replacingOccurrences(of: pattern, with: template, options: .regularExpression) }
        return (words.trimmingCharacters(in: .whitespaces), embeds)
    }

    /// The Markdown a field shows: each embed without its stored snapshot.
    static func hidingSnapshots(in markdown: String) -> String {
        guard markdown.contains("<!--") else { return markdown }
        let text = NSMutableString(string: markdown)
        for match in matches(in: markdown).reversed() {
            guard let comment = snapshot(match, in: markdown as NSString) else { continue }
            text.deleteCharacters(in: comment.range)
        }
        return text as String
    }

    /// `edited` with the snapshots `original` holds put back after the embeds
    /// it still has.
    static func restoringSnapshots(in edited: String, from original: String) -> String {
        guard original.contains("<!--") else { return edited }
        let source = original as NSString
        var kept: [String: [String]] = [:]
        for match in matches(in: original) {
            guard let comment = snapshot(match, in: source) else { continue }
            kept[source.substring(with: match.range(at: 2)), default: []].append(comment.text)
        }
        let ns = edited as NSString
        var out = "", at = 0
        for match in matches(in: edited) where match.range(at: 2).location != NSNotFound {
            let address = ns.substring(with: match.range(at: 2))
            guard let comment = kept[address]?.first else { continue }
            kept[address]?.removeFirst()
            if match.range(at: 3).location != NSNotFound { continue }
            out += ns.substring(with: NSRange(location: at, length: NSMaxRange(match.range) - at)) + comment
            at = NSMaxRange(match.range)
        }
        return out + ns.substring(from: at)
    }

    private static func matches(in markdown: String) -> [NSTextCheckingResult] {
        pattern.matches(in: markdown, range: NSRange(location: 0, length: (markdown as NSString).length))
    }

    private static func snapshot(_ match: NSTextCheckingResult, in text: NSString) -> (text: String, range: NSRange)? {
        let range = match.range(at: 3)
        guard range.location != NSNotFound else { return nil }
        let comment = text.substring(with: range)
        return EmbedSnapshot.holds(comment) ? (comment, range) : nil
    }

    private static func embed(_ match: NSTextCheckingResult, in text: NSString) -> TaskEmbed? {
        let file: String
        if match.range(at: 2).location != NSNotFound {
            // An address may carry a title: `(url "title")`.
            file = String(text.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces).prefix { !$0.isWhitespace })
            let comment = snapshot(match, in: text)?.text
            if let url = URL(string: file), LinkIDs.xPost(url) != nil {
                return TaskEmbed(kind: .post, label: comment.flatMap(EmbedSnapshot.title) ?? LinkIDs.xHandle(url).map { "Post by @\($0)" } ?? "Post on X")
            }
            if LinkIDs.youtube(file) != nil {
                return TaskEmbed(kind: .video, label: comment.flatMap(EmbedSnapshot.title) ?? "YouTube video")
            }
        } else {
            file = target(match, in: text)
        }
        let path = file.components(separatedBy: "?")[0] as NSString
        guard VaultFile.Kind(extension: path.pathExtension) == .image || file.hasPrefix("https://") || file.hasPrefix("http://") else { return nil }
        let name = name(match, in: text)
        // The name a paste gives says nothing.
        return TaskEmbed(kind: .picture, label: name.isEmpty || name.hasPrefix("Pasted image") || name.hasPrefix("http") ? "Image" : name)
    }

    private static func target(_ match: NSTextCheckingResult, in text: NSString) -> String {
        text.substring(with: match.range(at: 4)).components(separatedBy: "|")[0].trimmingCharacters(in: .whitespaces)
    }

    /// What an embed is called: its own words (a width is not one), else its file's name.
    private static func name(_ match: NSTextCheckingResult, in text: NSString) -> String {
        let isWiki = match.range(at: 4).location != NSNotFound
        let written = text.substring(with: match.range(at: isWiki ? 4 : 1)).components(separatedBy: "|")
        let words = written.dropFirst(isWiki ? 1 : 0).map { $0.trimmingCharacters(in: .whitespaces) }
        if let label = words.first(where: { !$0.isEmpty && $0.range(of: #"^\d+(?:x\d+)?$"#, options: .regularExpression) == nil }) { return label }
        let file = isWiki ? target(match, in: text) : text.substring(with: match.range(at: 2))
        if file.hasPrefix("http") { return file }
        return ((file.removingPercentEncoding ?? file) as NSString).lastPathComponent
            .replacingOccurrences(of: #"\.[A-Za-z][A-Za-z0-9]{1,4}$"#, with: "", options: .regularExpression)
    }
}

extension TaskItem {
    /// The posts, videos and pictures in the task.
    var embeds: [TaskEmbed] { TaskEmbeds.split(raw).embeds }

    /// The task on one line, for a notification or a toast: its words, or
    /// what it embeds when it has none.
    var label: String {
        let words = words
        guard words.isEmpty, let embed = embeds.first else { return words }
        return embed.label.count > 80 ? embed.label.prefix(79).trimmingCharacters(in: .whitespaces) + "…" : embed.label
    }
}
