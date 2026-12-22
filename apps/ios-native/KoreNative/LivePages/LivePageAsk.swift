import Foundation

/// A question as it comes from the page, and the answer as it goes back:
/// JSON text both ways, so nothing but plain data crosses.
enum LivePageAsk: Equatable {
    case notes(LivePageDoor.NotesQuestion)
    case mentions(LivePageDoor.MentionsQuestion)
    /// Show a note, at a place in its text; `follow` only moves the one this
    /// page already has open beside it.
    case open(id: String, at: Int, follow: Bool)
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
        case "open": self = .open(id: try fields.text("id"), at: try fields.number("at", or: 0), follow: try fields.flag("follow"))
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
        /// Show this note; the page only hears that it was done.
        case open(path: String, at: Int, follow: Bool)
        case failed(LivePageFailure)

        /// What the page hears once the app has done its part.
        static func opened(beside: Bool) -> String { "{\"beside\":\(beside)}" }
    }

    /// Never throws: a refusal is an answer too, one the page can show.
    func reply(to json: String, today: String) -> Reply {
        do {
            switch try LivePageAsk(json: json, today: today) {
            case .notes(let question): return .data(try Self.json(notes(question)))
            case .mentions(let question): return .data(try Self.json(mentions(question)))
            case .open(let id, let at, let follow): return .open(path: try opens(id), at: at, follow: follow)
            case .failed(let failure): return .failed(failure)
            }
        } catch {
            return .refused(Self.json(refusing: error as? Refusal ?? .unavailable))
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
        let words: RefusalAnswer.Words = switch refusal {
        case .malformed(let why): .init(code: "malformed", name: nil, message: "Kore did not understand the question: \(why).")
        case .outside(let what): .init(code: "outside", name: what, message: "This page does not say that it reads \(what).")
        case .missing(let kind, let name): .init(code: "missing", name: name, message: "There is no \(kind.words(name)) in this vault.")
        case .unavailable: .init(code: "unavailable", name: nil, message: "Kore can't read your notes right now.")
        }
        return (try? json(RefusalAnswer(error: words))) ?? "{\"error\":{\"code\":\"unavailable\"}}"
    }
}
