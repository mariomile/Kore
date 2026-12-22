import Foundation

/// Granola meeting notes through Granola's public API (a personal API key,
/// created in the Granola desktop app under Settings, Connectors, API keys),
/// one note per meeting holding Granola's AI summary. The API lists only notes
/// whose summary is ready, so a meeting lands once it is complete and is never
/// rewritten afterwards: what the user adds to the note in Kore stays theirs.
/// A port of packages/core/src/connectors/granola.ts, note format included.
///
/// API reference: https://docs.granola.ai/introduction
enum Granola {
    private static let apiBase = "https://public-api.granola.ai/v1"
    private static let pageSize = 30
    /// Spacing between requests, under the API's 5 requests/second sustained rate.
    private static let requestSpacing = 0.25

    struct ListPage: Decodable {
        struct Item: Decodable { let id: String }
        let notes: [Item]
        let hasMore: Bool?
        let cursor: String?
    }

    struct Person: Decodable { let name: String?; let email: String? }

    struct Speaker: Decodable { let source: String?; let attribution: String?; let name: String? }

    struct TranscriptLine: Decodable {
        let speaker: Speaker?
        let text: String
        let start_time: String?
    }

    struct CalendarEvent: Decodable { let scheduled_start_time: String? }
    struct Folder: Decodable { let name: String }

    struct Note: Decodable {
        let id: String
        let title: String?
        let created_at: String
        let web_url: String?
        let calendar_event: CalendarEvent?
        let attendees: [Person]?
        let folder_membership: [Folder]?
        let summary_markdown: String?
        let summary_text: String?
        let private_notes_markdown: String?
        let private_notes_text: String?
        var transcript: [TranscriptLine]?
    }

    /// The `/transcript` endpoint answers a bare array or `{ transcript: [...] }`.
    struct TranscriptReply: Decodable {
        let lines: [TranscriptLine]?

        init(from decoder: Decoder) throws {
            if let array = try? [TranscriptLine](from: decoder) { lines = array; return }
            struct Wrapped: Decodable { let transcript: [TranscriptLine]? }
            lines = try Wrapped(from: decoder).transcript
        }
    }

    private static func authHeaders(_ token: String) -> [String: String] { ["Authorization": "Bearer \(token)"] }

    // MARK: Dates (local, like the Mac)

    private static func parse(_ iso: String) -> Date? { MemoryDates.parse(iso) ?? dateOnly.date(from: iso) }

    private static let dateOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func localDate(_ iso: String) -> String? { parse(iso).map(ConnectorEngine.day) }

    private static func localTime(_ iso: String) -> String? {
        guard let date = parse(iso) else { return nil }
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// When the meeting was: the calendar start, else when the note was made.
    private static func meetingStart(_ note: Note) -> String { note.calendar_event?.scheduled_start_time ?? note.created_at }

    private static func folderNames(_ note: Note) -> [String] {
        var out: [String] = []
        for f in note.folder_membership ?? [] {
            let name = f.name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !out.contains(name) { out.append(name) }
        }
        return out
    }

    private static func speakerLabel(_ line: TranscriptLine) -> String {
        if let name = line.speaker?.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        if line.speaker?.attribution == "me" || line.speaker?.source == "microphone" { return "Me" }
        return "Them"
    }

    /// The transcript as paragraphs, one per speaker turn; nil when empty.
    static func renderTranscript(_ lines: [TranscriptLine]) -> String? {
        var turns: [(speaker: String, text: [String])] = []
        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let speaker = speakerLabel(line)
            if turns.last?.speaker == speaker { turns[turns.count - 1].text.append(text) } else { turns.append((speaker, [text])) }
        }
        guard !turns.isEmpty else { return nil }
        return turns.map { "**\($0.speaker):** \($0.text.joined(separator: " "))" }.joined(separator: "\n\n")
    }

    private static func attendeeNames(_ note: Note) -> [String] {
        var out: [String] = []
        for p in note.attendees ?? [] {
            let name = [p.name, p.email].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            if let name, !out.contains(name) { out.append(name) }
        }
        return out
    }

