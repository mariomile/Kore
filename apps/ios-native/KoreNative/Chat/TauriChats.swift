import CryptoKit
import Foundation

/// Where a chat's restored or imported photos and files go: photos beside
/// the chats' photos, other files beside their files. Tests pass a folder of their own.
struct ChatFileSink: Sendable {
    var image: @Sendable (_ data: Data, _ ext: String) -> String?
    var file: @Sendable (_ data: Data, _ name: String, _ mediaType: String) -> ChatFileRef?

    static let live = ChatFileSink(
        image: { data, ext in ChatImages.store(data, ext: ext) },
        file: { data, name, mediaType in ChatFiles.save(ChatFile(name: name, mediaType: mediaType, data: data)) })
}

/// The chats the Kore app (Tauri) saved, as Native conversations. Tauri keeps
/// them in the vault itself, in `.kore/index.sqlite` (`chat_conversations`
/// and `chat_messages`, migration 0008: one row per exchange, its parts as
/// JSON) with attached files under `.kore/chat-attachments/`; Native keeps
/// one JSON file per chat under Application Support (`ChatHistory`). Each
/// Tauri turn becomes the user's message and the reply: the reply's text,
/// one activity line per tool call, the reasoning and any error notice.
/// Ids are derived from Tauri's, so reading the same vault twice gives the
/// same conversations and `ChatHistory.adopt` keeps one of each.
enum TauriChats {
    static func database(_ root: URL) -> URL { root.appending(path: ".kore/index.sqlite") }

