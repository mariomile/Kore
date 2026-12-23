import Foundation

/// The notes an answer names after its words, as its sources: both apps show
/// them in a row under the paragraph or the point, by title. A note named
/// inside a sentence stays a link there.
struct ReplySources: Equatable {
    struct Note: Hashable {
        /// What the link names: a title, a path, a file name.
        let target: String
        /// The link that opens it.
        let address: String
    }

    /// The words, without the sources after them.
    private(set) var text: String
    private(set) var notes: [Note]

    /// How many a row shows before "2 more"; one left over is shown too.
    static let few = 3
    var fold: Int { notes.count > Self.few + 1 ? Self.few : notes.count }

    /// All of `source` as words, no note in a row.
    init(words source: String) { (text, notes) = (source, []) }

    /// `isDay` tells a day's link, which is a date and not a note; `path` the
    /// note a link leads to, so one note named two ways stands once.
    init(_ source: String, isDay: (String) -> Bool, path: (String) -> String? = { _ in nil }) {
        self.init(words: source)
        // Each note's link becomes one sign, so the shapes below read plainly.
        let links = ReplyLinks.links(in: source).filter { link in
            link.target.map { !isDay($0) && VaultPath.classify($0) != .attachment } ?? false
        }
        guard !links.isEmpty, !source.contains(Self.sign) else { return }
        let signed = NSMutableString(string: source)
        for link in links.reversed() { signed.replaceCharacters(in: link.range, with: Self.sign) }
        let whole = NSRange(location: 0, length: signed.length)
        guard Self.ending.firstMatch(in: signed as String, range: whole) != nil,
              let match = Self.shapes.lazy.compactMap({ $0.firstMatch(in: signed as String, range: whole) }).first else { return }

        func part(_ name: String) -> String {
            let range = match.range(withName: name)
            return range.location == NSNotFound ? "" : signed.substring(with: range)
        }
        var words = part("words")
        // Marks or brackets that close after the sources would be left open.
        guard words.matches(of: #/\*+/#).count.isMultiple(of: 2),
              words.count(where: { $0 == "(" }) == words.count(where: { $0 == ")" }) else { return }
        // The sentence keeps the full stop that came after them.
        if !part("stop").isEmpty, words.wholeMatch(of: #/(?s:.*)[.!?…:][*_)"”»]*/#) == nil { words += "." }

        func key(_ link: ReplyLinks.Link) -> String {
            let target = link.target ?? ""
            return path(target) ?? ReplyLinks.stem(target.split(separator: "#").first.map(String.init) ?? target).lowercased()
        }
        let inside = words.components(separatedBy: Self.sign).count - 1
        var seen = Set(links.prefix(inside).map(key))
        notes = links.dropFirst(inside).filter { seen.insert(key($0)).inserted }.compactMap { link in
            link.target.map { Note(target: $0, address: link.address) }
        }
        let original = source as NSString
        text = zip(words.components(separatedBy: Self.sign), links.prefix(inside).map { original.substring(with: $0.range) } + [""])
            .map { $0 + $1 }.joined()
    }

    /// Stands for a note's link while the shapes are read.
    private static let sign = "\u{FFFC}"

    /// Every shape ends in a note: most text stops here.
    nonisolated(unsafe) private static let ending = try! NSRegularExpression(pattern: #"\x{FFFC}[\s.,;)*_]*\z"#)

    /// Where the words end and their sources begin. `words` is as short as it
    /// can be, so the row takes every note after them.
    nonisolated(unsafe) private static let shapes: [NSRegularExpression] = {
        let note = #"[*_(]{0,3}\x{FFFC}[*_)]{0,3}"#
        let between = #"(?:[\s,;·•|&]|\b(?:e|ed|and)\b)*"#
        let notes = "\(note)(?:\(between)\(note))*", several = "\(note)(?:\(between)\(note))+"
        let label = #"(?i:font[ei]|sources?|not[ea]|notes|ved[ie]|see|cfr\.?|da|from)"#
        let end = #"[\s,;)*_]*\.?[\s*_)]*\z"#, keepingStop = #"[\s,;)*_]*(?<stop>\.?)[\s*_)]*\z"#
        // The last sentence, with no other note in it: "Forno ([[A]]) e mulino ([[B]])" is one.
        let sentence = #"(?<words>(?:.*?[.!?…\n]\s)??[^\x{FFFC}]*?[^\x{FFFC}\s,;(*_—–→-][*_)]*)"#
        let abbreviated = #"(?<!\b(?:dott|dr|sig|sigg|prof|ing|avv|mr|mrs|ms|st|vs|pag|pagg|art|es|cfr|ca|n|p|e\.g|i\.e|inc|ltd|no)\.)"#
        return [
            // Only notes.
            #"(?<words>)\s*"# + several + end,
            // In brackets: "Closed (source: [[A]])."
            sentence + #"\s*[*_]{0,2}\((?:"# + label + #"\s*:?\s+)?"# + notes + #"\s*\)"# + keepingStop,
            // After a finished sentence, an emoji, or on a line of their own.
            #"(?<words>.*?(?:[.!?…][*_)\]"”»’]*(?i:"# + abbreviated + #")|\p{Extended_Pictographic}\x{FE0F}?))\s+"# + notes + end,
            #"(?<words>.*?\S)[^\S\n]*\n\s*"# + notes + end,
            // After a dash or an arrow.
            sentence + #"\s+(?:[—–→]|-{1,2}>?)\s+"# + notes + keepingStop,
            // After a label, or a colon when there are more.
            #"(?<words>(?:.*?\s)??[*_]{0,2}"# + label + #"[*_]{0,2}:[*_]{0,2})\s*"# + notes + end,
            #"(?<words>.*?:[*_]{0,2})\s*"# + several + end,
            // Two or more with nothing between them are no part of a sentence.
            sentence + #"\s+"# + "\(note)(?:\\s+\(note))+" + keepingStop,
        ].map { try! NSRegularExpression(pattern: #"\A"# + $0, options: [.dotMatchesLineSeparators]) }
    }()
}
