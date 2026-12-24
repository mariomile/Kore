import Foundation

/// The Markdown marks of a line still being written: bold, italic, struck,
/// code and links look right from their first letter, instead of showing
/// their marks until the closing one arrives.
enum ReplyMarks {
    /// `line` with what it has opened closed, and a mark with nothing after it
    /// yet held back.
    static func closed(_ line: String) -> String {
        guard line.wholeMatch(of: blockMark) == nil else { return "" }
        var scan = Scan(Array(line))
        return scan.closed()
    }

    /// `text` still being written, its last line closed.
    static func arriving(_ text: String) -> String {
        let start = text.lastIndex(of: "\n").map(text.index(after:)) ?? text.startIndex
        return text[..<start] + closed(String(text[start...]))
    }

    /// A line that holds only its block's mark: a heading's, a list's, a
    /// task's, a quote's, a callout's kind, or the start of a rule or a fence.
    private static var blockMark: Regex<Substring> {
        /#{1,6}|[-+*_]+|\d{1,3}[.)]|>|[-+*] \[.?\]?|`{1,2}|>\s*\[(?:!\w*)?/
    }

    /// A run of `*`, `_` or `~` that opened and has not closed.
    private struct Opener {
        let mark: Character
        var count: Int
        /// Where its words begin in the output.
        let end: Int
    }

    private struct Scan {
        let line: [Character]
        var index = 0
        var out: [Character] = []
        var openers: [Opener] = []

        init(_ line: [Character]) { self.line = line }

        mutating func closed() -> String {
            while index < line.count {
                switch line[index] {
                case "\\":
                    // Quotes the next mark; alone at the end it waits for it.
                    if index + 1 < line.count { out += line[index...index + 1] }
                    index += 2
                case "`": code()
                case "[": link()
                case "*", "_", "~": run()
                default:
                    out.append(line[index])
                    index += 1
                }
            }
            while let opener = openers.popLast() {
                let words = out.lastIndex { !$0.isWhitespace }.map { $0 + 1 } ?? 0
                if words <= opener.end {
                    out.removeSubrange(opener.end - opener.count..<opener.end)
                } else {
                    out.insert(contentsOf: [Character](repeating: opener.mark, count: opener.count), at: words)
                }
            }
            return String(out)
        }

        /// How many times the character at `start` repeats.
        private func length(at start: Int) -> Int {
            line[start...].prefix { $0 == line[start] }.count
        }

        private mutating func code() {
            let ticks = length(at: index), body = index + ticks
            var next = body
            while next < line.count {
                guard line[next] == "`" else { next += 1; continue }
                let run = length(at: next)
                if run == ticks {
                    out += line[index..<next + run]
                    index = next + run
                    return
                }
                next += run
            }
            // A shorter run at the end is the closing one on its way.
            var words = Array(line[body...])
            while words.last == "`" { words.removeLast() }
            let fence = [Character](repeating: "`", count: ticks)
            if words.contains(where: { !$0.isWhitespace }) { out += fence + words + fence }
            index = line.count
        }

        /// A whole link stays as written; one on its way reads as its words, a note's as its link.
        private mutating func link() {
            if index + 1 < line.count, line[index + 1] == "[" {
                let target = index + 2
                if let end = (target..<max(target, line.count - 1)).first(where: { line[$0] == "]" && line[$0 + 1] == "]" }) {
                    out += line[index...end + 1]
                    index = end + 2
                } else {
                    // Half a note's link is that link already, so the notes
                    // after a sentence never stand in it as words first.
                    let rest = line[target...].prefix { $0 != "]" }.split(separator: "|", maxSplits: 1)
                    if !rest.isEmpty { out += "[[" + rest.joined(separator: "|") + "]]" }
                    index = line.count
                }
                return
            }
            guard let close = match("[", "]", from: index) else {
                // The label is still coming: its own marks count.
                index += 1
                return
            }
            let after = close + 1
            guard after < line.count else {
                // `[label]` may go on with `(`; a callout's kind never does.
                if index + 1 < line.count, line[index + 1] == "!" { out += line[index...] } else { out += line[index + 1..<close] }
                index = line.count
                return
            }
            guard line[after] == "(" else {
                out.append("[")
                index += 1
                return
            }
            if let end = match("(", ")", from: after) {
                out += line[index...end]
                index = end + 1
            } else {
                out += line[index + 1..<close]
                index = line.count
            }
        }

        /// The `close` that ends what the `open` at `start` began.
        private func match(_ open: Character, _ close: Character, from start: Int) -> Int? {
            var depth = 0
            for position in start..<line.count {
                if line[position] == open { depth += 1 }
                if line[position] == close { depth -= 1 }
                if depth == 0 { return position }
            }
            return nil
        }

        /// CommonMark's rule for what a run of marks may open and close.
        private mutating func run() {
            let mark = line[index], count = length(at: index), next = index + count
            let before = index > 0 ? line[index - 1] : " ", after = next < line.count ? line[next] : " "
            index = next
            // At the end of the line: a mark just begun, or half of the closing one.
            if next == line.count, before.isWhitespace || count < openers.last(where: { $0.mark == mark })?.count ?? .max { return }
            let opensHere = !after.isWhitespace && (!Self.isSign(after) || before.isWhitespace || Self.isSign(before))
            let closesHere = !before.isWhitespace && (!Self.isSign(before) || after.isWhitespace || Self.isSign(after))
            var left = count
            if closesHere, mark != "_" || !opensHere || Self.isSign(after) {
                while left > 0, let last = openers.lastIndex(where: { $0.mark == mark }), mark != "~" || left == openers[last].count {
                    let used = min(left, openers[last].count)
                    out += [Character](repeating: mark, count: used)
                    left -= used
                    openers.removeSubrange((last + 1)...)
                    openers[last].count -= used
                    if openers[last].count == 0 { openers.remove(at: last) }
                }
            }
            guard left > 0 else { return }
            out += [Character](repeating: mark, count: left)
            if opensHere, mark != "_" || !closesHere || Self.isSign(before), mark != "~" || left == 2 {
                openers.append(Opener(mark: mark, count: left, end: out.count))
            }
        }

        private static func isSign(_ character: Character) -> Bool { character.isPunctuation || character.isSymbol }
    }
}
