import UIKit

/// Live Markdown styling for the native editor: the text stays the exact
/// Markdown on disk (no conversion, no round-trip loss), and only its
/// attributes change. Restyles just the edited paragraphs on a keystroke; a
/// change that can open or close a multi-line block (a code fence, the
/// frontmatter fence) restyles the whole note.
final class MarkdownStyler: NSObject, NSTextStorageDelegate {
    private let body = Tokens.inter(Tokens.bodySize)

    private lazy var paragraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = 1.18
        p.paragraphSpacing = 6
        return p
    }()

    var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: body,
            .foregroundColor: Tokens.text,
            .paragraphStyle: paragraph,
            .kern: Tokens.trackingSnug * Tokens.bodySize,
        ]
    }

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        let text = textStorage.string as NSString
        let lines = text.paragraphRange(for: editedRange)
        let touched = text.substring(with: lines)
        if touched.contains("```") || touched.contains("---") || delta < -1 {
            style(textStorage, in: NSRange(location: 0, length: text.length))
        } else {
            // The edit cannot open or close a block: move the known blocks
            // instead of rescanning the whole note on every keystroke.
            blocks.shift(at: editedRange.location, by: delta)
            style(textStorage, in: lines)
        }
    }

    /// Code fences and frontmatter, found by the last whole-note pass.
    private var blocks = Blocks(frontmatter: nil, fences: [])

    /// Styles `range` (whole paragraphs) of `storage`. Styling the whole note
    /// also rescans its multi-line blocks.
    func style(_ storage: NSTextStorage, in range: NSRange) {
        let text = storage.string as NSString
        guard text.length > 0 else { return }
        if range.location == 0, range.length == text.length { blocks = blockRanges(text) }
        storage.setAttributes(baseAttributes, range: range)
        var location = range.location
        let end = NSMaxRange(range)
        while location < end {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let content = trimmedLine(text, line)
            if let fm = blocks.frontmatter, NSIntersectionRange(fm, line).length > 0 {
                storage.addAttributes([.font: Tokens.mono(13), .foregroundColor: Tokens.textMuted], range: content)
            } else if blocks.fences.contains(where: { NSIntersectionRange($0, line).length > 0 }) {
                storage.addAttributes([.font: Tokens.mono(15), .foregroundColor: Tokens.textSecondary], range: content)
            } else {
                styleLine(storage, text, content)
            }
            location = NSMaxRange(line)
        }
    }

    // MARK: Lines

    private static let heading = try! NSRegularExpression(pattern: #"^(#{1,6})\s+.*$"#)
    private static let task = try! NSRegularExpression(pattern: #"^(\s*)([-*]) \[( |x|X)\] "#)
    private static let bullet = try! NSRegularExpression(pattern: #"^(\s*)([-*+]|\d+\.) "#)
    private static let quote = try! NSRegularExpression(pattern: #"^> ?"#)

    private func styleLine(_ s: NSTextStorage, _ text: NSString, _ line: NSRange) {
        guard line.length > 0 else { return }
        let lineText = text.substring(with: line)
        let local = NSRange(location: 0, length: (lineText as NSString).length)

        if let m = Self.heading.firstMatch(in: lineText, range: local) {
            let level = m.range(at: 1).length
            let (size, weight): (CGFloat, Tokens.Weight) = switch level {
            case 1: (Tokens.subjectSize, .bold)
            case 2: (22, .semibold)
            case 3: (19, .semibold)
            default: (Tokens.bodySize, .semibold)
            }
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = level == 1 ? 4 : 14
            p.paragraphSpacing = 6
            p.lineHeightMultiple = 1.08
            s.addAttributes([
                .font: Tokens.inter(size, weight),
                .kern: (level == 1 ? -0.02 : Tokens.trackingSnug) * size,
                .paragraphStyle: p,
            ], range: line)
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: NSRange(location: line.location, length: level + 1))
            styleInline(s, text, line)
            return
        }

        if let m = Self.task.firstMatch(in: lineText, range: local) {
            let marker = NSRange(location: line.location + m.range(at: 2).location, length: m.range.length - m.range(at: 1).length)
            let done = (lineText as NSString).substring(with: m.range(at: 3)).lowercased() == "x"
            s.addAttributes([.font: Tokens.mono(Tokens.bodySize - 1), .foregroundColor: done ? Tokens.success : Tokens.accent], range: marker)
            s.addAttribute(.paragraphStyle, value: hanging(indent: m.range.length, in: lineText), range: line)
            if done {
                let rest = NSRange(location: NSMaxRange(marker), length: NSMaxRange(line) - NSMaxRange(marker))
                s.addAttributes([.foregroundColor: Tokens.textMuted, .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: Tokens.textMuted], range: rest)
            }
            styleInline(s, text, line)
            return
        }

        if let m = Self.bullet.firstMatch(in: lineText, range: local) {
            let marker = NSRange(location: line.location + m.range(at: 2).location, length: m.range(at: 2).length)
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: marker)
            s.addAttribute(.paragraphStyle, value: hanging(indent: m.range.length, in: lineText), range: line)
            styleInline(s, text, line)
            return
        }

        if let m = Self.quote.firstMatch(in: lineText, range: local) {
            // Quotes read as quieter, indented prose: no side bar (house rule).
            let p = NSMutableParagraphStyle()
            p.firstLineHeadIndent = Tokens.space4
            p.headIndent = Tokens.space4
            p.lineHeightMultiple = 1.18
            p.paragraphSpacing = 6
            s.addAttributes([.foregroundColor: Tokens.textSecondary, .paragraphStyle: p], range: line)
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: NSRange(location: line.location, length: m.range.length))
            styleInline(s, text, line)
            return
        }

        if lineText == "---" || lineText == "***" {
            s.addAttribute(.foregroundColor, value: Tokens.rule, range: line)
            return
        }

        styleInline(s, text, line)
    }

    /// List items wrap under their text, not under the marker.
    private func hanging(indent markerLength: Int, in line: String) -> NSParagraphStyle {
        let prefix = String(line.prefix(markerLength))
        let width = (prefix as NSString).size(withAttributes: [.font: body]).width
        let p = NSMutableParagraphStyle()
        p.headIndent = width
        p.lineHeightMultiple = 1.18
        p.paragraphSpacing = 4
        return p
    }

    // MARK: Inline

    private struct InlineRule {
        let regex: NSRegularExpression
        let apply: (NSTextStorage, NSTextCheckingResult, Int) -> Void
    }

    private lazy var inlineRules: [InlineRule] = [
        // `code`
        InlineRule(regex: try! NSRegularExpression(pattern: #"`[^`\n]+`"#)) { s, m, base in
            s.addAttributes([.font: Tokens.mono(Tokens.bodySize - 2), .backgroundColor: Tokens.surfaceActive], range: m.range.shifted(base))
        },
        // **bold**
        InlineRule(regex: try! NSRegularExpression(pattern: #"\*\*[^*\n]+\*\*"#)) { s, m, base in
            let r = m.range.shifted(base)
            s.addAttribute(.font, value: Tokens.inter(Tokens.bodySize, .semibold), range: r)
            s.mute(r, markers: 2)
        },
        // *italic* / _italic_
        InlineRule(regex: try! NSRegularExpression(pattern: #"(?<![*\w])([*_])(?!\s)[^*_\n]+(?<!\s)\1(?![*\w])"#)) { s, m, base in
            let r = m.range.shifted(base)
            s.addAttribute(.font, value: Tokens.interItalic(Tokens.bodySize), range: r)
            s.mute(r, markers: 1)
        },
        // ~~strike~~
        InlineRule(regex: try! NSRegularExpression(pattern: #"~~[^~\n]+~~"#)) { s, m, base in
            let r = m.range.shifted(base)
            s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            s.mute(r, markers: 2)
        },
        // [[wiki link]] / [[target|alias]]
        InlineRule(regex: try! NSRegularExpression(pattern: #"\[\[[^\]\n]+\]\]"#)) { s, m, base in
            let r = m.range.shifted(base)
            s.addAttributes([.foregroundColor: Tokens.accent, .font: Tokens.inter(Tokens.bodySize, .medium)], range: r)
            s.mute(r, markers: 2)
        },
        // [text](url)
        InlineRule(regex: try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^)\n]+)\)"#)) { s, m, base in
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: m.range.shifted(base))
            s.addAttributes([.foregroundColor: Tokens.accent, .font: Tokens.inter(Tokens.bodySize, .medium)], range: m.range(at: 1).shifted(base))
        },
        // #tag (not a heading, not inside a word)
        InlineRule(regex: try! NSRegularExpression(pattern: #"(?<![\w#/])#[\p{L}\p{N}_/-]+"#)) { s, m, base in
            s.addAttribute(.foregroundColor, value: Tokens.accentSoftText, range: m.range.shifted(base))
        },
    ]

    private func styleInline(_ s: NSTextStorage, _ text: NSString, _ line: NSRange) {
        let lineText = text.substring(with: line)
        let local = NSRange(location: 0, length: line.length)
        for rule in inlineRules {
            for m in rule.regex.matches(in: lineText, range: local) {
                rule.apply(s, m, line.location)
            }
        }
    }

    // MARK: Multi-line blocks

    private struct Blocks {
        var frontmatter: NSRange?
        var fences: [NSRange]

        /// Follows an edit of `delta` characters at `location`: blocks after it
        /// move, a block containing it grows or shrinks.
        mutating func shift(at location: Int, by delta: Int) {
            func moved(_ r: NSRange) -> NSRange {
                if r.location >= location { return NSRange(location: r.location + delta, length: r.length) }
                if location <= NSMaxRange(r) { return NSRange(location: r.location, length: max(0, r.length + delta)) }
                return r
            }
            frontmatter = frontmatter.map(moved)
            fences = fences.map(moved)
        }
    }

    private func blockRanges(_ text: NSString) -> Blocks {
        var blocks = Blocks(frontmatter: nil, fences: [])
        var location = 0
        var fenceStart: Int?
        var lineIndex = 0
        var inFrontmatter = false
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let content = text.substring(with: trimmedLine(text, line))
            if lineIndex == 0, content == "---" {
                inFrontmatter = true
            } else if inFrontmatter, content == "---" {
                blocks.frontmatter = NSRange(location: 0, length: NSMaxRange(line))
                inFrontmatter = false
            } else if !inFrontmatter, content.hasPrefix("```") {
                if let start = fenceStart {
                    blocks.fences.append(NSRange(location: start, length: NSMaxRange(line) - start))
                    fenceStart = nil
                } else {
                    fenceStart = line.location
                }
            }
            location = NSMaxRange(line)
            lineIndex += 1
        }
        if let start = fenceStart { blocks.fences.append(NSRange(location: start, length: text.length - start)) }
        return blocks
    }

    private func trimmedLine(_ text: NSString, _ line: NSRange) -> NSRange {
        var length = line.length
        while length > 0 {
            let c = text.character(at: line.location + length - 1)
            if c == 10 || c == 13 { length -= 1 } else { break }
        }
        return NSRange(location: line.location, length: length)
    }
}

private extension NSRange {
    func shifted(_ by: Int) -> NSRange { NSRange(location: location + by, length: length) }
}

private extension NSTextStorage {
    /// Fades the Markdown markers at both ends of `range`, so the syntax stays
    /// visible and editable but the text reads first.
    func mute(_ range: NSRange, markers: Int) {
        guard range.length >= markers * 2 else { return }
        addAttribute(.foregroundColor, value: Tokens.textMuted, range: NSRange(location: range.location, length: markers))
        addAttribute(.foregroundColor, value: Tokens.textMuted, range: NSRange(location: NSMaxRange(range) - markers, length: markers))
    }
}
