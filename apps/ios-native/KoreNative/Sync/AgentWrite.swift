import Foundation

/// One write of an agent, with the note's text from before it and after it.
struct AgentWrite: Equatable, Sendable {
    let path: String
    let agent: String
    let why: String?
    let atMs: Int64
    let seq: Int
    private let found: KeptText?
    private let left: KeptText?
    /// The lines it added, as numbers: what `AgentInk.merged` compares.
    let addedLines: Set<Int>

    init(path: String, agent: String, why: String?, atMs: Int64, seq: Int, before: String?, after: String?) {
        (self.path, self.agent, self.why, self.atMs, self.seq) = (path, agent, why, atMs, seq)
        let found = before.map { KeptText($0) }
        self.found = found
        left = after.map { KeptText($0, like: found) }
        addedLines = Set(AgentInk.addedLines(from: before, to: after).map(\.hashValue))
    }

    /// The note's text on this device before the write; nil when it was new.
    var before: String? { found?.string }
    /// The text the write left; nil when it deleted the note.
    var after: String? { left?.string }
    var madeNote: Bool { found == nil }
    var deletedNote: Bool { left == nil }

    /// The two texts, to tell a write from another without reading them.
    struct Texts: Hashable { let before: KeptText?, after: KeptText? }
    var texts: Texts { Texts(before: found, after: left) }

    /// The bytes its texts hold, those of other writes left out.
    var ownSize: Int { (found?.ownSize ?? 0) + (left?.ownSize ?? 0) }

    /// The last text of the note it knows.
    var lastText: String? { after ?? before }

    /// The same write, its texts kept against those of `other`, a write of
    /// the same note.
    func kept(like other: AgentWrite) -> AgentWrite {
        guard let theirs = other.left ?? other.found else { return self }
        return AgentWrite(self, found: found.map { .keeping($0, like: theirs) }, like: theirs)
    }

    private init(_ write: AgentWrite, found: KeptText?, like theirs: KeptText) {
        (path, agent, why, atMs, seq) = (write.path, write.agent, write.why, write.atMs, write.seq)
        self.found = found
        left = write.left.map { .keeping($0, like: found ?? theirs) }
        addedLines = write.addedLines
    }
}

extension [AgentWrite] {
    /// The same writes, a note's texts kept against each other.
    func sharingTexts() -> [AgentWrite] {
        var last: [String: AgentWrite] = [:]
        return map { write in
            let kept = last[write.path].map(write.kept(like:)) ?? write
            last[write.path] = kept
            return kept
        }
    }
}
