import Foundation

/// Apple's Writing Tools rewrite prose; the parts of a Markdown note that
/// are not prose stay as they are: the frontmatter, code, links and their
/// addresses, `[[wiki links]]`, `#tags`, embeds and cards, block ids. UIKit
/// asks for these ranges when a session starts (never per keystroke).
enum WritingToolsGuard {
    private static let patterns: [NSRegularExpression] = [
        #"(?s)\A---\n.*?\n---\n?"#,                 // frontmatter
        #"(?ms)^```.*?^```[ \t]*$"#,                 // fenced code, embeds
        #"`[^`\n]+`"#,                               // inline code
        #"!?\[\[[^\]\n]+\]\]"#,                      // wiki links and note embeds
        #"!\[[^\]\n]*\]\([^)\n]+\)(<!--.*?-->)?"#,   // pictures and previews
        #"\]\([^)\n]+\)"#,                           // a link's address (its words stay prose)
        #"<https?://[^>\s]+>"#,                      // plain links
        #"https?://[^\s)>\]]+"#,                     // bare addresses (cards)
        #"(?<![\w#/])#[\p{L}\p{N}_/-]+"#,            // tags
        #"(?m)\s\^[A-Za-z0-9-]+$"#,                  // block ids
        #"<!--.*?-->"#,                              // comments
    ].map { try! NSRegularExpression(pattern: $0) }

    /// The protected ranges inside `range`, merged and in order.
    static func ignored(in text: NSString, within range: NSRange) -> [NSRange] {
        var found: [NSRange] = []
        let whole = NSRange(location: 0, length: text.length)
        for pattern in patterns {
            for m in pattern.matches(in: text as String, range: whole) {
                let r = NSIntersectionRange(m.range, range)
                if r.length > 0 { found.append(r) }
            }
        }
        found.sort { $0.location < $1.location }
        var merged: [NSRange] = []
        for r in found {
            if let last = merged.last, r.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, r)
            } else {
                merged.append(r)
            }
        }
        return merged
    }
}
