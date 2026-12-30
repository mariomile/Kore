import Foundation
import Observation

/// A piece of text in the chats list, and where a search found its words.
struct FoundText: Hashable, Sendable {
    let text: String
    var match: Range<String.Index>? = nil

    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// `text` with `query` lit in it, cut to open just before it when it would
    /// fall off the end of a row; nil when the text doesn't say it.
    static func near(_ query: String, in text: String) -> FoundText? {
        guard let first = text.range(of: query, options: options) else { return nil }
        let cut = SearchHelp.opening(of: text, at: first)
        return FoundText(text: cut, match: cut.range(of: query, options: options))
    }
}

/// A row of the chats list, the same on both apps.
struct ChatRow: Hashable, Identifiable, Sendable {
    private(set) var conversation: Conversation
    /// Where the search found its words, in the title and under it.
    var title: FoundText
    var found: FoundText? = nil

    var id: UUID { conversation.id }

    init(_ conversation: Conversation) {
        self.conversation = conversation
        title = FoundText(text: conversation.title)
    }

    /// When a pinned chat was last used; the others stand under their day.
    var day: String? {
        guard conversation.pinned else { return nil }
        let date = conversation.updated, calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInYesterday(date) ? DatePrefs.recency(date) : DatePrefs.shortDate(date)
    }

    /// The line under the title.
    var line: FoundText { found ?? FoundText(text: ChatPreview.line(of: conversation)) }

    /// The row as its chat is now, renamed or pinned since the search.
    func now(_ conversation: Conversation) -> ChatRow {
        var row = self
        row.conversation = conversation
        if title.text != conversation.title { row.title = FoundText(text: conversation.title) }
        return row
    }

    /// Every chat, or the ones that say `query` in their title or a message.
    /// It reads whole conversations, so a search runs off the main thread.
    static func rows(_ conversations: [Conversation], saying query: String = "") -> [ChatRow] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return conversations.map(ChatRow.init) }
        var rows: [ChatRow] = []
        for conversation in conversations {
            guard !Task.isCancelled else { return [] }
            if let row = ChatRow(conversation, saying: query) { rows.append(row) }
        }
        return rows
    }

    private init?(_ conversation: Conversation, saying query: String) {
        self.init(conversation)
        let named = FoundText.near(query, in: conversation.title)
        // Found in the part of the title a row shows: lit there.
        if let named, named.text == conversation.title { title = named }
        let answer = conversation.messages.last { $0.role == .assistant }
        let others = conversation.messages.reversed().filter { $0.id != answer?.id }
        var saidOnDevice = false
        for message in [answer].compactMap(\.self) + others where message.typed.range(of: query, options: FoundText.options) != nil {
            guard message.onDevice != true else { saidOnDevice = true; continue }
            found = FoundText.near(query, in: ChatPreview.clean(message.typed))
            if found != nil { return }
        }
        // Past the part of the title a row shows: brought into view under it.
        if let named, named.text != conversation.title { found = named }
        if named == nil, !saidOnDevice { return nil }
    }

    /// Pinned chats, then the others by the day they were last used.
    static func groups(_ rows: [ChatRow], now: Date = .now, calendar: Calendar = .current) -> [DayGroup<ChatRow>] {
        DayGroups.of(rows.filter(\.conversation.pinned) + rows.filter { !$0.conversation.pinned }, now: now, calendar: calendar,
                     date: \.conversation.updated, pinned: \.conversation.pinned)
    }
}

/// The chats list as it is on screen: every chat, or what a search found.
@MainActor
@Observable
final class ChatFinder {
    var query = ""
    /// The last search that ended; nil when nothing is being searched.
    private var found: (query: String, rows: [ChatRow])?
    /// The rows are those of the words in the field, not of an earlier search.
    var isSettled: Bool { asking.isEmpty || found?.query == asking }

    /// What a search depends on: `find` runs again when it changes.
    struct Ask: Equatable {
        let query: String
        let chats: [Chat]
        struct Chat: Equatable { let id: UUID, title: String, updated: Date, pinned: Bool }
    }

    var asking: String { query.trimmingCharacters(in: .whitespaces) }

