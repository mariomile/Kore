import Foundation

/// A post, video or picture inside a line of a note. Where the line is shown
/// outside its note it reads as words, never as the Markdown and the snapshot
/// it is stored as.
struct InlineEmbed: Hashable, Sendable {
    enum Kind: Sendable { case post, video, picture }
    let kind: Kind
    /// `Ada Lovelace · The post's words`, a video's title, a picture's name.
    let label: String
}

/// Reads the embeds and comments of a line, and keeps their stored snapshots
/// out of the fields the line is edited in.
enum InlineEmbeds {
    /// The line without its embeds and comments, and the embeds in order.
    /// An embedded note or recording stays as its name, among the words.
    static func split(_ markdown: String) -> (words: String, embeds: [InlineEmbed]) {
        guard isPresent(in: markdown) else { return (markdown, []) }
        var embeds: [InlineEmbed] = []
        let words = replacing(in: markdown) { found in
            if let embed = found.embed { embeds.append(embed); return " " }
            return found.source.isEmpty ? " " : found.name
        }
        return (tidied(words).trimmingCharacters(in: .whitespaces), embeds)
    }

    /// The Markdown as a snippet quotes it: a post or video reads as its
    /// label in quotes, apart from the words around it, pictures and comments go, the rest stays as written.
    static func reading(_ markdown: String) -> String {
        guard isPresent(in: markdown) else { return markdown }
        return tidied(replacing(in: markdown) { found in
            guard let embed = found.embed else { return found.source.isEmpty ? " " : found.markdown }
            return embed.kind == .picture ? " " : "“\(embed.label)”"
        })
    }

    /// The Markdown a field shows: each embed without its stored snapshot.
    static func hidingSnapshots(in markdown: String) -> String {
        guard markdown.contains("<!--") else { return markdown }
        return replacing(in: markdown) { String($0.markdown.dropLast($0.snapshot?.count ?? 0)) }
    }

    /// `edited` with the snapshots `original` holds put back after the embeds
    /// it still has, each on the embed it was on.
    static func restoringSnapshots(in edited: String, from original: String) -> String {
        guard original.contains("<!--") else { return edited }
        var kept: [String: [String?]] = [:], left: [String: Int] = [:]
        for found in all(in: original) where !found.source.isEmpty { kept[found.address, default: []].append(found.snapshot) }
        for found in all(in: edited) where !found.source.isEmpty { left[found.address, default: 0] += 1 }
        // One of several alike was added or taken out: which one is unknown,
        // and what they show is the same.
        for (address, snapshots) in kept where left[address] != snapshots.count { kept[address] = snapshots.filter { $0 != nil } }
        return replacing(in: edited) { found in
            guard kept[found.address]?.isEmpty == false, let snapshot = kept[found.address]?.removeFirst(), found.snapshot == nil else { return found.markdown }
            return found.markdown + snapshot
        }
    }

    /// Most lines hold none: told apart without a pattern.
    static func isPresent(in markdown: String) -> Bool { markdown.contains("![") || markdown.contains("<!--") }

    // MARK: Reading

