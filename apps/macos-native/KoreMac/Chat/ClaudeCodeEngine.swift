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
    let effort: ChatEffort?

    static let id = "claude-cli"
    static let tools = ["Read", "Glob", "Task", "Write", "Edit"]
    static let maxTurns = 25

    /// Registered at launch: Claude Code joins the model picker.
    static let host = HostEngine(
        id: id,
        name: "Claude Code",
        logo: "Logo-claude",
        maker: "Claude",
        via: "your subscription",
        // The aliases follow Anthropic's newest of each family (Opus 5.6,
        // Sonnet 5.6, Haiku 5.5, Fable 5.2 on 2026-12-22); all take the five
        // effort levels.
        models: [
            AIModelOption(id: "opus", label: "Opus 5.6", contextWindow: 200_000, tier: .smartest, released: "2026-12-21", featured: true, efforts: ChatEffort.allCases),
            AIModelOption(id: "sonnet", label: "Sonnet 5.6", contextWindow: 200_000, tier: .balanced, released: "2026-12-21", featured: true, efforts: ChatEffort.allCases),
            AIModelOption(id: "haiku", label: "Haiku 5.5", contextWindow: 200_000, tier: .fastest, featured: true, efforts: ChatEffort.allCases),
            AIModelOption(id: "fable", label: "Fable 5.2", contextWindow: 200_000, tier: .smartest, efforts: ChatEffort.allCases),
        ],
        retired: ["default"],
        installed: { AgentCLI.binary("claude") != nil },
        make: { system, model, effort in ClaudeCodeEngine(system: system, model: model, effort: effort) }
    )

    static let missing = "Claude Code isn't installed on this Mac. Install it with `npm install -g @anthropic-ai/claude-code` in Terminal, then sign in from Settings → AI."

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        let root = tools.vault.root.standardizedFileURL.path
        let mcp = McpServers.resolved()
        let own = OwnMcp.enabled(root)
        // Photos and PDFs ride as content blocks on the stream-json input,
        // which stays open for the CLI's permission questions until the answer ends.
        let input = AgentCLI.input(history, accepts: [.image, .document])
        return AgentCLI.stream(
            name: "claude",
            missing: Self.missing,
            arguments: arguments(root: root, privatePaths: AgentCLI.privatePaths(in: tools.vault), mcp: mcp.servers, own: own),
            root: root,
            environment: mcp.env,
            input: Self.userLine(input) + "\n",
            keepStdinOpen: true,
            friendly: Self.friendly,
            reader: ClaudeCodeLines(root: root, allowOwnTools: own)
        )
    }

    // MARK: The run

    func arguments(root: String, privatePaths: [String], mcp: [McpServer], own: Bool) -> [String] {
        var args = [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--max-turns", String(Self.maxTurns),
            "--tools", Self.tools.joined(separator: ","),
            // Nobody answers a headless run's questions: what the settings
            // below don't allow by name is refused, whatever mode the user's
            // own Claude Code starts in.
            "--permission-mode", "default",
            "--append-system-prompt", system + "\n\n" + Self.rules,
            "--settings", Self.settings(root: root, privatePaths: privatePaths, mcp: mcp.map(\.name)),
        ]
        // By default the user's global MCP servers never ride a vault run:
        // only the ones set up in Settings > AI. A vault that opted in also
        // loads their own servers and claude.ai connectors; their names are
        // unknown here, so each call is put to Kore (ClaudeCodeLines) instead.
        args += own ? ["--permission-prompt-tool", "stdio"] : ["--strict-mcp-config"]
        if let config = McpServers.claudeConfig(mcp) { args += ["--mcp-config", config] }
        return args + Self.modelArguments(model, effort)
    }

    static func modelArguments(_ model: String, _ effort: ChatEffort?) -> [String] {
        ["--model", model] + (effort.map { ["--effort", $0.rawValue] } ?? [])
    }

    /// claudeStreamJsonUserLine: the question, then each file after its
    /// label, so the prompt's `[Attachment N: name]` markers resolve.
    static func userLine(_ input: AgentCLI.Input) -> String {
        var content: [[String: Any]] = [["type": "text", "text": input.text]]
        for file in input.attachments {
            content.append(["type": "text", "text": "[\(file.label)]"])
            content.append(["type": file.channel == .image ? "image" : "document",
                            "source": ["type": "base64", "media_type": file.mediaType, "data": file.data.base64EncodedString()]])
        }
        return CodexEngine.json(["type": "user", "message": ["role": "user", "content": content]])
    }

    /// What this CLI run adds to Kore's brief: its own tools and the vault's conventions.
    private static let rules = """
    You are working inside the user's vault: the current directory, a folder of Markdown files the app picks up live.
    Look notes up with Glob (e.g. "daily/2026-*.md") and Read before you answer; change them with Write and Edit. Never try any other tool.
    """ + "\n" + AgentCLI.vaultRules

    /// The permission fence (claudeCliSettingsJson): every private note, the
    /// index and the history are unreadable; attachments and hidden folders
    /// are read-only. Only the vault's notes may be written.
    static func settings(root: String, privatePaths: [String], mcp: [String] = []) -> String {
        let anchored = "/" + (root.hasSuffix("/") ? String(root.dropLast()) : root)
        let fenced = privatePaths.flatMap(AgentCLI.denyPatterns).map { "\(anchored)/\($0)" } + ["\(anchored)/.kore/**", "\(anchored)/.git/**"]
        let readOnly = ["\(anchored)/assets/**", "\(anchored)/audio-memos/**", "\(anchored)/**/.*/**"]
        let deny = fenced.flatMap { ["Read(\($0))", "Write(\($0))", "Edit(\($0))"] }
            + readOnly.flatMap { ["Write(\($0))", "Edit(\($0))"] }
            + ["Grep", "Bash", "WebSearch", "WebFetch"]
        // A headless run can't ask, so what it may do is allowed by name. An
        // Edit rule covers Write too.
        let allow = ["Edit(\(anchored)/**/*.md)"] + mcp.map { "mcp__\($0)" }
        let permissions = ["allow": allow, "deny": deny]
        let json = try? JSONSerialization.data(withJSONObject: ["permissions": permissions])
        return json.map { String(decoding: $0, as: UTF8.self) } ?? #"{"permissions":{"deny":["Grep","Bash"]}}"#
    }


    /// The CLI's sign-in errors as the Kore app words them (claude-auth.ts).
    static func friendly(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("log in") || lower.contains("login") || lower.contains("authenticat") || lower.contains("api key") {
            return "Claude Code isn't signed in, or its login expired. Sign in from Settings → AI, or run `claude auth login` in Terminal."
        }
        if lower.contains("unknown option") {
            return "This version of Claude Code is too old for Kore. Open Terminal, run `claude update`, and try again."
        }
        return message
    }
}

