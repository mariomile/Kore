import Foundation

// The small pieces a reply carries besides its words: the thinking line, the
// notes that rode along, the line diff of an edit and the composer's scope
// chip text. Pure, so the Mac app and the tests share them.

/// What the model did before it answered: the provider's reasoning summary
/// (empty when it streams none) and how long it took. `durationMs` stays nil
/// while the model is still at it (Kore's `thinking` part, chat-thinking.tsx).
struct ChatThinking: Codable, Hashable, Sendable {
    var text = ""
    var durationMs: Int?
    /// When the current stretch began; never saved.
    private var since: Date?
    private var spent = 0

    private enum CodingKeys: String, CodingKey { case text, durationMs }

    /// A finished stretch, as a saved reply keeps it: no clock running.
    init(text: String, durationMs: Int) {
        self.text = text
        self.durationMs = durationMs
    }

    /// Starts the clock: the reply is being worked on.
    init(startedAt: Date) { since = startedAt }

    /// More of the summary arrived; the line is live again.
    mutating func add(_ delta: String, at now: Date) {
        if since == nil { since = now }
        text += delta
        durationMs = nil
    }

    /// The model moved on to acting or answering: closes the stretch.
    mutating func settle(at now: Date) {
        guard let started = since else { return }
        spent += max(0, Int(now.timeIntervalSince(started) * 1000))
        durationMs = spent
        since = nil
    }

    /// The newest `**Heading**` of the summary: what the model is on now.
    static func headline(_ text: String) -> String? {
        var found: String?
        var rest = text[...]
        while let open = rest.range(of: "**") {
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "**") else { break }
            let inner = after[..<close.lowerBound]
            if !inner.isEmpty, !inner.contains("*"), !inner.contains("\n") {
                let trimmed = inner.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { found = trimmed }
            }
            rest = after[close.upperBound...]
        }
        return found
    }

    /// `Thought for 12s`: seconds under a minute, then minutes.
    static func label(durationMs: Int) -> String {
        let seconds = Int((Double(durationMs) / 1000).rounded())
        if seconds < 1 { return "Thought" }
        if seconds < 60 { return "Thought for \(seconds)s" }
        return "Thought for \(Int((Double(seconds) / 60).rounded()))m"
    }

    /// The line's words: while live the newest heading or "Thinking", after
    /// it "Thought for 12s".
    func line(live: Bool) -> String {
        if live, durationMs == nil { return Self.headline(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? "Thinking" }
        return Self.label(durationMs: durationMs ?? 0)
    }
}

/// Puts a reply's words together as they arrive.
enum ReplyWords {
    /// `text` with `delta` after it. What the model says after a step is a new
    /// paragraph, one blank line below: the engines send the two pieces with
    /// nothing, a newline or a blank line in between.
    static func adding(_ delta: String, to text: String, afterStep: Bool) -> String {
        guard afterStep, !text.isEmpty else { return text + delta }
        let newlines = text.reversed().prefix { $0.isNewline }.count
        return text + String(repeating: "\n", count: max(0, 2 - newlines)) + delta.drop { $0.isNewline }
    }
}

/// The notes that rode along with a question: the ones attached to it.
enum ContextSources {
    /// Paths in the "(Attached notes: [[Title]] (path: a/b.md), ...)" line the
    /// model reads, in order and without repeats.
    static func paths(in question: String) -> [String] {
        guard let range = question.range(of: "\n\n(Attached notes: ") else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        var rest = question[range.upperBound...]
        while let open = rest.range(of: "(path: ") {
            let after = rest[open.upperBound...]
            // Up to the next note or the line's end: a name may hold a ")".
            guard let close = after.range(of: "), [[") ?? after.range(of: "))", options: .backwards) else { break }
            let path = String(after[..<close.lowerBound])
            if !path.isEmpty, seen.insert(path).inserted { out.append(path) }
            rest = after[close.lowerBound...]
        }
        return out
    }

    /// Every note the conversation carried, once each, first seen first
    /// (core transcript.ts conversationContextNotes): the "Notes in this chat" tally.
    static func conversation(_ messages: [ChatMessage]) -> [String] {
        var seen = Set<String>()
        return messages.flatMap { $0.sources ?? [] }.filter { seen.insert($0).inserted }
    }

    /// "1 note" / "3 notes".
    static func count(_ n: Int) -> String { "\(n) \(n == 1 ? "note" : "notes")" }
}

/// What the composer's context chip says (chat-focus-drawer.tsx): the whole
/// vault, or the picked notes, the first one named and the rest counted.
struct ChatScope: Equatable {
    var title: String
    var detail: String
    var spoken: String

    static let maxNotes = 5

    init(titles: [String], vault: String) {
        if let first = titles.first {
            title = first
            detail = titles.count == 1 ? "This note" : "+ \(titles.count - 1) more"
            spoken = "Chat about \(titles.joined(separator: ", ")). Change"
        } else {
            title = "All notes"
            detail = vault
            spoken = "Chat about all notes in \(vault). Change"
        }
    }
}

/// One row of an edit's line diff.
struct DiffRow: Equatable {
    enum Kind { case same, added, removed }
    let kind: Kind
    let text: String
}

enum ChatDiff {
    /// `diffLines` of line-diff.ts: unchanged lines as `same`, each change as
    /// its removed lines then its added ones. A trailing newline does not
    /// count as a changed last line.
    static func rows(before: String, after: String) -> [DiffRow] {
        let old = lines(before)
        var out: [DiffRow] = []
        var cursor = 0
        for hunk in LineDiff.hunks(old, lines(after)) {
            out += old[cursor..<hunk.start].map { DiffRow(kind: .same, text: $0) }
            out += old[hunk.start..<hunk.end].map { DiffRow(kind: .removed, text: $0) }
            out += hunk.lines.map { DiffRow(kind: .added, text: $0) }
            cursor = hunk.end
        }
        out += old[cursor...].map { DiffRow(kind: .same, text: $0) }
        return out
    }

    private static func lines(_ text: String) -> [String] {
        var parts = text.components(separatedBy: "\n")
        if parts.last == "" { parts.removeLast() }
        return parts
    }
}

/// Whether OpenAI's Responses API takes a reasoning summary for this model:
/// the reasoning families (the AI SDK's own test).
enum ReasoningModels {
    static func openAI(_ model: String) -> Bool {
        if model.hasPrefix("gpt-5-chat") { return false }
        return ["o1", "o3", "o4", "gpt-5", "gpt-6"].contains { model.hasPrefix($0) }
    }
}
