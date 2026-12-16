import Foundation

/// The markdown grammar Kore reads notes with on every platform, as a tree.
/// A port of `@lezer/markdown` with GFM and the additions of
/// `@meowdown/markdown` (wiki links, embeds, hashtags, highlight, math, bare
/// links), because a note has to mean the same on the iPhone and the Mac: a
/// link, a task or a heading the two read differently is a wrong backlink or
/// count. Offsets are UTF-16 units, as in JavaScript.
///
/// Structure follows the original function by function, so a change there can
/// be carried over by reading the two side by side.
struct MarkdownNode {
    enum Kind: UInt8 {
        case document, codeBlock, fencedCode, blockquote, horizontalRule, bulletList, orderedList, listItem
        case heading1, heading2, heading3, heading4, heading5, heading6, setextHeading1, setextHeading2
        case htmlBlock, linkReference, paragraph, commentBlock, processingInstructionBlock
        case escape, entity, hardBreak, emphasis, strongEmphasis, link, image, inlineCode, htmlTag, comment
        case processingInstruction, autolink
        case headerMark, quoteMark, listMark, linkMark, emphasisMark, codeMark, codeText, codeInfo
        case linkTitle, linkLabel, url
        case table, tableHeader, tableRow, tableCell, tableDelimiter, task, taskMarker
        case strikethrough, strikethroughMark, hashtag, wikiEmbed, wikiEmbedMark, wikilink, wikilinkMark
        case highlight, highlightMark, inlineMath, inlineMathMark, blockMath, blockMathMark

        /// Markup a reader never sees as text.
        var isMark: Bool {
            switch self {
            case .headerMark, .quoteMark, .listMark, .linkMark, .emphasisMark, .codeMark, .strikethroughMark,
                 .wikiEmbedMark, .wikilinkMark, .highlightMark, .inlineMathMark, .blockMathMark: true
            default: false
            }
        }

        var headingLevel: Int? {
            switch self {
            case .heading1, .setextHeading1: 1
            case .heading2, .setextHeading2: 2
            case .heading3: 3
            case .heading4: 4
            case .heading5: 5
            case .heading6: 6
            default: nil
            }
        }
    }

    var kind: Kind
    var from: Int
    var to: Int
    var children: [MarkdownNode] = []

    /// Blocks, and pieces of a line, nested deeper than this are plain text:
    /// every reader walks the tree by recursion, and a note must never be
    /// able to fill the stack.
    static let maxDepth = 100

    static func parse(_ body: [UInt16]) -> MarkdownNode {
        BlockParser(body).parse()
    }
}