    private static func summaryBody(_ note: Note) -> String? {
        let s = (note.summary_markdown ?? note.summary_text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    struct Content { var privateNotes = false; var transcript = false }

    /// The full markdown for a meeting note; nil when it has no summary yet.
    static func renderNote(_ note: Note, tags: [String], content: Content = Content()) -> String? {
        guard let summary = summaryBody(note) else { return nil }
        let title = noteTitle(note)
        let start = meetingStart(note)
        var sections = ["# \(title)", summary]
        let privateNotes = (note.private_notes_markdown ?? note.private_notes_text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if content.privateNotes, !privateNotes.isEmpty { sections += ["## My notes", privateNotes] }
        if content.transcript, let transcript = renderTranscript(note.transcript ?? []) { sections += ["## Transcript", transcript] }
        return ConnectorMarkdown.note([
            ("title", .text(title)),
            ("granola_id", .text(note.id)),
            ("date", localDate(start).map { .text($0) }),
            ("time", localTime(start).map { .text($0) }),
            ("attendees", .list(attendeeNames(note))),
            ("granola_folders", .list(folderNames(note))),
            ("granola_url", note.web_url.map { .text($0) }),
            ("tags", .list(tags)),
        ], body: sections.joined(separator: "\n\n") + "\n")
    }

    private static func noteTitle(_ note: Note) -> String {
        let t = ConnectorMarkdown.headingText(note.title ?? "")
        return t.isEmpty ? "Untitled meeting" : t
    }

    /// The meeting's document UUID, from its web URL (`.../d/<uuid>`): the id
    /// that notes written through Granola's app side carry as `granola_id`,
    /// where the public API's own id is a `not_` one.
    private static func documentID(_ note: Note) -> String? {
        MemoryText.first(#"/d/([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})"#, in: note.web_url ?? "", options: .caseInsensitive)?[1]
    }

    private static func meetingNote(_ note: Note, tags: [String], content: Content) -> ConnectorNote? {
        guard let source = renderNote(note, tags: tags, content: content) else { return nil }
        let start = meetingStart(note)
        let date = localDate(start)
        let time = localTime(start)
        let title = noteTitle(note)
        var out = ConnectorNote(
            sourceId: note.id,
            fields: ["title": title, "date": date ?? "", "time": time?.replacingOccurrences(of: ":", with: ".") ?? "",
                     "month": date.map { String($0.prefix(7)) } ?? "", "year": date.map { String($0.prefix(4)) } ?? "",
                     "folder": folderNames(note).first ?? ""],
            source: source, merge: { _ in nil }, adopts: nil, day: nil, title: title)
        if let alias = documentID(note) { out.aliases = [alias] }
        if let date { out.day = (date, time) }
        return out
    }

    private static func verify(_ token: String, _ fetch: HTTPFetch) async throws {
        _ = try await HTTP.getJSON(fetch, "\(apiBase)/notes?page_size=1", headers: authHeaders(token), as: ListPage.self, what: "Granola")
    }

    /// One meeting's detail, with its transcript when asked. A transcript too
    /// large to inline (HTTP 413) comes from its own endpoint instead.
    private static func fetchNote(_ input: ConnectorFetchInput, _ id: String, withTranscript: Bool) async throws -> Note {
        let url = "\(apiBase)/notes/\(id.addingPercentEncoding(withAllowedCharacters: HTTP.queryAllowed) ?? id)"
        let headers = authHeaders(input.token)
        if !withTranscript { return try await HTTP.getJSON(input.fetch, url, headers: headers, as: Note.self, what: "Granola note") }
        do {
            return try await HTTP.getJSON(input.fetch, "\(url)?include=transcript", headers: headers, as: Note.self, what: "Granola note")
        } catch let error as ConnectorError where error.status == 413 {}
        var note = try await HTTP.getJSON(input.fetch, url, headers: headers, as: Note.self, what: "Granola note")
        await HTTP.sleep(requestSpacing)
        let reply = try await HTTP.getJSON(input.fetch, "\(url)/transcript", headers: headers, as: TranscriptReply.self, what: "Granola transcript")
        note.transcript = reply.lines
        return note
    }

    private static func fetchNotes(_ input: ConnectorFetchInput) -> AsyncThrowingStream<ConnectorNote, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let content = Content(privateNotes: input.options["privateNotes"] == true, transcript: input.options["transcript"] == true)
                    var cursor: String?
                    repeat {
                        var items = ["page_size=\(pageSize)"]
                        if let since = input.since { items.append("created_after=" + (Readwise.isoString(since).addingPercentEncoding(withAllowedCharacters: HTTP.queryAllowed) ?? "")) }
                        if let cursor { items.append("cursor=" + (cursor.addingPercentEncoding(withAllowedCharacters: HTTP.queryAllowed) ?? "")) }
                        let page = try await HTTP.getJSON(input.fetch, "\(apiBase)/notes?\(items.joined(separator: "&"))",
                                                          headers: authHeaders(input.token), as: ListPage.self, what: "Granola notes")
                        for listed in page.notes {
                            if input.isStale() { continuation.finish(); return }
                            // Meeting notes are written once, so a known meeting needs no detail fetch.
                            if await input.hasNote(listed.id) { continue }
                            await HTTP.sleep(requestSpacing)
                            let note = try await fetchNote(input, listed.id, withTranscript: content.transcript)
                            if let rendered = meetingNote(note, tags: input.tags, content: content) { continuation.yield(rendered) }
                        }
                        cursor = page.hasMore == true ? page.cursor.flatMap { $0.isEmpty ? nil : $0 } : nil
                    } while cursor != nil && !input.isStale()
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static let definition = ConnectorDef(
        id: .granola, label: "Granola",
        detail: "Meeting notes with Granola’s AI summary, one note per meeting.",
        idKey: "granola_id", defaultFolder: "Granola", defaultPattern: "{date} {title}",
        patternFields: ["title", "date", "time", "month", "year", "folder"],
        exampleFields: ["title": "Weekly sync", "date": "2026-11-17", "time": "09.30", "month": "2026-11", "year": "2026", "folder": "Team"],
        defaultTags: ["meeting"],
        options: [
            ConnectorOption(key: "privateNotes", label: "My notes", detail: "What you typed in Granola during the meeting, under the summary."),
            ConnectorOption(key: "transcript", label: "Transcript", detail: "The full conversation at the end of the note."),
        ],
        dailyHeading: "Meetings",
        tokenURL: URL(string: "https://docs.granola.ai/help-center/sharing/integrations/granola-api")!,
        tokenHint: "Create the key with both Personal notes and Public notes. With Public notes alone, Kore sees only meetings shared with your workspace.",
        tokenLabel: "API key", tokenNoun: "API key",
        overlap: 3 * 24 * 60 * 60, verify: verify, fetchNotes: fetchNotes)
}

extension ConnectorDef {
    static let granola = Granola.definition
}
