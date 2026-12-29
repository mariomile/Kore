import Foundation

/// What a block reads as, as Turn into offers it.
enum BlockKind: Hashable {
    case heading(Int), text, quote, task, bullet, numbered, callout, code

    /// The marker its line gets; nil for the kinds that take the blocks
    /// together (`BlockOps.numbered`, `callouts`, `fenced`).
    var prefix: String? {
        switch self {
        case .heading(let level): String(repeating: "#", count: level) + " "
        case .text: ""
        case .quote: "> "
        case .task: "- [ ] "
        case .bullet: "- "
        case .numbered, .callout, .code: nil
        }
    }

    /// One of a list's kinds: it keeps its depth and can nest.
    var isItem: Bool { [.task, .bullet, .numbered].contains(self) }

    static func of(_ line: String) -> BlockKind {
        // An item that is a title (`- ## a`) is a heading that keeps its bullet.
        if let level = NoteLine(at: 0, in: line as NSString).level { return .heading(level) }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        if rest.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) != nil { return .task }
        if rest.range(of: #"^[-*+] "#, options: .regularExpression) != nil { return .bullet }
        if rest.range(of: #"^\d+\. "#, options: .regularExpression) != nil { return .numbered }
        if let hashes = rest.range(of: #"^#{1,6}(?= )"#, options: .regularExpression) { return .heading(rest[hashes].count) }
        if rest.hasPrefix("```"), !EmbedSyntax.isCardFence(rest.trimmingCharacters(in: .newlines)) { return .code }
        if rest.hasPrefix(">") { return EditorSyntax.isCalloutHead(line) ? .callout : .quote }
        return .text
    }
}

extension BlockOps {
    /// What the block starting at `start` is; nil for a table or another card.
    static func kind(at start: Int, in text: NSString, fences: [NSRange]) -> BlockKind? {
        let line = text.lineRange(for: NSRange(location: start, length: 0)), kind = BlockKind.of(text.substring(with: line))
        return kind == .callout || kind == .code || BlockModel.whole(at: line, in: text, fences: fences) == nil ? kind : nil
    }

    /// Turn into: the edits, in text order, that make `kind` of `blocks` (in
    /// text order). What can't be that kind has none: a table or a card, code
    /// (only text: it opens back into its lines as they are).
    static func turned(_ blocks: [NSRange], into kind: BlockKind, in text: NSString, fences: [NSRange]) -> [Edit] {
        switch kind {
        case .callout: return callouts(from: blocks, in: text, fences: fences)
        case .numbered: return numbered(blocks, in: text)
        case .code:
            // A page alone shows its lines as they are written: its mark goes first.
            if blocks.count == 1, let bare = PageBlocks.unpaged(text.lineRange(for: NSRange(location: blocks[0].location, length: 0)), into: "- ", in: text) {
                let written = text.replacingCharacters(in: bare.range, with: bare.replacement) as NSString
                return [(blocks[0], fenced(NSRange(location: blocks[0].location, length: blocks[0].length + gain(bare)), in: written).replacement)]
            }
            return fenced(from: blocks, in: text)
        default:
            return blocks.compactMap { block in
                switch self.kind(at: block.location, in: text, fences: fences) {
                case nil: nil
                case .code: kind == .text ? unfenced(block, in: text) : nil
                default: turned(block, into: kind.prefix ?? "", keepIndent: kind == .text || kind.isItem, in: text)
                }
            }
        }
    }
}