    /// Code, which stays as written; `![alt](address)` with the snapshot
    /// that may follow it; `![[file]]`; a comment.
    private static let pattern = try! NSRegularExpression(
        pattern: #"`[^`\n]*`|(!\[[^\]\n]*\]\((?:[^()\n]|\([^()\n]*\))+\))(<!--\s*\{"snapshot".*?-->)?|(!\[\[[^\]\n]+\]\])|<!--.*?-->"#)

    /// One embed or comment as written.
    private struct Found {
        let markdown: String
        /// The stored snapshot at its end.
        let snapshot: String?
        /// What an embed names; empty for a comment.
        let source: String
        /// Its own words, none when it has only a width.
        private let alias: String?

        init(markdown: String, embed: String?, snapshot: String?) {
            self.markdown = markdown
            self.snapshot = snapshot
            guard let embed else { source = ""; alias = nil; return }
            let isWiki = embed.hasPrefix("![[")
            let label = isWiki ? String(embed.dropFirst(3).dropLast(2)) : embed.dropFirst(2).components(separatedBy: "](")[0]
            let parts = label.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            source = ImageEmbed.read(embed)?.source ?? parts[0]
            alias = parts.dropFirst(isWiki ? 1 : 0).first { !$0.isEmpty && $0.range(of: #"^\d+(?:x\d+)?$"#, options: .regularExpression) == nil }
        }

        private var isWeb: Bool { source.hasPrefix("https://") || source.hasPrefix("http://") }

        /// The post or video it shows, however its link is written, else its source.
        var address: String { URL(string: source).flatMap(LinkIDs.xPost) ?? LinkIDs.youtube(source) ?? source }

        /// What it is called: its own words, else its file's name.
        var name: String {
            if let alias { return alias }
            let file = ((source.removingPercentEncoding ?? source) as NSString).lastPathComponent
            return file.replacingOccurrences(of: #"\.[A-Za-z][A-Za-z0-9]{1,4}$"#, with: "", options: .regularExpression)
        }

        var embed: InlineEmbed? {
            if let url = URL(string: source), LinkIDs.xPost(url) != nil {
                return InlineEmbed(kind: .post, label: snapshot.flatMap(EmbedSnapshot.title) ?? LinkIDs.xHandle(url).map { "Post by @\($0)" } ?? "Post on X")
            }
            if LinkIDs.youtube(source) != nil {
                return InlineEmbed(kind: .video, label: snapshot.flatMap(EmbedSnapshot.title) ?? "YouTube video")
            }
            guard isWeb || ImageEmbed.extensions.contains((source as NSString).pathExtension.lowercased()) else { return nil }
            // The name a paste or a web address gives says nothing.
            let isNamed = alias != nil || !(isWeb || name.hasPrefix("Pasted image"))
            return InlineEmbed(kind: .picture, label: isNamed ? name : "Image")
        }
    }

    private static func matches(in markdown: String) -> [(found: Found, range: NSRange)] {
        let text = markdown as NSString
        return pattern.matches(in: markdown, range: NSRange(location: 0, length: text.length)).compactMap { match in
            func group(_ index: Int) -> String? { match.range(at: index).location == NSNotFound ? nil : text.substring(with: match.range(at: index)) }
            let whole = text.substring(with: match.range)
            guard !whole.hasPrefix("`") else { return nil }
            return (Found(markdown: whole, embed: group(1) ?? group(3), snapshot: group(2)), match.range)
        }
    }

    private static func all(in markdown: String) -> [Found] { matches(in: markdown).map(\.found) }

    private static func replacing(in markdown: String, _ made: (Found) -> String) -> String {
        let text = markdown as NSString
        var out = "", at = 0
        for (found, range) in matches(in: markdown) {
            out += text.substring(with: NSRange(location: at, length: range.location - at)) + made(found)
            at = NSMaxRange(range)
        }
        return out + text.substring(from: at)
    }

    /// The gaps left by what was taken out closed.
    private static func tidied(_ words: String) -> String {
        words.replacingOccurrences(of: #"(?<=\S)[ \t]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\S)[ \t]+(?=[,.;:](?:\s|$))"#, with: "", options: .regularExpression)
    }
}

extension TaskItem {
    /// The posts, videos and pictures in the task.
    var embeds: [InlineEmbed] { InlineEmbeds.split(raw).embeds }

    /// The task on one line, for a notification or a toast: its words, or
    /// what it embeds when it has none.
    var label: String {
        let words = words
        guard words.isEmpty, let embed = embeds.first else { return words }
        return embed.label.count > 80 ? embed.label.prefix(79).trimmingCharacters(in: .whitespaces) + "…" : embed.label
    }

    /// `text` where it is shown. The index keeps Tauri's text, which holds an
    /// embed's Markdown and its stored snapshot.
    var shownText: String { InlineEmbeds.isPresent(in: raw) ? label : text }
}
