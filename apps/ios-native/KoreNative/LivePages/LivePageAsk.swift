import Foundation

/// A question as it comes from the page, and the answer as it goes back:
/// JSON text both ways, so nothing but plain data crosses.
enum LivePageAsk: Equatable {
    case notes(LivePageDoor.NotesQuestion)
    case mentions(LivePageDoor.MentionsQuestion)
    case tasks(LivePageDoor.TasksQuestion)
    /// What the page comes down to, for where only a card of it shows.
    case summary(LivePageSummary)
    /// Show a note, at a place in its text; `follow` only moves the one this
    /// page already has open beside it.
    case open(id: String, at: Int, follow: Bool)
    /// Leave a task done, or open.
    case tick(task: String, done: Bool)
    /// Give a property another of its values, from Kore's menu.
    case choose(note: String, property: String)
    /// The page has an error it does not handle.
    case failed(LivePageFailure)

    static let sizeLimit = 16 * 1024

    init(json: String, today: String) throws {
        guard json.utf8.count <= Self.sizeLimit, let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw LivePageDoor.Refusal.malformed("a question is a small object")
        }
        var fields = Fields(object)
        switch try fields.text("ask") {
        case "notes":
            let which = try fields.which()
            self = .notes(.init(which: which, properties: try fields.texts("properties"), limit: try fields.number("limit", or: 200), after: try fields.number("after", or: 0)))
        case "mentions":
            let of = try fields.which()
            self = .mentions(.init(of: of, properties: try fields.texts("properties"), since: try fields.text("since"),
                                   until: try fields.has("until") ? fields.text("until") : today, days: try fields.number("days", or: 1),
                                   limit: try fields.number("limit", or: 200), after: try fields.number("after", or: 0)))
        case "tasks":
            self = .tasks(.init(which: try fields.which(), done: try fields.flag("done"), limit: try fields.number("limit", or: 200), after: try fields.number("after", or: 0)))
        case "summary": self = .summary(try LivePageSummary(text: fields.text("text"), rows: fields.list("rows")))
        case "open": self = .open(id: try fields.text("id"), at: try fields.number("at", or: 0), follow: try fields.flag("follow"))
        case "tick": self = .tick(task: try fields.text("task"), done: try fields.flag("done"))
        case "choose": self = .choose(note: try fields.text("note"), property: try fields.text("property"))
        case "failed":
            self = .failed(.init(message: try fields.text("message"), isRefusal: try fields.flag("refusal"), line: try fields.number("line", or: 0)))
        case let other: throw LivePageDoor.Refusal.malformed("Kore has no “\(other.prefix(40))” question")
        }
        try fields.finish()
    }

    /// The question's fields, each taken once: one that is left over was
    /// misspelt, and says so rather than being ignored.
    private struct Fields {
        private var left: [String: Any]
        init(_ object: [String: Any]) { left = object }

        func has(_ key: String) -> Bool { left[key] != nil }

        mutating func text(_ key: String) throws -> String {
            guard let text = left.removeValue(forKey: key) as? String, !text.isEmpty else { throw LivePageDoor.Refusal.malformed("“\(key)” is missing or not text") }
            return text
        }

        mutating func texts(_ key: String) throws -> [String] {
            guard let value = left.removeValue(forKey: key) else { return [] }
            guard let texts = value as? [String] else { throw LivePageDoor.Refusal.malformed("“\(key)” is not a list of names") }
            return texts
        }

        mutating func list(_ key: String) throws -> [Any] {
            guard let value = left.removeValue(forKey: key) else { return [] }
            guard let list = value as? [Any] else { throw LivePageDoor.Refusal.malformed("“\(key)” is not a list") }
            return list
        }

        mutating func flag(_ key: String) throws -> Bool {
            guard let value = left.removeValue(forKey: key) else { return false }
            guard let flag = value as? Bool else { throw LivePageDoor.Refusal.malformed("“\(key)” is not true or false") }
            return flag
        }

        mutating func number(_ key: String, or standard: Int) throws -> Int {
            guard let value = left.removeValue(forKey: key) else { return standard }
            guard let number = value as? Int, number >= 0 else { throw LivePageDoor.Refusal.malformed("“\(key)” is not a whole number") }
            return number
        }

        mutating func which() throws -> LivePageDoor.Which {
            switch (has("type"), has("folder")) {
            case (true, false): .type(try text("type"))
            case (false, true): .folder(try text("folder"))
            default: throw LivePageDoor.Refusal.malformed("ask about a “type” or a “folder”")
            }
        }

        func finish() throws {
            if let extra = left.keys.min() { throw LivePageDoor.Refusal.malformed("“\(extra.prefix(40))” is not part of this question") }
        }
    }
}

