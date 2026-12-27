import Foundation

/// What a block reads as, as the Turn into sheet offers it.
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