extension ClaudeCodeEngine {
    /// Whether a tool the CLI asks about may run in an opted-in vault: the
    /// user's own MCP tools, and the run's file tools only on a path inside
    /// `root` (a relative path is read from the vault, as the CLI's cwd). Only
    /// a note outside hidden folders may be written.
    static func permits(_ tool: String, _ input: [String: Any], root: String) -> Bool {
        if tool.hasPrefix("mcp__") { return true }
        guard tools.contains(tool) else { return false }
        let vault = URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL.path
        // The CLI reads `~` as the home folder, and a Glob pattern from its folder.
        func resolve(_ path: String, from base: String) -> String {
            let full = (path as NSString).expandingTildeInPath
            let url = full.hasPrefix("/") ? URL(fileURLWithPath: full) : URL(fileURLWithPath: base).appendingPathComponent(full)
            return url.standardizedFileURL.resolvingSymlinksInPath().path
        }
        let place = resolve((input["file_path"] ?? input["path"]) as? String ?? "", from: vault)
        let targets = [place] + ((input["pattern"] as? String).map { [resolve($0, from: place)] } ?? [])
        guard targets.allSatisfy({ $0 == vault || $0.hasPrefix(vault + "/") }) else { return false }
        guard tool == "Write" || tool == "Edit" else { return true }
        let inside = place.dropFirst(vault.count)
        return inside.lowercased().hasSuffix(".md") && !inside.contains("/.")
    }
}

// MARK: stream-json

/// One run's stream-json lines (createClaudeCliLineParser): top-level text
/// deltas, each tool call as an activity line, each Write or Edit as a note
/// the screens reload once its result lands.
final class ClaudeCodeLines: AgentLineReader {

    let root: String
    /// The vault opted in to the user's own MCP servers (OwnMcp).
    let allowOwnTools: Bool
    /// Write and Edit calls waiting on their result, by id: the chat shows
    /// an edit once it is known to have worked.
    private var writes: [String: ToolActivity] = [:]

    init(root: String, allowOwnTools: Bool) {
        self.root = root.hasSuffix("/") ? root : root + "/"
        self.allowOwnTools = allowOwnTools
    }

