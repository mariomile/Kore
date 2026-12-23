import Foundation

/// Which agent last wrote each line of a note (Tauri's line-author-shading),
/// read from the texts Kore Cloud keeps where there is no Git to blame:
/// every text in the order it was written, each line keeping its writer until
/// another text changes it. Kore Cloud keeps the last text of every writer
/// before the next one's (schema.ts, the snapshot trigger), so a line that
/// changed between two kept texts is the later one's. The owner's lines, and
/// the ones older than what is kept, have no agent. No UI here.
struct LineAgents: Equatable, Sendable {
    private(set) var lines: [String] = []
    private(set) var agents: [String?] = []

    /// `text`, every line of it `agent`'s (nil: the owner's).
    init(_ text: String, by agent: String?) {
        lines = Self.split(text)
        agents = Array(repeating: agent, count: lines.count)
    }

    /// `agreed` is the last text this device and Kore Cloud share, with its
    /// version: Kore Cloud names the writer of its current text but does not
    /// send the text with the history. When this device is not on that
    /// version, the current text's writer is left out rather than guessed.
    init(history: CloudNoteHistory, agreed: (version: Int, source: String)?) {
        var known: LineAgents?
        func take(_ source: String, _ version: Int, _ agent: String?) {
            // The first text there is says nothing about who wrote it before,
            // unless it is the note's very first.
            known = known?.carried(to: source, by: agent) ?? LineAgents(source, by: version == 1 ? agent : nil)
        }
        for kept in history.versions.reversed() {
            guard let source = kept.source else { known = nil; continue }
            take(source, kept.version, kept.author)
        }
        if let live = history.live, let agreed, agreed.version == live.version {
            take(agreed.source, live.version, live.author)
        }
        self = known ?? LineAgents("", by: nil)
    }

    /// The same lines in `text`: unchanged ones keep their agent, new ones
    /// are `agent`'s (nil: the owner's).
    func carried(to text: String, by agent: String? = nil) -> LineAgents {
        var next = LineAgents(text, by: agent)
        var from = 0, to = 0
        for hunk in LineDiff.hunks(lines, next.lines) {
            while from < hunk.start {
                next.agents[to] = agents[from]
                from += 1
                to += 1
            }
            from = hunk.end
            to += hunk.lines.count
        }
        while from < agents.count, to < next.agents.count {
            next.agents[to] = agents[from]
            from += 1
            to += 1
        }
        return next
    }

    /// Each agent's lines as the editor finds them, by their trimmed words.
    /// Words that also stand on a line no agent wrote name no one.
    var byWords: [String: String] {
        var found: [String: String] = [:]
        var others: Set<String> = []
        for (line, agent) in zip(lines, agents) {
            let words = line.trimmingCharacters(in: .whitespaces)
            if words.isEmpty { continue }
            if let agent { found[words] = agent } else { others.insert(words) }
        }
        return found.filter { !others.contains($0.key) }
    }

    /// A hue per agent name, 0 to 1, the same everywhere (Tauri's agentHue).
    static func hue(_ name: String) -> Double {
        var hash: UInt32 = 0
        for unit in name.lowercased().utf16 { hash = hash &* 31 &+ UInt32(unit) }
        return Double(hash % 360) / 360
    }

    private static func split(_ text: String) -> [String] {
        NoteVersions.lines(text.replacingOccurrences(of: "\r\n", with: "\n"))
    }
}
