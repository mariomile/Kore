import Foundation

/// The Markdown shapes the editor draws as more than styled text, read from
/// the raw note (the file itself never changes). Foundation only, so the
/// rules can be checked outside the app.
enum EditorSyntax {
    // MARK: Picture embeds

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "avif"]

    /// The picture an embed names and the size Obsidian's syntax asks for:
    /// `![[photo.png|300]]`, `![alt|40](face.jpg)`, `![|40x30](<a b.png> "t")`.
    /// Nil for a note embed (`![[Note]]`).
    static func imageEmbed(_ embed: String) -> (source: String, width: CGFloat?, height: CGFloat?)? {
        var source: String, label: String
        if embed.hasPrefix("![[") {
            let parts = embed.dropFirst(3).dropLast(2).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            source = (parts.first?.split(separator: "#", maxSplits: 1).first).map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            label = parts.count > 1 ? String(parts[1]) : ""
            guard imageExtensions.contains((source as NSString).pathExtension.lowercased()) else { return nil }
        } else {
            guard let open = embed.range(of: "](") else { return nil }
            label = String(embed[embed.index(embed.startIndex, offsetBy: 2)..<open.lowerBound])
            source = String(embed[open.upperBound...].dropLast()).trimmingCharacters(in: .whitespaces)
            if source.hasPrefix("<"), let close = source.firstIndex(of: ">") {
                source = String(source[source.index(after: source.startIndex)..<close])
            } else if let space = source.firstIndex(of: " ") {
                source = String(source[..<space])
            }
        }
        guard !source.isEmpty else { return nil }
        // The size is the label's last `|` part: `40` or `40x30`.
        let size = label.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        guard size.range(of: #"^\d+(x\d+)?$"#, options: .regularExpression) != nil else { return (source, nil, nil) }
        let numbers = size.split(separator: "x").compactMap { Double($0) }.map { CGFloat($0) }
        return (source, numbers.first, numbers.count > 1 ? numbers[1] : nil)
    }

    // MARK: Web links

    /// A web address written bare in the text (not inside `[..](..)` or `<..>`),
    /// without the sentence's closing punctuation.
    static let bareURL = try! NSRegularExpression(pattern: #"(?<![(<\[\w])https?://[^\s<>()\[\]]*[^\s<>()\[\].,;:!?'"]"#)

    /// The page a paragraph draws as a card, as Tauri's link cards: the
    /// paragraph is one http(s) URL, bare or as `[url](url)`.
    static func cardURL(_ line: String) -> String? {
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil { return text }
        let ns = text as NSString
        guard let m = try! NSRegularExpression(pattern: #"^\[(https?://[^\]\s]+)\]\((https?://[^)\s]+)\)$"#, options: .caseInsensitive)
            .firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              ns.substring(with: m.range(at: 1)) == ns.substring(with: m.range(at: 2)) else { return nil }
        return ns.substring(with: m.range(at: 2))
    }

    // MARK: X post cards

    /// The byline of a post saved from X (`placed-capture.ts`): a top-level
    /// list item linking the post's status page.
    static let xByline = try! NSRegularExpression(pattern: #"^[-*+] .*\]\(https?://(?:www\.|mobile\.)?(?:x|twitter)\.com/\w+/status(?:es)?/\d+"#)
    private static let xChildQuote = try! NSRegularExpression(pattern: #"^[ \t]+>"#)

    static func isXByline(_ line: String) -> Bool {
        xByline.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    /// The X post item holding `line`, as Tauri's link-cards.css finds it: a
    /// byline item with a quoted post under it. Its lines (blank ones
    /// between them too) draw as one soft card.
    static func xCard(_ text: NSString, _ line: NSRange) -> (item: NSRange, first: Bool, last: Bool)? {
        guard text.length > 0 else { return nil }
        let isBlank = { (r: NSRange) in text.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let indented = { (r: NSRange) in r.length > 0 && (text.character(at: r.location) == 32 || text.character(at: r.location) == 9) }
        // Up to the nearest unindented line: the item's head.
        var head = text.lineRange(for: NSRange(location: min(line.location, text.length - 1), length: 0))
        var steps = 0
        while isBlank(head) || indented(head) {
            guard head.location > 0, steps < 200 else { return nil }
            head = text.lineRange(for: NSRange(location: head.location - 1, length: 0))
            steps += 1
        }
        guard isXByline(text.substring(with: head)) else { return nil }
        // Down over its children to its last non-blank line.
        var last = head, cursor = NSMaxRange(head), quoted = false
        while cursor < text.length, steps < 600 {
            let next = text.lineRange(for: NSRange(location: cursor, length: 0))
            if !isBlank(next) {
                guard indented(next) else { break }
                last = next
                let t = text.substring(with: next)
                if xChildQuote.firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) != nil { quoted = true }
            }
            cursor = NSMaxRange(next)
            steps += 1
        }
        guard quoted, line.location <= last.location else { return nil }
        return (NSRange(location: head.location, length: NSMaxRange(last) - head.location), line.location == head.location, line.location >= last.location)
    }
}