    func ask(_ history: ChatHistory) -> Ask {
        let query = asking
        return Ask(query: query, chats: query.isEmpty ? [] : history.conversations.map {
            Ask.Chat(id: $0.id, title: $0.title, updated: $0.updated, pinned: $0.pinned)
        })
    }

    /// Searches off the main thread; the rows on screen stay until it ends.
    func find(in history: ChatHistory) async {
        let query = asking
        guard !query.isEmpty else { return found = nil }
        let rows = await Self.search(history.conversations, query)
        if !Task.isCancelled { found = (query, rows) }
    }

    private nonisolated static func search(_ conversations: [Conversation], _ query: String) async -> [ChatRow] {
        ChatRow.rows(conversations, saying: query)
    }

    func groups(_ history: ChatHistory) -> [DayGroup<ChatRow>] {
        guard !asking.isEmpty, let found else { return ChatRow.groups(ChatRow.rows(history.conversations)) }
        let now = Dictionary(history.conversations.map { ($0.id, $0) }) { first, _ in first }
        return ChatRow.groups(found.rows.compactMap { row in now[row.id].map(row.now) })
    }
}

/// What the line under a chat's title says when nothing is being searched.
enum ChatPreview {
    /// A row shows one line: the rest of a long answer is never read.
    private static let length = 600, enough = 100

    static func line(of conversation: Conversation) -> String {
        guard let last = conversation.messages.last else { return "" }
        let stopped = "Stopped before the end"
        if last.role == .assistant {
            // An error that left no answer says why.
            if let error = last.error, last.text.isEmpty, error != ChatError.interrupted.localizedDescription { return ChatErrorWords.plain(error) }
            if last.error != nil || last.stopped == true { return stopped }
        }
        // Its answers may quote private notes, and the list opens in plain sight.
        if last.onDevice == true || conversation.model?.onDevice == true { return "On this device" }
        guard last.role == .assistant else { return question(last) }
        let said = clean(String(last.text.prefix(length)), enough: enough)
        // An answer can end on what it did, without a word.
        return said.isEmpty ? last.activity.last?.summary ?? stopped : said
    }

    private static func question(_ message: ChatMessage) -> String {
        let words = clean(String(message.typed.prefix(length)), enough: enough)
        guard words.isEmpty else { return words }
        if let file = message.files?.first { return file.name }
        return message.images?.isEmpty == false ? "Photo" : "Attached notes"
    }

    /// A message as one plain line: no Markdown marks, cards, pictures,
    /// tables or code. It stops once it has `enough` characters.
    static func clean(_ text: String, enough: Int = .max) -> String {
        var code = false, said = ""
        for line in text.split(whereSeparator: \.isNewline) {
            guard said.count < enough else { break }
            var line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { code.toggle(); continue }
            guard !code, let first = line.first, first != "|", !line.hasPrefix("::note{") else { continue }
            // A list reads a dozen of these in the frame it opens in: a pattern
            // only for a line that may need it, and none in Swift's slower `Regex`.
            if "-*_".contains(first), line.range(of: #"^[-*_](?:\s*[-*_]){2,}$"#, options: .regularExpression) != nil { continue }
            if line.contains("![[") { line = line.replacingOccurrences(of: #"!\[\[[^\]]*\]\]"#, with: "", options: .regularExpression) }
            if ">#-*+".contains(first) || first.isNumber {
                line = line.replacingOccurrences(of: #"^(?:>\s*)*(?:\[![^\]]*\][+-]?\s*)?(?:(?:[-*+]|\d+[.)])\s+(?:\[.\]\s+)?)?(?:#{1,6}\s+)?"#, with: "", options: .regularExpression)
            }
            said += (said.isEmpty ? "" : " ") + line
        }
        return LatestDecision.plainInline(said)
    }
}

/// The icon that opens a chat's row: whose model was picked for it.
enum ChatMark: Hashable, Sendable {
    case icon(String), logo(String)
}

extension Conversation {
    /// A lock on this device; a neutral chat for one saved without its model,
    /// or whose provider is gone; Kore's plug for a custom endpoint.
    var mark: ChatMark {
        guard let model, model.available else { return .icon("Chat") }
        if model.onDevice { return .icon("Lock") }
        return model.logo.map(ChatMark.logo) ?? .icon("Plug")
    }
}