    /// Every chat saved in the vault at `root`, newest first, but the ones
    /// whose id is in `known` (already in the history: their files aren't
    /// copied again); empty when the vault has no Tauri index, nil when its
    /// index can't be read now (busy, or from before chats), to try again.
    static func read(root: URL, sink: ChatFileSink = .live, skipping known: Set<UUID> = []) -> [Conversation]? {
        let url = database(root)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return [] }
        guard let db = try? SQLite(url, readOnly: true),
              let chats = try? db.rows("SELECT id, title, created_ms, updated_ms FROM chat_conversations ORDER BY updated_ms DESC", [], {
                  (id: $0.text(0), title: $0.text(1), created: $0.int(2), updated: $0.int(3))
              }) else { return nil }
        var found: [Conversation] = []
        for chat in chats where !known.contains(uuid(chat.id)) {
            // One chat that can't be read now means trying again, never a
            // history marked as imported with that chat missing.
            guard let turns = try? db.rows("SELECT id, user_text, attachments, parts FROM chat_messages WHERE conversation_id = ? ORDER BY seq", [.text(chat.id)], {
                (id: $0.text(0), text: $0.text(1), attachments: $0.text(2), parts: $0.text(3))
            }) else { return nil }
            let messages = turns.flatMap { turn in
                message(turn: turn.id, text: turn.text, attachments: json(turn.attachments), parts: json(turn.parts), root: root, sink: sink)
            }
            guard !messages.isEmpty else { continue }
            found.append(Conversation(id: uuid(chat.id), title: chat.title.isEmpty ? "Chat" : chat.title,
                                      created: date(chat.created), updated: date(chat.updated), messages: messages))
        }
        return found
    }

    /// One Tauri turn as the user's message and the assistant's reply.
    static func message(turn: String, text: String, attachments: [[String: Any]], parts: [[String: Any]], root: URL, sink: ChatFileSink) -> [ChatMessage] {
        var question = ChatMessage(id: uuid(turn), role: .user, text: text)
        var images: [String] = [], files: [ChatFileRef] = []
        for attachment in attachments {
            guard let mediaType = attachment["mediaType"] as? String, let data = bytes(attachment, root: root) else { continue }
            let name = attachment["name"] as? String ?? "Attachment"
            if mediaType.hasPrefix("image/") {
                if let stored = sink.image(data, (name as NSString).pathExtension.isEmpty ? "png" : (name as NSString).pathExtension.lowercased()) { images.append(stored) }
            } else if let ref = sink.file(data, name, mediaType) {
                files.append(ref)
            }
        }
        question.images = images.isEmpty ? nil : images
        question.files = files.isEmpty ? nil : files
        var reply = ChatMessage(id: uuid(turn + "#reply"), role: .assistant, text: "")
        var prose: [String] = []
        for part in parts {
            switch part["kind"] as? String {
            case "text": if let words = part["text"] as? String { prose.append(words) }
            case "tool": if let line = toolActivity(part) { reply.activity.append(line) }
            case "step": if let line = stepActivity(part) { reply.activity.append(line) }
            case "thinking":
                // Several stretches of reasoning read as one summary, their time summed.
                if let words = part["text"] as? String, !words.isEmpty {
                    let before = reply.thinking
                    reply.thinking = ChatThinking(text: [before?.text ?? "", words].filter { !$0.isEmpty }.joined(separator: "\n\n"),
                                                  durationMs: (before?.durationMs ?? 0) + (part["durationMs"] as? Int ?? 0))
                }
            case "steer":
                // What the user added while the reply ran stays with their words.
                if let words = part["text"] as? String, !words.isEmpty { question.text += "\n\n" + words }
            case "notice": if part["tone"] as? String == "error" { reply.error = part["text"] as? String }
            case "context": reply.sources = (part["notes"] as? [[String: Any]])?.compactMap { $0["path"] as? String }
            default: continue
            }
        }
        reply.text = prose.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let replied = !reply.text.isEmpty || !reply.activity.isEmpty || reply.error != nil
        return [question] + (replied ? [reply] : [])
    }

    /// Tauri's tool chips (`NoteToolCall`), named as Native's tools so the
    /// line gets the same icon.
    private static func toolActivity(_ part: [String: Any]) -> ToolActivity? {
        guard let call = part["call"] as? [String: Any], let tool = call["tool"] as? String else { return nil }
        let paths = (call["paths"] as? [String]) ?? (call["path"] as? String).map { [$0] } ?? []
        let failed = part["error"] is String
        let (name, summary): (String, String) = switch tool {
        case "search": ("search_notes", "Searched notes for \(call["query"] as? String ?? "")")
        case "read": ("read_notes", paths.count == 1 ? "Read \(paths[0])" : "Read \(paths.count) notes")
        case "assets": ("read_assets", "Looked at \(paths.count == 1 ? paths[0] : "\(paths.count) files")")
        case "recents": ("list_recent_notes", "Listed recent notes")
        case "dailies": ("list_daily_notes", "Listed daily notes")
        case "collection": ("list_collection", "Read #\(call["tag"] as? String ?? "")")
        case "setProperty": ("set_note_property", "Set \(call["key"] as? String ?? "a property") on \(paths.first ?? "a note")")
        case "editNote": ("edit_note", "Edited \(paths.first ?? "a note")")
        case "tags": ("list_tags", "Listed tags")
        case "tagIcons": ("list_tag_icons", "Listed tag icons")
        case "setTagIcon": ("set_tag_icon", "Changed the icon of #\(call["tag"] as? String ?? "")")
        case "setTagSchema": ("set_tag_schema", "Changed the fields of #\(call["tag"] as? String ?? "")")
        case "setNoteType": ("set_note_type", "Made \(paths.first ?? "a note") a #\(call["tag"] as? String ?? "")")
        case "browse": ("open_web_page", "Opened \(call["url"] as? String ?? "a page")")
        case "readPage": ("read_web_page", "Read the page")
        case "memory": ("remember", call["label"] as? String ?? "Updated the memory")
        default: (tool, call["label"] as? String ?? tool)
        }
        // A change waited for a yes in Tauri: one that never got it changed nothing.
        let undecided = switch call["decision"] as? String {
        case "rejected": " (declined)"
        case "pending": " (not applied)"
        default: ""
        }
        return ToolActivity(tool: name, summary: summary + undecided, paths: paths, failed: failed,
                            changes: undecided.isEmpty ? nil : [])
    }

    /// A step a CLI engine (Claude Code, Codex) ran in its own loop.
    private static func stepActivity(_ part: [String: Any]) -> ToolActivity? {
        guard let step = part["step"] as? [String: Any], let tool = step["tool"] as? String else { return nil }
        let label = step["label"] as? String ?? tool
        let detail = step["detail"] as? String
        let outcome = part["outcome"] as? [String: Any]
        return ToolActivity(tool: tool, summary: detail.map { "\(label) \($0)" } ?? label,
                            failed: (outcome?["status"] as? String) == "error")
    }

    /// An attachment's bytes: its file under `.kore/chat-attachments/`, or
    /// the `data:` URL an older row carries.
    private static func bytes(_ attachment: [String: Any], root: URL) -> Data? {
        if let path = attachment["path"] as? String, path.hasPrefix(".kore/chat-attachments/"),
           !path.split(separator: "/").contains(".."), let data = try? Data(contentsOf: root.appending(path: path)) {
            return data
        }
        guard let url = attachment["dataUrl"] as? String, let comma = url.firstIndex(of: ","), url[..<comma].hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(url[url.index(after: comma)...]))
    }

    private static func json(_ text: String) -> [[String: Any]] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [[String: Any]] ?? []
    }

    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    /// Tauri's id when it is a UUID (`crypto.randomUUID`), else one derived from it.
    static func uuid(_ id: String) -> UUID {
        if let uuid = UUID(uuidString: id) { return uuid }
        var bytes = Array(SHA256.hash(data: Data(("kore-tauri-chat:" + id).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return NSUUID(uuidBytes: bytes) as UUID
    }

    // MARK: Once per vault

    private static let importedKey = "kore.tauriChatsImported"

    /// Brings the vault's Tauri chats into the chat history the first time
    /// Native opens it; later opens leave the history alone, so a chat the
    /// user deleted here never comes back.
    @MainActor
    static func importOnce(root: URL, into history: ChatHistory) {
        let imported = UserDefaults.standard.stringArray(forKey: importedKey) ?? []
        guard !imported.contains(key(root)), FileManager.default.fileExists(atPath: database(root).path(percentEncoded: false)) else { return }
        let known = Set(history.conversations.map(\.id))
        Task {
            guard let found = await Task.detached(priority: .utility, operation: { read(root: root, skipping: known) }).value else { return }
            history.adopt(found)
            markImported(root)
        }
    }

    /// Records that the vault's chats are in the history (a restore read them).
    static func markImported(_ root: URL) {
        let imported = Set(UserDefaults.standard.stringArray(forKey: importedKey) ?? []).union([key(root)])
        UserDefaults.standard.set(imported.sorted(), forKey: importedKey)
    }

    private static func key(_ root: URL) -> String { root.standardizedFileURL.path }
}
