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
    let text: String
    let notes: [Note]

    /// How many a row shows before "2 more"; one left over is shown too.
    static let few = 3
    var fold: Int { notes.count > Self.few + 1 ? Self.few : notes.count }

    /// `isDay` tells a day's link, which is a date and not a note.
    init(_ source: String, isDay: (String) -> Bool) {
        let links = ReplyLinks.links(in: source)
        let whole = source as NSString
        var start = whole.length, gaps = ""
        var found: [ReplyLinks.Link] = []

        /// Steps back over `marks` before `start`, and says what they were.
        func skip(_ marks: String, to floor: Int = 0) -> String {
            let end = start
            while start > floor, let mark = Unicode.Scalar(whole.character(at: start - 1)), marks.unicodeScalars.contains(mark) { start -= 1 }
            return whole.substring(with: NSRange(location: start, length: end - start))
        }

        let tail = skip(" \n.,;)", to: links.last.map { NSMaxRange($0.range) } ?? 0)
        for link in links.reversed() {
            guard NSMaxRange(link.range) == start, let target = link.target, !isDay(target) else { break }
            found.insert(link, at: 0)
            start = link.range.location
            gaps += skip(" \n,;·•|")
        }
        // The last gap is the one before them all.
        let lead = found.isEmpty ? "" : whole.substring(with: NSRange(location: start, length: found[0].range.location - start))
        let between = String(gaps.dropLast(lead.count))
        let dash = skip("—–→-( ")
        let words = whole.substring(to: start)
        let named = Set(links.filter { $0.range.location < start }.compactMap { $0.target?.lowercased() })

        // They follow a finished sentence, a line of their own or a dash; two
        // or more with nothing between them are no part of a sentence either.
        let bracketed = dash.contains("(") && tail.contains(")")
        let stopped = ".!?:;…".contains(words.last { !"*_)\"”»".contains($0) } ?? " ")
        let dashed = dash.contains(" ") && dash.contains { "—–→-".contains($0) } && !links.contains { NSMaxRange($0.range) == start }
        let ended = stopped || bracketed || dashed || lead.contains("\n")
        let listed = found.count > 1 && !between.contains { ",;".contains($0) }
        guard !found.isEmpty, words.isEmpty ? found.count > 1 : ended || listed else {
            (text, notes) = (source, [])
            return
        }
        var seen = named
        // The sentence keeps the full stop that came after them.
        text = words + (!stopped && !words.isEmpty && (listed || bracketed) && tail.contains(".") ? "." : "")
        notes = found.compactMap { link in
            link.target.flatMap { seen.insert($0.lowercased()).inserted ? Note(target: $0, address: link.address) : nil }
        }
    }
}
