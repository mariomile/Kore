import Foundation

/// `[label](address)` and `![label](address)`, as the editor, the cards and
/// the link previews all read them.
enum InlineLinks {
    /// The `!` of a picture, the label, the address. An address is, in order:
    /// words with no space and balanced parentheses, as in `Kore_(app)`; a
    /// vault's PDF, whose name may hold spaces; all up to the first `)`.
    /// Runs are matched whole, never a letter at a time: a picture kept in
    /// the text itself is one address of many thousand letters.
    static let rule = try! NSRegularExpression(pattern: #"(!?)\[([^\]\n]*)\]\(((?!\))[^()\s]*(?:\([^()\s]*\)[^()\s]*)*|[^():\n]*(?:\([^():\n]*\)[^():\n]*)*\.[pP][dD][fF](?:#[^()\n]*)?|[^)\s]+)\)"#)

    /// The link target of a PDF in the vault, nil for any other address. A `#`
    /// or `|` in its name is escaped, or the router of `[[links]]` would cut
    /// the name there; `Vault.attachmentURL` decodes it once, after routing.
    static func pdf(_ address: String) -> String? {
        guard !address.contains(":"), let suffix = address.range(of: ".pdf", options: [.backwards, .caseInsensitive]),
              suffix.upperBound == address.endIndex || address[suffix.upperBound] == "#" else { return nil }
        var path = String(address[..<suffix.upperBound])
        // `Growth 20%.pdf` is the name itself, not an escaped one.
        if path.removingPercentEncoding == nil { path = path.replacingOccurrences(of: "%", with: "%25") }
        return path.replacingOccurrences(of: "#", with: "%23").replacingOccurrences(of: "|", with: "%7C")
    }
}
