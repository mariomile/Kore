import Foundation

/// Chat through the Claude Code CLI installed on this Mac, billed to the
/// user's Claude subscription: the Kore Mac app's "claude-cli" provider
/// (packages/core/src/ai/claude-cli.ts), same arguments and privacy fence.
/// The CLI runs in the vault folder with its own Read and Glob (plus Write and
/// Edit, since Kore's chat may change notes); `private: true` notes, `.kore/`
/// and `.git/` get explicit deny rules, and Grep, Bash and the web stay off.
struct ClaudeCodeEngine: ChatEngine {
    let system: String
    let model: String

    static let id = "claude-cli"
    static let tools = ["Read", "Glob", "Task", "Write", "Edit"]
    static let maxTurns = 25

    /// Registered at launch: Claude Code joins the model picker.
    static let host = HostEngine(
        id: id,
        name: "Claude Code",
        logo: "Logo-claude",
        via: "your subscription",
        // "default" stays first: routines and a chat with no pick run on the
        // account's own default. The aliases follow Anthropic's newest of
        // each family (Opus 5.5, Sonnet 5.5, Haiku 5.5 on 2026-12-20).
        models: [
            AIModelOption(id: "default", label: "Account default", contextWindow: 200_000, featured: true),
            AIModelOption(id: "opus", label: "Opus 5.5", contextWindow: 200_000, tier: .smartest, featured: true),
            AIModelOption(id: "sonnet", label: "Sonnet 5.5", contextWindow: 200_000, tier: .balanced, featured: true),
            AIModelOption(id: "haiku", label: "Haiku 5.5", contextWindow: 200_000, tier: .fastest, featured: true),
        ],
        make: { system, model in ClaudeCodeEngine(system: system, model: model) }
    )

    static let missing = "Claude Code isn't installed on this Mac. Install it from claude.com/claude-code, then sign in once in Terminal with `claude`."

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        let root = tools.vault.root.standardizedFileURL.path
        return AgentCLI.withPageTools(tools) { servers, environment in
            AgentCLI.stream(
                name: "claude",
                missing: Self.missing,
                arguments: arguments(root: root, privatePaths: AgentCLI.privatePaths(in: tools.vault), mcp: servers),
                root: root,
                environment: environment,
                input: AgentCLI.prompt(history),
                friendly: Self.friendly,
                reader: LineParser(root: root)
            )
        }
    }

    // MARK: The run

    private func arguments(root: String, privatePaths: [String], mcp: [McpServer]) -> [String] {
        var args = [
            "-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--max-turns", String(Self.maxTurns),
            "--tools", Self.tools.joined(separator: ","),
            "--append-system-prompt", system + "\n\n" + Self.rules(mcp),
            "--settings", Self.settings(root: root, privatePaths: privatePaths, mcp: mcp.map(\.name)),
            // The user's global MCP servers never ride a vault run: only
            // the ones set up in Settings > Connect Agents.
            "--strict-mcp-config",
        ]
        if let config = McpServers.claudeConfig(mcp) { args += ["--mcp-config", config] }
        if model != "default" { args += ["--model", model] }
        return args
    }

    /// What this CLI run adds to Kore's brief: its own tools and the vault's conventions.
    private static func rules(_ servers: [McpServer]) -> String {
        rules + AgentCLI.pageRules(servers)
    }

    private static let rules = """
    You are working inside the user's vault: the current directory, a folder of Markdown files the app picks up live.
    Look notes up with Glob (e.g. "daily/2026-*.md") and Read before you answer; change them with Write and Edit. Never try any other tool, apart from the mcp__ ones you are given.
    """ + "\n" + AgentCLI.vaultRules

    /// The permission fence (claudeCliSettingsJson): every private note, the
    /// index and the history are unreadable; attachments are read-only.
    static func settings(root: String, privatePaths: [String], mcp: [String] = []) -> String {
        let anchored = "/" + (root.hasSuffix("/") ? String(root.dropLast()) : root)
        let fenced = privatePaths.map { "\(anchored)/\($0)" } + ["\(anchored)/.kore/**", "\(anchored)/.git/**"]
        let readOnly = ["\(anchored)/assets/**", "\(anchored)/audio-memos/**"]
        let deny = fenced.flatMap { ["Read(\($0))", "Write(\($0))", "Edit(\($0))"] }
            + readOnly.flatMap { ["Write(\($0))", "Edit(\($0))"] }
            // A page is written by the page tools, which try it first.
            + (mcp.contains(PageToolProtocol.name) ? ["Write", "Edit"].map { "\($0)(\(anchored)/\(PageTools.folder)/**)" } : [])
            + ["Grep", "Bash", "WebSearch", "WebFetch"]
        // A headless run can't ask, so each server's tools are allowed by name.
        var permissions: [String: Any] = ["deny": deny]
        if !mcp.isEmpty { permissions["allow"] = mcp.map { "mcp__\($0)" } }
        let json = try? JSONSerialization.data(withJSONObject: ["permissions": permissions])
        return json.map { String(decoding: $0, as: UTF8.self) } ?? #"{"permissions":{"deny":["Grep","Bash"]}}"#
    }

    static var installed: Bool { AgentCLI.binary("claude") != nil }

    /// The CLI's sign-in errors as the Kore app words them (claude-auth.ts).
    static func friendly(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("log in") || lower.contains("login") || lower.contains("authenticat") || lower.contains("api key") {
            return "Claude Code isn't signed in. Open Terminal, run `claude`, and sign in once."
        }
        return message
    }
}

