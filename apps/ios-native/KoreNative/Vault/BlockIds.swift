import Foundation

/// Obsidian block ids, as Kore's core has them (packages/core/src/markdown/
/// block-ids.ts, Plan 33 C3): a `^id` at the end of a line names that line,
/// so `[[Note#^id]]` links to it. A `^id` alone on a line names the block
/// just above it. The marker stays in the file; Kore hides it when it has
/// four or more characters (a shorter `x ^2` reads as prose or math).
/// Also finds the line a link's `#Heading` or `#^id` points at.
enum BlockIds {
    private static let lineId = try! NSRegularExpression(pattern: #"(?:^|[ \t])\^([\da-z-]+)[ \t]*$"#, options: .caseInsensitive)
    private static let hidden = try! NSRegularExpression(pattern: #"(?:^|[ \t])\^[\da-z-]{4,}[ \t]*$"#, options: .caseInsensitive)

    /// Where the hidden `^id` starts in `line` (the one space before `^`, or
    /// 0 when the id stands alone), and whether it stands alone. `line` has
    /// no newline.
    static func hiddenTail(_ line: String) -> (start: Int, idOnly: Bool)? {
        let ns = line as NSString
        guard let m = hidden.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (m.range.location, ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// The hidden `^id` at the end of `line`, from where the caret stops: an
    /// empty item keeps the space of its marker.
    static func tail(of line: String) -> NSRange? {
        guard let hidden = hiddenTail(line) else { return nil }
        let marker = line.range(of: BlockModel.listPattern, options: .regularExpression).map { (line[$0] as NSString).length } ?? 0
        guard !hidden.idOnly || marker > 0 else { return nil }
        let start = max(hidden.start, marker)
        return NSRange(location: start, length: (line as NSString).length - start)
    }

    /// The id a line ends with, if any.
    static func id(of line: String) -> String? {
        let ns = line as NSString
        guard let m = lineId.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// Six lowercase letters or digits: short, and unlikely to repeat in a note.
    static func newId() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<6).map { _ in alphabet.randomElement()! })
    }

    /// A link target's fragment: `Plan#^a1b2` → `^a1b2`, `Plan#Goals` →
    /// `Goals`, `Plan#Goals#Next` → `Next` (Obsidian's nested headings).
    static func fragment(of target: String) -> String? {
        let name = target.split(separator: "|", maxSplits: 1).first.map(String.init) ?? target
        guard let hash = name.firstIndex(of: "#") else { return nil }
        let last = name[name.index(after: hash)...].split(separator: "#").last.map { $0.trimmingCharacters(in: .whitespaces) }
        return last?.isEmpty == false ? last : nil
    }

    /// The offset of the line `fragment` names in `text`: the line ending in
    /// `^id` (for an id alone on its line, the line above), or the heading
    /// whose words match. Nil when the note has no such line.
    static func offset(of fragment: String, in text: String) -> Int? {
        let ns = text as NSString
        var lines: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, range, _, _ in
            lines.append(range)
        }
        if fragment.hasPrefix("^") {
            let wanted = String(fragment.dropFirst()).lowercased()
            guard let index = lines.firstIndex(where: { id(of: ns.substring(with: $0))?.lowercased() == wanted }) else { return nil }
            let line = ns.substring(with: lines[index])
            let alone = line.trimmingCharacters(in: .whitespaces).hasPrefix("^")
            return alone && index > 0 ? lines[index - 1].location : lines[index].location
        }
        let wanted = fragment.lowercased()
        return lines.first { range in
            let line = ns.substring(with: range)
            guard let words = line.range(of: #"^#{1,6} +"#, options: .regularExpression) else { return false }
            return line[words.upperBound...].trimmingCharacters(in: .whitespaces).lowercased() == wanted
        }?.location
    }

    /// The edit that gives `line` (no newline) an id when it has none, and
    /// the id it then ends with.
    static func ensured(_ line: String) -> (append: String?, id: String) {
        if let id = id(of: line) { return (nil, id) }
        let id = newId()
        return (line.hasSuffix(" ") || line.isEmpty ? "^\(id)" : " ^\(id)", id)
    }
}
