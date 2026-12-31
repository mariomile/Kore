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
    /// ToolSearch keeps the connectors' tools out of the conversation until one
    /// is needed: without it the CLI loads them all before the question.
    static let tools = ["Read", "Glob", "Task", "Write", "Edit", "ToolSearch"]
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
            AIModelOption(id: "opus", label: "Opus 5.6", tier: .smartest, released: "2026-12-21", featured: true, efforts: ChatEffort.allCases),
            AIModelOption(id: "sonnet", label: "Sonnet 5.6", tier: .balanced, released: "2026-12-21", featured: true, efforts: ChatEffort.allCases),
            AIModelOption(id: "haiku", label: "Haiku 5.5", tier: .fastest, featured: true, efforts: ChatEffort.allCases),
            AIModelOption(id: "fable", label: "Fable 5.2", tier: .smartest, efforts: ChatEffort.allCases),
        ],
        retired: ["default"],
        installed: { AgentCLI.binary("claude") != nil },
        make: { system, model, effort in ClaudeCodeEngine(system: system, model: model, effort: effort) }
    )

    static let missing = "Claude Code isn't installed on this Mac. Install it with `npm install -g @anthropic-ai/claude-code` in Terminal, then sign in from Settings → AI."

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        let root = tools.vault.root.standardizedFileURL.path
        let own = OwnMcp.enabled(root)
        // Photos and PDFs ride as content blocks on the stream-json input,
        // which stays open for the CLI's permission questions until the answer ends.
        let input = AgentCLI.input(history, accepts: [.image, .document])
        let privatePaths = AgentCLI.privatePaths(in: tools.vault)
        return AgentCLI.withPageTools(tools) { servers, environment in
            AgentCLI.stream(
                name: "claude",
                missing: Self.missing,
                arguments: arguments(root: root, privatePaths: privatePaths, mcp: servers, own: own),
                root: root,
                environment: environment,
                input: Self.fence + "\n" + Self.userLine(input) + "\n",
                keepStdinOpen: true,
                friendly: Self.friendly,
                reader: ClaudeCodeLines(root: root, privatePaths: privatePaths, allowOwnTools: own, resolve: { tools.resolve($0) })
            )
        }
    }

    // MARK: The run

    func arguments(root: String, privatePaths: [String], mcp: [McpServer], own: Bool) -> [String] {
        var args = [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--max-turns", String(Self.maxTurns),
            "--tools", Self.tools.joined(separator: ","),
            // Whatever mode the user's own Claude Code starts in; `fence`
            // answers for each file.
            "--permission-mode", "default",
            "--append-system-prompt", system + "\n\n" + Self.rules(mcp),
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
    private static func rules(_ servers: [McpServer]) -> String {
        rules + AgentCLI.pageRules(servers)
    }

    private static let rules = """
    You are working inside the user's vault: the current directory, a folder of Markdown files the app picks up live.
    Look notes up with Glob (e.g. "daily/2026-*.md") and Read before you answer; change them with Write and Edit. Never try any other tool, apart from the mcp__ ones you are given or find with ToolSearch.
    """ + "\n" + AgentCLI.vaultRules

    /// Asks the CLI to put every use of a file to Kore first (`permits`). A
    /// refusal here stands over anything the user's own Claude Code settings,
    /// hooks or helpers allow, which deny rules alone don't cover: they can't
    /// say "nothing outside this folder".
    static let fence = CodexEngine.json([
        "type": "control_request", "request_id": "kore-fence",
        "request": ["subtype": "initialize", "hooks": ["PreToolUse": [["matcher": "Read|Glob|Write|Edit", "hookCallbackIds": ["fence"]]]]],
    ])

    /// The rules the CLI holds itself (claudeCliSettingsJson), a second lock
    /// behind `fence`: every private note, the index and the history are
    /// unreadable; attachments and hidden folders are read-only. A private
    /// note's file gets one rule, not three: `permits` lets no file but a note
    /// be written, and these all ride in the launch arguments, which macOS caps.
    static func settings(root: String, privatePaths: [String], mcp: [String] = []) -> String {
        let anchored = "/" + (root.hasSuffix("/") ? String(root.dropLast()) : root)
        func isNote(_ path: String) -> Bool { path.lowercased().hasSuffix(".md") }
        func anchor(_ paths: [String]) -> [String] { paths.flatMap(AgentCLI.denyPatterns).map { "\(anchored)/\($0)" } }
        let fenced = anchor(privatePaths.filter(isNote)) + ["\(anchored)/.kore/**", "\(anchored)/.git/**"]
        let readOnly = ["\(anchored)/assets/**", "\(anchored)/audio-memos/**", "\(anchored)/**/.*/**"]
        let deny = fenced.flatMap { ["Read(\($0))", "Write(\($0))", "Edit(\($0))"] }
            + anchor(privatePaths.filter { !isNote($0) }).map { "Read(\($0))" }
            + readOnly.flatMap { ["Write(\($0))", "Edit(\($0))"] }
            // A page is written by the page tools, which try it first.
            + (mcp.contains(PageToolProtocol.name) ? ["Write", "Edit"].map { "\($0)(\(anchored)/\(PageTools.folder)/**)" } : [])
            + ["Grep", "Bash", "WebSearch", "WebFetch"]
        let permissions = ["allow": mcp.map { "mcp__\($0)" }, "deny": deny]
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
    /// Where `url` is once every link on the way is followed, also for a file
    /// not there yet: a new note in a linked folder lands where the folder is.
    /// Empty for a link that leads nowhere.
    static func realPath(_ url: URL) -> String {
        let files = FileManager.default
        var place = url.standardizedFileURL, missing: [String] = []
        while place.path != "/", (try? files.attributesOfItem(atPath: place.path)) == nil {
            missing.insert(place.lastPathComponent, at: 0)
            place.deleteLastPathComponent()
        }
        place = place.resolvingSymlinksInPath()
        guard (try? files.destinationOfSymbolicLink(atPath: place.path)) == nil else { return "" }
        return missing.reduce(place) { $0.appendingPathComponent($1) }.path
    }

    /// Whether a tool the CLI asks about may run: the user's own MCP tools,
    /// and the run's file tools only on a path inside `root` (a relative path
    /// is read from the vault, as the CLI's cwd) that is no private note. Only
    /// a note outside hidden folders and attachments may be written.
    static func permits(_ tool: String, _ input: [String: Any], root: String, privatePaths: [String]) -> Bool {
        if tool.hasPrefix("mcp__") { return true }
        guard tools.contains(tool) else { return false }
        let vault = realPath(URL(fileURLWithPath: root, isDirectory: true))
        // The CLI reads `~` as the home folder, and a Glob pattern from its folder.
        func resolve(_ path: String, from base: String) -> String {
            let full = (path as NSString).expandingTildeInPath
            let url = full.hasPrefix("/") ? URL(fileURLWithPath: full) : URL(fileURLWithPath: base).appendingPathComponent(full)
            return realPath(url)
        }
        let place = resolve((input["file_path"] ?? input["path"]) as? String ?? "", from: vault)
        let targets = [place] + ((input["pattern"] as? String).map { [resolve($0, from: place)] } ?? [])
        guard targets.allSatisfy({ $0 == vault || $0.hasPrefix(vault + "/") }) else { return false }
        // The disk takes a path in any letter case.
        let inside = place.dropFirst(vault.count + 1).lowercased()
        guard !privatePaths.contains(where: { $0.hasSuffix("/") ? inside.hasPrefix($0.lowercased()) : $0.lowercased() == inside }) else { return false }
        // The list is from the start of the run: the file says how it is now.
        guard !NoteText.isPrivate(at: URL(fileURLWithPath: place)) else { return false }
        guard tool == "Write" || tool == "Edit" else { return true }
        return inside.hasSuffix(".md") && !"/\(inside)".contains("/.") && !inside.hasPrefix("assets/") && !inside.hasPrefix("audio-memos/")
    }
}

// MARK: stream-json

/// One run's stream-json lines (createClaudeCliLineParser): top-level text
/// deltas, each tool call as an activity line, each Write or Edit as a note
/// the screens reload once its result lands.
final class ClaudeCodeLines: AgentLineReader {

    let root: String
    let privatePaths: [String]
    /// The vault opted in to the user's own MCP servers (OwnMcp).
    let allowOwnTools: Bool
    /// Calls waiting for their result, by id: the chat shows a step as done
    /// once it is known to have worked, never a refused one.
    private var waiting: [String: ToolActivity] = [:]
    /// The note a title, an alias or a link names, as the vault's index resolves it.
    private let resolve: (String) -> String?

    init(root: String, privatePaths: [String], allowOwnTools: Bool, resolve: @escaping (String) -> String? = { _ in nil }) {
        self.root = root.hasSuffix("/") ? root : root + "/"
        self.privatePaths = privatePaths
        self.allowOwnTools = allowOwnTools
        self.resolve = resolve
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
            guard topLevel, let event = json["event"] as? [String: Any] else { return [] }
            if event["type"] as? String == "content_block_start", let block = event["content_block"] as? [String: Any],
               let tool = Self.pageTool(block["name"] as? String) { return [.chat(.calling(tool))] }
            guard event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return [] }
            return [.chat(.text(text))]
        case "result":
            if json["is_error"] as? Bool == true { return [.failed(json["result"] as? String ?? "Claude Code stopped.")] }
            return [.finished]
        case "assistant":
            return blocks(json).flatMap { block -> [AgentLine] in
                guard block["type"] as? String == "tool_use", let id = block["id"] as? String,
                      let name = block["name"] as? String, name != "ToolSearch", Self.pageTool(name) == nil else { return [] }
                let input = block["input"] as? [String: Any] ?? [:]
                var line = activity(tool: name, input: input)
                line.aside = topLevel ? nil : true
                // A helper works beside the model: only the model's own tools
                // are what goes on now.
                let began: [AgentLine] = topLevel ? [.chat(.began(line.tool, notes: line.paths))] : []
                // A helper's own line stands over the steps it takes.
                guard line.tool != "task" else { return [.chat(.activity(line))] + began }
                waiting[id] = line
                return began
            }
        case "user":
            return blocks(json).flatMap { block -> [AgentLine] in
                guard block["type"] as? String == "tool_result", let id = block["tool_use_id"] as? String else { return [] }
                let ended: [AgentLine] = topLevel ? [.chat(.ended)] : []
                guard var line = waiting.removeValue(forKey: id) else { return ended }
                line.failed = block["is_error"] as? Bool == true
                guard line.tool == "edit_note", !line.failed else { return ended + [.chat(.activity(line))] }
                line.changes = change(json["tool_use_result"], to: line.paths.first).map { [$0] }
                return ended + [.chat(.activity(line))] + line.paths.map { .chat(.wrote($0)) }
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

    /// The CLI asks before each use of a file (`fence`) and, in an opted-in
    /// vault, before a tool it may not use freely (claude-kore.ts), such as
    /// the user's own servers'. Any other request is refused, so the CLI never
    /// waits on Kore.
    private func controlResponse(_ json: [String: Any]) -> String {
        let id = json["request_id"] as? String ?? ""
        let request = json["request"] as? [String: Any] ?? [:]
        let refusal = "Kore lets you read this vault and write its notes, never a private one or a file elsewhere."
        func permits(_ tool: Any?, _ input: [String: Any]) -> Bool {
            ClaudeCodeEngine.permits(tool as? String ?? "", input, root: root, privatePaths: privatePaths)
        }
        let answer: [String: Any]
        switch request["subtype"] as? String {
        case "hook_callback":
            let call = request["input"] as? [String: Any] ?? [:]
            let allowed = permits(call["tool_name"], call["tool_input"] as? [String: Any] ?? [:])
            answer = ["hookSpecificOutput": [
                "hookEventName": "PreToolUse", "permissionDecision": allowed ? "allow" : "deny",
                "permissionDecisionReason": allowed ? "" : refusal,
            ]]
        case "can_use_tool" where allowOwnTools:
            let input = request["input"] as? [String: Any] ?? [:]
            answer = permits(request["tool_name"], input) ? ["behavior": "allow", "updatedInput": input] : ["behavior": "deny", "message": refusal]
        default:
            return CodexEngine.json(["type": "control_response", "response": ["subtype": "error", "request_id": id, "error": "Not supported"]])
        }
        return CodexEngine.json(["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": answer]])
    }

    private func blocks(_ json: [String: Any]) -> [[String: Any]] {
        (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    }

    private func activity(tool: String, input: [String: Any]) -> ToolActivity {
        if let step = KoreTools.step(tool, input: input, find: note) { return step }
        let path = (input["file_path"] as? String).map(relative)
        let title = path.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? "a note"
        switch tool {
        case "Read":
            return ToolActivity(tool: "read_notes", summary: "Read \(title)", paths: path.map { [$0] } ?? [])
        case "Glob", "Grep":
            return ToolActivity(tool: "search_notes", summary: "Looked for \(input["pattern"] as? String ?? "notes")")
        case "Write", "Edit":
            return ToolActivity(tool: "edit_note", summary: (tool == "Write" ? "Wrote " : "Edited ") + title, paths: path.map { [$0] } ?? [])
        case "Task", "Agent":
            return ToolActivity(tool: "task", summary: input["description"] as? String ?? "Asked a helper")
        default:
            return ToolActivity(tool: tool, summary: ToolActivity.used(tool))
        }
    }

    /// The vault's note a Kore tool names: a path, else a title, an alias or
    /// a day, as the vault's index resolves it.
    private func note(_ named: String) -> String? {
        let path = named.hasSuffix(".md") ? named : named + ".md"
        guard !path.hasPrefix("/"), !path.contains("..") else { return nil }
        return [path, "daily/" + path].first { FileManager.default.fileExists(atPath: root + $0) } ?? resolve(named)
    }

    /// What a Write or Edit changed, so the chat can undo it: the text before
    /// from the CLI's result, the text after from the file itself, which the
    /// CLI may write a little differently than it says. Nil when it can't tell.
    private func change(_ result: Any?, to path: String?) -> NoteChange? {
        guard let path, let result = result as? [String: Any],
              let after = try? String(contentsOfFile: root + path, encoding: .utf8) else { return nil }
        guard let before = result["originalFile"] as? String else {
            return result["type"] as? String == "create" ? NoteChange(path: path, before: nil, after: after) : nil
        }
        // The CLI reads every line end as "\n" and writes the file's own back.
        let windows = after.contains("\r\n") && !before.contains("\r\n")
        return NoteChange(path: path, before: windows ? before.replacingOccurrences(of: "\n", with: "\r\n") : before, after: after)
    }

    /// A path in the vault from its root; the CLI may name the folder a link
    /// to the vault leads to.
    private func relative(_ path: String) -> String {
        let real = ClaudeCodeEngine.realPath(URL(fileURLWithPath: root, isDirectory: true)) + "/"
        return [root, real].first(where: path.hasPrefix).map { String(path.dropFirst($0.count)) } ?? path
    }
}