// MARK: stream-json

/// One run's stream-json lines (createClaudeCliLineParser): top-level text
/// deltas, each tool call as an activity line, each Write or Edit as a note
/// the screens reload once its result lands.
private final class LineParser: AgentLineReader {

    let root: String
    /// Write and Edit calls waiting on their result: id → vault path.
    private var writes: [String: String] = [:]

    init(root: String) { self.root = root.hasSuffix("/") ? root : root + "/" }

    func read(_ line: String, send: (String) -> Void) -> [AgentLine] {
        guard let data = line.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = json["type"] as? String else { return [] }
        let topLevel = json["parent_tool_use_id"] == nil || json["parent_tool_use_id"] is NSNull
        switch type {
        case "stream_event":
            guard topLevel, let event = json["event"] as? [String: Any] else { return [] }
            if event["type"] as? String == "content_block_start", let block = event["content_block"] as? [String: Any],
               let tool = Self.pageTool(block["name"] as? String) { return [.chat(.began(tool: tool))] }
            guard event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return [] }
            return [.chat(.text(text))]
        case "result":
            if json["is_error"] as? Bool == true { return [.failed(json["result"] as? String ?? "Claude Code stopped.")] }
            return []
        case "assistant":
            return blocks(json).compactMap { block in
                guard block["type"] as? String == "tool_use", let id = block["id"] as? String,
                      let name = block["name"] as? String, Self.pageTool(name) == nil else { return nil }
                let input = block["input"] as? [String: Any] ?? [:]
                return .chat(.activity(activity(id: id, tool: name, input: input)))
            }
        case "user":
            return blocks(json).compactMap { block in
                guard block["type"] as? String == "tool_result", let id = block["tool_use_id"] as? String,
                      block["is_error"] as? Bool != true, let path = writes.removeValue(forKey: id) else { return nil }
                return .chat(.wrote(path))
            }
        default:
            return []
        }
    }

    /// The page tool a call names: PageToolServer tells the chat what it did.
    private static func pageTool(_ name: String?) -> String? {
        let prefix = "mcp__\(PageToolProtocol.name)__"
        guard let name, name.hasPrefix(prefix) else { return nil }
        return String(name.dropFirst(prefix.count))
    }

    private func blocks(_ json: [String: Any]) -> [[String: Any]] {
        (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    }

    private func activity(id: String, tool: String, input: [String: Any]) -> ToolActivity {
        let path = (input["file_path"] as? String).map(relative)
        let title = path.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? "a note"
        switch tool {
        case "Read":
            return ToolActivity(tool: "read_notes", summary: "Read \(title)", paths: path.map { [$0] } ?? [])
        case "Glob":
            return ToolActivity(tool: "search_notes", summary: "Looked for \(input["pattern"] as? String ?? "notes")")
        case "Write", "Edit":
            if let path { writes[id] = path }
            return ToolActivity(tool: "edit_note", summary: (tool == "Write" ? "Wrote " : "Edited ") + title, paths: path.map { [$0] } ?? [])
        case "Task", "Agent":
            return ToolActivity(tool: "task", summary: input["description"] as? String ?? "Asked a helper")
        default:
            return ToolActivity(tool: tool, summary: tool)
        }
    }

    private func relative(_ path: String) -> String {
        path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }
}
