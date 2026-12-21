import Foundation

/// What agents do through `kore mcp`, from the live log it keeps in the
/// vault (`.kore/agent-activity.jsonl`), as Tauri's agent-activity.ts reads
/// it: the notes an agent asked to show (`open_note`, with the passages it
/// names) and the lines its writes added. Pure text: no UI here.
struct AgentActivityEvent: Equatable, Sendable {
    enum Kind: Sendable { case read, write, show }
    let agent: String
    let kind: Kind
    let path: String
    /// For a show: exact passages of the note to light.
    let passages: [String]
    /// For a write: the lines it added, trimmed, blank lines left out.
    let lines: [String]
    let atMs: Int64
}

enum AgentActivity {
    static let logPath = ".kore/agent-activity.jsonl"
    /// Most bytes one read hands back: only a reader far behind is cut short.
    private static let maxRead: UInt64 = 512 * 1024

    private static let clients = [
        "claude-code": "Claude Code", "claude-ai": "Claude", "codex": "Codex", "codex-mcp-client": "Codex",
        "cursor": "Cursor", "cursor-vscode": "Cursor", "gemini-cli": "Gemini CLI", "windsurf": "Windsurf", "zed": "Zed",
    ]

    /// The name to show: the agent's own, else the MCP client it came through.
    static func displayName(agent: String, client: String?) -> String {
        if agent != "MCP" { return agent }
        let key = client?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        if key.isEmpty { return "Agent" }
        if key.hasPrefix("local-agent-mode") { return "Claude" }
        return clients[key] ?? key.split(whereSeparator: { "-_ ".contains($0) }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// The events in a chunk of the log, oldest first. Events older than
    /// `sinceMs` are history, not presence; so are malformed lines.
    static func parse(_ text: String, since sinceMs: Int64) -> [AgentActivityEvent] {
        var events: [AgentActivityEvent] = []
        for raw in text.split(separator: "\n") {
            guard let data = raw.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let at = (json["at"] as? NSNumber)?.int64Value,
                  let agent = json["agent"] as? String,
                  let path = json["path"] as? String,
                  let kind = json["kind"] as? String, at >= sinceMs else { continue }
            let name = displayName(agent: agent, client: json["client"] as? String)
            switch kind {
            case "read":
                events.append(AgentActivityEvent(agent: name, kind: .read, path: path, passages: [], lines: [], atMs: at))
            case "show":
                events.append(AgentActivityEvent(agent: name, kind: .show, path: path, passages: json["passages"] as? [String] ?? [], lines: [], atMs: at))
            case "write":
                let added = (json["added"] as? String ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                events.append(AgentActivityEvent(agent: name, kind: .write, path: path, passages: [], lines: added, atMs: at))
            default:
                continue
            }
        }
        return events
    }

    /// The complete lines appended since byte `offset`, and where to read
    /// next. A log shorter than `offset` was started over; a missing one is empty.
    static func read(root: URL, since offset: UInt64) -> (text: String, offset: UInt64) {
        guard let file = try? FileHandle(forReadingFrom: root.appendingPathComponent(logPath)) else { return ("", 0) }
        defer { try? file.close() }
        guard let length = try? file.seekToEnd() else { return ("", offset) }
        var from = length < offset ? 0 : offset
        if from == length { return ("", length) }
        from = max(from, length > maxRead ? length - maxRead : 0)
        guard (try? file.seek(toOffset: from)) != nil, var bytes = try? file.read(upToCount: Int(length - from)) else { return ("", offset) }
        // A line still being appended waits for the next read.
        guard let end = bytes.lastIndex(of: 10) else { return ("", from) }
        bytes = bytes.prefix(through: end)
        return (String(decoding: bytes, as: UTF8.self), from + UInt64(bytes.count))
    }

    // MARK: Passages

    /// Inline syntax the editor may or may not show: left out on both sides.
    private static let syntax: Set<unichar> = Set("*_=~`[]".utf16)

    /// `text` without inline syntax, whitespace runs folded to one space,
    /// and where each kept character came from (UTF-16 offsets).
    private static func normalize(_ text: String) -> (text: String, at: [Int]) {
        let units = Array(text.utf16)
        var out: [unichar] = []
        var at: [Int] = []
        var space = false
        var index = 0
        while index < units.count {
            let unit = units[index]
            defer { index += 1 }
            // A link's address is not what the page reads: `](url)` is left out.
            if unit == 93, index + 1 < units.count, units[index + 1] == 40, let close = units[(index + 2)...].firstIndex(of: 41) {
                index = close
                continue
            }
            if syntax.contains(unit) { continue }
            if let scalar = Unicode.Scalar(unit), Character(scalar).isWhitespace {
                space = !out.isEmpty
                continue
            }
            if space { out.append(32); at.append(index); space = false }
            out.append(unit)
            at.append(index)
        }
        return (String(utf16CodeUnits: out, count: out.count), at)
    }

    private static let linePrefix = try! NSRegularExpression(pattern: #"^\s*(?:#{1,6}\s+|>\s*|(?:[-*+]|\d+[.)])\s+(?:\#(TaskMarks.box)\s+)?)*"#, options: [.caseInsensitive])
    private static let markdownLink = try! NSRegularExpression(pattern: #"\[([^\]]*)\]\([^)]*\)"#)
    private static let wikiAlias = try! NSRegularExpression(pattern: #"\[\[[^\]|]*\|([^\]]*)\]\]"#)

    /// A passage's lines as the editor's text would read them.
    private static func passageLines(_ passage: String) -> [String] {
        passage.components(separatedBy: "\n").map { line in
            var text = line as NSString
            var full = NSRange(location: 0, length: text.length)
            if let prefix = linePrefix.firstMatch(in: line, range: full) { text = text.substring(from: prefix.range.length) as NSString }
            for pattern in [markdownLink, wikiAlias] {
                full = NSRange(location: 0, length: text.length)
                text = pattern.stringByReplacingMatches(in: text as String, range: full, withTemplate: "$1") as NSString
            }
            return normalize(text as String).text
        }.filter { $0.utf16.count >= 2 }
    }

    /// Where the passages sit in a note's text, each line found in order,
    /// after the one before it, so a short line matches the passage's own
    /// occurrence rather than an earlier look-alike. Sorted by position.
    static func passageRanges(in text: String, passages: [String]) -> [NSRange] {
        let whole = text as NSString
        var blocks: [(start: Int, text: NSString, at: [Int])] = []
        var location = 0
        while location < whole.length {
            let line = whole.lineRange(for: NSRange(location: location, length: 0))
            var content = line
            while content.length > 0, [10, 13].contains(whole.character(at: NSMaxRange(content) - 1)) { content.length -= 1 }
            let n = normalize(whole.substring(with: content))
            blocks.append((content.location, n.text as NSString, n.at))
            location = NSMaxRange(line)
        }
        var ranges: [NSRange] = []
        for passage in passages {
            var block = 0
            var from = 0
            for line in passageLines(passage) {
                for index in block..<max(block, blocks.count) {
                    let candidate = blocks[index]
                    let start = index == block ? from : 0
                    guard start <= candidate.text.length else { continue }
                    let found = candidate.text.range(of: line, options: [], range: NSRange(location: start, length: candidate.text.length - start))
                    guard found.location != NSNotFound else { continue }
                    let end = found.location + found.length - 1
                    let lo = candidate.start + candidate.at[found.location]
                    ranges.append(NSRange(location: lo, length: candidate.start + candidate.at[end] + 1 - lo))
                    block = index
                    from = end + 1
                    break
                }
            }
        }
        return ranges.sorted { $0.location < $1.location }
    }
}
