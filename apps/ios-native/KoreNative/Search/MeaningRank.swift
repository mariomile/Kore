import Accelerate
import Foundation

/// The words of a note its meaning is taken from.
enum MeaningText {
    /// What the index keeps for a note: its title and opening lines.
    static func opening(of note: NoteSummary) -> String {
        String((note.displayTitle + ". " + note.preview).prefix(600))
    }

    /// What a note is looked up by (core retrieve.ts relatedNotes): the words
    /// the index keeps for it, then its body a passage at a time, about as
    /// long as those, so a day's third paragraph finds its notes too. At most
    /// sixteen: a huge import must not embed whole.
    static func seeds(of note: NoteSummary, body: String) -> [String] {
        var seeds = [opening(of: note)]
        var passage = ""
        for line in body.split(whereSeparator: \.isNewline) {
            if seeds.count == 16 { return seeds }
            let words = LatestDecision.plainInline(String(line)).trimmingCharacters(in: .whitespaces)
            guard !words.isEmpty else { continue }
            passage += (passage.isEmpty ? "" : " ") + words.prefix(600)
            if passage.count >= 120 { seeds.append(passage); passage = "" }
        }
        return passage.isEmpty ? seeds : seeds + [passage]
    }
}

extension MeaningFile {
    /// The notes nearest to any one of `wanted` (vectors of length one), best
    /// first. A vector of another size is another model's, and left out.
    func closest(to wanted: [[Float]], limit: Int, hiding hidden: Set<String> = []) -> [String] {
        guard let size = wanted.first?.count else { return [] }
        var best = Best(limit: limit)
        for (path, entry) in notes where entry.vector.count == size * MemoryLayout<Float>.size && !hidden.contains(path) {
            var nearest = -Float.infinity
            entry.vector.withUnsafeBytes { bytes in
                guard let kept = bytes.assumingMemoryBound(to: Float.self).baseAddress else { return }
                for vector in wanted {
                    var dot: Float = 0
                    vDSP_dotpr(kept, 1, vector, 1, &dot, vDSP_Length(size))
                    nearest = max(nearest, dot)
                }
            }
            best.offer(path, nearest)
        }
        return best.paths
    }

    /// Drops the notes that are not in `live`, and says how many.
    mutating func forget(allBut live: Set<String>) -> Int {
        let gone = notes.keys.filter { !live.contains($0) }
        for path in gone { notes[path] = nil }
        return gone.count
    }

    /// The `limit` best scores without sorting every note: highest first,
    /// a tie in path order (the cache's order is random, so a plain sort
    /// listed equal scores differently from one query to the next).
    struct Best {
        let limit: Int
        private(set) var kept: [(path: String, score: Float)] = []

        init(limit: Int) {
            self.limit = limit
            kept.reserveCapacity(limit + 1)
        }

        mutating func offer(_ path: String, _ score: Float) {
            guard limit > 0 else { return }
            func before(_ a: (path: String, score: Float)) -> Bool { score > a.score || (score == a.score && path < a.path) }
            if kept.count == limit, let last = kept.last, !before(last) { return }
            kept.insert((path, score), at: kept.firstIndex(where: before) ?? kept.count)
            if kept.count > limit { kept.removeLast() }
        }

        var paths: [String] { kept.map(\.path) }
    }
}