    func read(_ line: String, send: (String) -> Void) -> [AgentLine] {
        guard let data = line.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = json["type"] as? String else { return [] }
        let topLevel = json["parent_tool_use_id"] == nil || json["parent_tool_use_id"] is NSNull
        switch type {
        case "control_request":
            send(controlResponse(json))
            return []
        case "stream_event":
            guard topLevel, let event = json["event"] as? [String: Any], event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return [] }
            return [.chat(.text(text))]
        case "result":
            if json["is_error"] as? Bool == true { return [.failed(json["result"] as? String ?? "Claude Code stopped.")] }
            return [.finished]
        case "assistant":
            return blocks(json).flatMap { block -> [AgentLine] in
                guard block["type"] as? String == "tool_use", let id = block["id"] as? String,
                      let name = block["name"] as? String else { return [] }
                let input = block["input"] as? [String: Any] ?? [:]
                var line = activity(tool: name, input: input)
                line.aside = topLevel ? nil : true
                // A helper works beside the model: only the model's own tools
                // are what goes on now.
                let began: [AgentLine] = topLevel ? [.chat(.began(line.tool, notes: line.paths))] : []
                guard line.tool == "edit_note" else { return [.chat(.activity(line))] + began }
                writes[id] = line
                return began
            }
        case "user":
            return blocks(json).flatMap { block -> [AgentLine] in
                guard block["type"] as? String == "tool_result", let id = block["tool_use_id"] as? String else { return [] }
                let ended: [AgentLine] = topLevel ? [.chat(.ended)] : []
                guard var line = writes.removeValue(forKey: id) else { return ended }
                line.failed = block["is_error"] as? Bool == true
                line.changes = change(json["tool_use_result"], to: line.paths.first).map { [$0] }
                return ended + [.chat(.activity(line))] + (line.failed ? [] : line.paths.map { .chat(.wrote($0)) })
            }
        default:
            return []
        }
    }

    /// The CLI asks before a tool it may not use freely (claude-kore.ts). In
    /// an opted-in vault the user's own servers are allowed, and the run's
    /// own file tools only inside the vault; the deny rules in `--settings`
    /// are checked before any question, so private notes stay locked. Any
    /// other request is refused, so the CLI never waits on Kore.
    private func controlResponse(_ json: [String: Any]) -> String {
        let id = json["request_id"] as? String ?? ""
        let request = json["request"] as? [String: Any] ?? [:]
        guard request["subtype"] as? String == "can_use_tool", allowOwnTools else {
            return CodexEngine.json(["type": "control_response", "response": ["subtype": "error", "request_id": id, "error": "Not supported"]])
        }
        let tool = request["tool_name"] as? String ?? ""
        let input = request["input"] as? [String: Any] ?? [:]
        let decision: [String: Any] = ClaudeCodeEngine.permits(tool, input, root: root)
            ? ["behavior": "allow", "updatedInput": input]
            : ["behavior": "deny", "message": "Kore allows this tool only on the notes in this vault."]
        return CodexEngine.json(["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": decision]])
    }

    private func blocks(_ json: [String: Any]) -> [[String: Any]] {
        (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    }

    private func activity(tool: String, input: [String: Any]) -> ToolActivity {
        let path = (input["file_path"] as? String).map(relative)
        let title = path.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? "a note"
        switch tool {
        case "Read":
            return ToolActivity(tool: "read_notes", summary: "Read \(title)", paths: path.map { [$0] } ?? [])
        case "Glob":
            return ToolActivity(tool: "search_notes", summary: "Looked for \(input["pattern"] as? String ?? "notes")")
        case "Write", "Edit":
            return ToolActivity(tool: "edit_note", summary: (tool == "Write" ? "Wrote " : "Edited ") + title, paths: path.map { [$0] } ?? [])
        case "Task", "Agent":
            return ToolActivity(tool: "task", summary: input["description"] as? String ?? "Asked a helper")
        default:
            return ToolActivity(tool: tool, summary: tool)
        }
    }

    /// What a Write or Edit changed, from the CLI's own result, so the chat can
    /// undo it; nil when the result doesn't say it whole.
    private func change(_ result: Any?, to path: String?) -> NoteChange? {
        guard let path, let result = result as? [String: Any] else { return nil }
        let before = result["originalFile"] as? String
        if let content = result["content"] as? String {
            return before != nil || result["type"] as? String == "create" ? NoteChange(path: path, before: before, after: content) : nil
        }
        guard let before, let old = result["oldString"] as? String, let new = result["newString"] as? String,
              let first = before.range(of: old, options: .literal) else { return nil }
        let after = result["replaceAll"] as? Bool == true
            ? before.replacingOccurrences(of: old, with: new, options: .literal)
            : before.replacingCharacters(in: first, with: new)
        return NoteChange(path: path, before: before, after: after)
    }

    private func relative(_ path: String) -> String {
        path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }
}
