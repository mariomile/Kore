import AppKit
import SwiftUI

/// Inline Markdown as a card shows it, styled once per line of text: bold,
/// code and links read, `[[Note|label]]` by its label.
final class CardWords {
    static let shared = CardWords()
    private let cache = NSCache<NSString, Box>()
    private final class Box { let words: AttributedString; init(_ words: AttributedString) { self.words = words } }

    private static let code = try! NSRegularExpression(pattern: #"`[^`]+`"#)
    private static let wiki = try! NSRegularExpression(pattern: #"!?\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#)
    /// `==marks==` and a trailing `^anchor`: marks a card has no use for.
    private static let hidden = try! NSRegularExpression(pattern: #"==|(?<!\S)\^[A-Za-z0-9-]+\s*$"#)

    func styled(_ text: String) -> AttributedString {
        // Links carry the accent's line: a new accent styles them again.
        let key = "\(MacInks.shared.version) \(text)" as NSString
        if let hit = cache.object(forKey: key) { return hit.words }
        let words = Self.style(text)
        cache.setObject(Box(words), forKey: key)
        return words
    }

    /// The same words for a drawing, in Kore's cuts of `size`.
    func drawn(_ text: String, size: CGFloat, weight: MacTokens.Weight, ink: MacTokens.Ink, style: NSParagraphStyle) -> NSAttributedString {
        let words = styled(text), out = NSMutableAttributedString(), size = MacTokens.scaled(size)
        for run in words.runs {
            let intent = run.inlinePresentationIntent ?? []
            let heavy = intent.contains(.stronglyEmphasized)
            let font = intent.contains(.code) ? MacTokens.mono(size)
                : intent.contains(.emphasized) ? MacTokens.interItalic(size, heavy: heavy || weight == .semibold)
                : MacTokens.inter(size, heavy ? .bold : weight)
            var face: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: MacTokens.ns(run.link == nil ? ink : .accent), .paragraphStyle: style]
            if run.link != nil {
                face[.underlineStyle] = NSUnderlineStyle.single.rawValue
                face[.underlineColor] = MacTokens.linkUnderlineNS
            }
            if intent.contains(.strikethrough) { face[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            out.append(NSAttributedString(string: String(words[run.range].characters), attributes: face))
        }
        return out
    }

    private static func style(_ text: String) -> AttributedString {
        // Most lines are plain words.
        guard text.contains(where: { "*_`[~=^%<\\".contains($0) }) else { return AttributedString(text) }
        var markdown = NoteMarks.reading(text)
        markdown = hidden.stringByReplacingMatches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown), withTemplate: "")
        // Swift Markdown treats a destination with spaces as plain text.
        // Cards open the whole note, as for wiki links below.
        if markdown.contains("]("), markdown.lowercased().contains(".pdf") {
            let code = Self.code.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown))
            for match in InlineLinks.rule.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).reversed() {
                guard match.range(at: 1).length == 0, match.range(at: 2).length > 0,
                      let destination = Range(match.range(at: 3), in: markdown),
                      !code.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }),
                      InlineLinks.pdf(String(markdown[destination])) != nil else { continue }
                markdown.replaceSubrange(destination, with: "kore-note://card")
            }
        }
        for match in wiki.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)).reversed() {
            guard let whole = Range(match.range, in: markdown), let target = Range(match.range(at: 1), in: markdown) else { continue }
            let name = String(markdown[target])
            let label = Range(match.range(at: 2), in: markdown).map { String(markdown[$0]) }
                ?? MacMarkdownStyler.isoDay(name).map(MacMarkdownStyler.chipLabel) ?? (name as NSString).lastPathComponent
            markdown.replaceSubrange(whole, with: "[\(label)](\(ReplyLinks.address("card")))")
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var out = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(text)
        for run in out.runs where run.link != nil {
            out[run.range].underlineStyle = MacTokens.linkLine
        }
        return out
    }
}