/// A page in a few words and up to three rows: what its card in the chat
/// shows. The page says it each time it draws; it holds what notes say, so
/// it is kept like the page's picture (LivePageMemory).
struct LivePageSummary: Codable, Equatable, Sendable {
    struct Row: Codable, Equatable, Sendable {
        let title: String
        /// A few words at the row's end.
        var detail: String?
        /// How much there was in each span of time, oldest first: small bars,
        /// and a line over the zeros it ends with.
        var bars: [Double]?
    }

    let text: String
    let rows: [Row]

    static let rowsLimit = 3, barsLimit = 60, wordsLimit = 80

    init(text: String, rows: [Any]) throws {
        self.text = Self.line(text)
        self.rows = try rows.prefix(Self.rowsLimit).map { row in
            guard let row = row as? [String: Any], let title = row["title"] as? String, !title.isEmpty else {
                throw LivePageDoor.Refusal.malformed("a row of the summary has a title")
            }
            let bars = row["bars"] as? [Double]
            return Row(title: Self.line(title), detail: (row["detail"] as? String).map(Self.line),
                       bars: bars.map { $0.suffix(Self.barsLimit).map { $0.isFinite ? max(0, $0) : 0 } })
        }
    }

    private static func line(_ text: String) -> String { String(TextRules.string(TextRules.collapse(Array(text.utf16))).prefix(wordsLimit)) }
}

/// An error the page left for Kore to show: its script's own, or a refusal
/// it did not expect (a type that was renamed), which passes once Kore
/// answers again.
struct LivePageFailure: Equatable {
    /// In the page's own words: shown, never obeyed.
    let message: String
    let isRefusal: Bool
    /// Where in its file; 0 when the page cannot tell.
    let line: Int
}

extension LivePageDoor {
    /// What the app does with a question.
    enum Reply: Equatable {
        /// JSON for the page.
        case data(String)
        /// The same, saying why there is none.
        case refused(String)
        case summary(LivePageSummary)
        /// Show this note; the page only hears that it was done.
        case open(path: String, at: Int, follow: Bool)
        /// Change a note; the page only hears whether it was.
        case act(LivePageAct)
        case failed(LivePageFailure)

        /// What the page hears once the app has done its part.
        static func opened(beside: Bool) -> String { "{\"beside\":\(beside)}" }
        static func acted(_ isChanged: Bool) -> String { "{\"changed\":\(isChanged)}" }
    }

    /// Never throws: a refusal is an answer too, one the page can show.
    func reply(to json: String, today: String) -> Reply {
        do {
            switch try LivePageAsk(json: json, today: today) {
            case .notes(let question): return .data(try Self.json(notes(question)))
            case .mentions(let question): return .data(try Self.json(mentions(question)))
            case .tasks(let question): return .data(try Self.json(tasks(question)))
            case .summary(let summary): return .summary(summary)
            case .open(let id, let at, let follow): return .open(path: try opens(id), at: at, follow: follow)
            case .tick(let task, let done): return .act(try tick(task, done: done))
            case .choose(let note, let property): return .act(try choice(of: property, for: note))
            case .failed(let failure): return .failed(failure)
            }
        } catch {
            let refusal = error as? Refusal ?? .unavailable
            rehearsal?.heard(refusal)
            return .refused(Self.json(refusing: refusal))
        }
    }

    private static func json(_ answer: some Encodable) throws -> String {
        String(decoding: try JSONEncoder().encode(answer), as: UTF8.self)
    }

    private struct RefusalAnswer: Encodable {
        struct Words: Encodable { let code: String, name: String?, message: String }
        let error: Words
    }

    static func json(refusing refusal: Refusal) -> String {
        let (code, name): (String, String?) = switch refusal {
        case .malformed: ("malformed", nil)
        case .outside(let what): ("outside", what)
        case .missing(_, let name): ("missing", name)
        case .unsaid(let what): ("unsaid", what)
        case .unavailable: ("unavailable", nil)
        }
        let words = RefusalAnswer.Words(code: code, name: name, message: refusal.words)
        return (try? json(RefusalAnswer(error: words))) ?? "{\"error\":{\"code\":\"unavailable\"}}"
    }
}
