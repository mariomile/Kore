import Foundation

/// Chat through the Codex CLI installed on this Mac, billed to the user's
/// ChatGPT plan: the Kore Mac app's "codex-cli" provider
/// (packages/core/src/ai/codex-cli.ts and codex-app-server.ts). The run is
/// `codex app-server` (JSON-RPC over stdio) in the vault folder, under a
/// permission profile whose base reads nothing: the vault is granted, and
/// every `private: true` note, `.kore/` and `.git/` carry deny entries the
/// sandbox enforces fail-closed. The user's own ~/.codex setup stays out
/// unless the vault opted in (OwnMcp): the run gets an app-managed
/// CODEX_HOME holding only their sign-in.
struct CodexEngine: ChatEngine {
    let system: String
    let model: String
    let effort: ChatEffort?

    static let id = "codex-cli"
    static let profile = "kore_chat"

    /// Registered at launch: Codex joins the model picker (provider-catalog.ts).
    static let host = HostEngine(
        id: id,
        name: "Codex",
        logo: "Logo-openai",
        maker: "ChatGPT",
        via: "your ChatGPT plan",
        // The API catalog without GPT-5.6, which Codex dropped for ChatGPT
        // plans on 2026-12-02.
        models: AICatalog.openAIModels.filter { !$0.id.hasPrefix("gpt-5.6-") },
        retired: ["default", "gpt-5.6-sol"],
        installed: { AgentCLI.binary("codex") != nil },
        make: { system, model, effort in CodexEngine(system: system, model: model, effort: effort) }
    )

    static let missing = "Codex isn't installed on this Mac. Install it with `npm install -g @openai/codex` in Terminal, then sign in from Settings → AI."

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        let root = tools.vault.root.standardizedFileURL.path
        // Photos ride as image items; PDFs and text files are inlined as text.
        let input = AgentCLI.input(history, accepts: [.image])
        // A vault that opted in (OwnMcp) runs on the user's own ~/.codex and
        // its MCP servers; otherwise an app-managed home with their sign-in only.
        let home = OwnMcp.enabled(root) ? nil : Self.isolatedHome()
        return AgentCLI.withPageTools(tools) { servers, environment in
            let prompt = "<instructions>\n\(system)\n\n\(Self.rules)\(AgentCLI.pageRules(servers))\n</instructions>\n\n\(input.text)"
            return AgentCLI.stream(
                name: "codex",
                missing: Self.missing,
                arguments: Self.arguments(root: root, privatePaths: AgentCLI.privatePaths(in: tools.vault), hasPageTools: servers.contains { $0.name == PageToolProtocol.name }) + McpServers.codexArgs(servers),
                root: root,
                environment: environment.merging(home.map { ["CODEX_HOME": $0] } ?? [:]) { $1 },
                input: Self.handshake(root: root, model: model) + "\n",
                keepStdinOpen: true,
                friendly: Self.friendly,
                reader: AppServerReader(root: root, input: Self.turnInput(prompt, images: input.attachments), effort: effort)
            )
        }
    }

    private static let rules = """
    You are working inside the user's vault: the working directory, a folder of Markdown files the app picks up live.
    When a question could be answered by the notes, list and read the Markdown files before answering. Do not narrate your reads.
    """ + "\n" + AgentCLI.vaultRules

    // MARK: The run

    static func arguments(root: String, privatePaths: [String], hasPageTools: Bool = false) -> [String] {
        [
            "app-server",
            // Plugins would import MCP servers and hooks from other agent installs.
            "--disable", "plugins",
            "-c", #"approval_policy="never""#,
            "-c", "default_permissions=\"\(profile)\"",
            "-c", "permissions.\(profile).filesystem=\(filesystem(root: root, privatePaths: privatePaths, hasPageTools: hasPageTools))",
        ]
            // Codex takes the vault's AGENTS.md into every run by itself: not a private one.
            + (AgentRules.areHidden(by: privatePaths) ? ["-c", "project_doc_max_bytes=0"] : [])
    }

    /// codexCliFilesystemToml with edits on: the vault writable, attachments
    /// read-only (pages too, when the page tools write them), private notes,
    /// the index and the history denied. Each deny
    /// is both an exact path and a glob (Codex honours one or the other
    /// depending on how the command runs).
    static func filesystem(root: String, privatePaths: [String], hasPageTools: Bool = false) -> String {
        let root = root.hasSuffix("/") ? String(root.dropLast()) : root
        let globRoot = globLiteral(root)
        var access = [(path: ":minimal", rule: "read")]
        // A key written twice is not TOML, and Codex then refuses every
        // question: a later rule takes the place of an earlier one.
        func set(_ rule: String, _ paths: String...) {
            access.removeAll { paths.contains($0.path) }
            access += paths.map { ($0, rule) }
        }
        set("write", "\(globRoot)/**")
        set("read", "\(globRoot)/assets/**")
        set("read", "\(globRoot)/audio-memos/**")
        if hasPageTools { set("read", "\(globRoot)/\(PageTools.folder)/**") }
        set("deny", "\(root)/.kore", "\(globRoot)/.kore/**")
        set("deny", "\(root)/.git", "\(globRoot)/.git/**")
        for path in privatePaths {
            if path.hasSuffix("/") {
                set("deny", "\(root)/\(path.dropLast())", "\(globRoot)/\(globLiteral(path))**")
            } else {
                // A trailing * over-denies same-prefix siblings: the safe direction.
                set("deny", "\(root)/\(path)", "\(globRoot)/\(globLiteral(path))*")
            }
        }
        return "{ \(access.map { "\(toml($0.path)) = \"\($0.rule)\"" }.joined(separator: ", ")) }"
    }

    static func toml(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// A literal path inside a glob: `idea [draft].md` must not become a character class.
    static func globLiteral(_ value: String) -> String {
        var out = ""
        for char in value {
            switch char {
            case "[", "*", "?": out += "[\(char)]"
            case "]": out += "[]]"
            default: out.append(char)
            }
        }
        return out
    }

    /// `initialize`, `initialized` and `thread/start`; `turn/start` waits for the thread id.
    static func handshake(root: String, model: String) -> String {
        let thread: [String: Any] = ["cwd": root, "approvalPolicy": "never", "ephemeral": true, "model": model]
        return [
            ["method": "initialize", "id": 1,
             "params": ["clientInfo": ["name": "kore", "title": "Kore", "version": "1.0.0"]]],
            ["method": "initialized", "params": [String: Any]()],
            ["method": "thread/start", "id": 2, "params": thread],
        ].map(json).joined(separator: "\n")
    }

    /// `turn/start`: the prompt with its photos, and the effort for this turn.
    static func turn(thread: String, input: [[String: Any]], effort: ChatEffort?) -> String {
        var params: [String: Any] = ["threadId": thread, "input": input]
        params["effort"] = effort?.rawValue
        return json(["method": "turn/start", "id": 3, "params": params])
    }

    static func json(_ object: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// `turn/start`'s input: the prompt, then each photo after its label.
    static func turnInput(_ prompt: String, images: [AgentCLI.Attachment]) -> [[String: Any]] {
        [["type": "text", "text": prompt]] + images.flatMap { image -> [[String: Any]] in
            [["type": "text", "text": "[\(image.label)]"],
             ["type": "image", "url": "data:\(image.mediaType);base64,\(image.data.base64EncodedString())"]]
        }
    }

    /// The app-managed CODEX_HOME: only a copy of the user's auth.json,
    /// refreshed each run and dropped when they have signed out.
    static func isolatedHome() -> String? {
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let home = support.appendingPathComponent("app.kore.native.mac/codex-home", isDirectory: true)
        guard (try? fm.createDirectory(at: home, withIntermediateDirectories: true)) != nil else { return nil }
        let userHome = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let source = userHome.appendingPathComponent("auth.json")
        let target = home.appendingPathComponent("auth.json")
        try? fm.removeItem(at: target)
        if fm.fileExists(atPath: source.path) { try? fm.copyItem(at: source, to: target) }
        return home.path
    }

    static func friendly(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("login") || lower.contains("log in") || lower.contains("sign in") || lower.contains("401")
            || lower.contains("unauthorized") || lower.contains("auth") {
            return "Codex isn't signed in. Sign in with ChatGPT from Settings → AI, or run `codex login` in Terminal."
        }
        return message
    }
}

// MARK: app-server JSON-RPC

/// One app-server session (streamCodexAppServerTurn + parseCodexCliLine):
/// `turn/start` once the thread exists, the server's own requests refused so
/// it never waits, agent text as deltas, file changes as notes to reload.
final class AppServerReader: AgentLineReader {
    let root: String
    let input: [[String: Any]]
    let effort: ChatEffort?
    private var startedTurn = false
    private var sawDelta = false
    /// A whole message was said before: the next one starts a paragraph.
    private var spoke = false

    init(root: String, input: [[String: Any]], effort: ChatEffort?) {
        self.root = root.hasSuffix("/") ? root : root + "/"
        self.input = input
        self.effort = effort
    }

    func read(_ line: String, send: (String) -> Void) -> [AgentLine] {
        guard let data = line.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        let method = json["method"] as? String
        let params = json["params"] as? [String: Any]
        let id = json["id"]

        // A request from the server (method + id): refuse it.
        if method != nil, let id, id is String || id is NSNumber {
            send(CodexEngine.json(["id": id, "error": ["code": -32601, "message": "Not supported"]]))
            return []
        }
        if let error = json["error"] as? [String: Any], id != nil {
            return [.failed(error["message"] as? String ?? "Codex stopped.")]
        }
        if !startedTurn, let thread = threadID(json) {
            startedTurn = true
            send(CodexEngine.turn(thread: thread, input: input, effort: effort))
            return []
        }
        switch method {
        case "item/agentMessage/delta":
            guard let delta = params?["delta"] as? String, !delta.isEmpty else { return [] }
            defer { sawDelta = true }
            return [.chat(.text(sawDelta || !spoke ? delta : "\n\n" + delta))]
        case "item/started":
            guard let item = params?["item"] as? [String: Any], let activity = activity(item) else { return [] }
            let began = AgentLine.chat(.began(activity.tool, notes: activity.paths))
            // An edit shows once it is known to have worked.
            return item["type"] as? String == "fileChange" ? [began] : [.chat(.activity(activity)), began]
        case "item/completed":
            guard let item = params?["item"] as? [String: Any] else { return [] }
            switch item["type"] as? String {
            case "agentMessage":
                defer { sawDelta = false; spoke = true }
                guard !sawDelta, let text = item["text"] as? String, !text.isEmpty else { return [.chat(.checkpoint(nil))] }
                return [.chat(.text(spoke ? "\n\n" + text : text)), .chat(.checkpoint(nil))]
            case "fileChange":
                guard var edit = activity(item) else { return [.chat(.ended)] }
                edit.failed = ["failed", "declined"].contains(item["status"] as? String)
                return [.chat(.ended), .chat(.activity(edit))] + (edit.failed ? [] : edit.paths.map { .chat(.wrote($0)) })
            case "commandExecution":
                return [.chat(.ended)]
            default:
                return []
            }
        case "turn/completed":
            let turn = params?["turn"] as? [String: Any]
            switch turn?["status"] as? String {
            case "completed", "interrupted": return [.finished]
            case "failed": return [.failed((turn?["error"] as? [String: Any])?["message"] as? String ?? "Codex turn failed.")]
            default: return []
            }
        case "error":
            // Codex lost its connection and asks again by itself: the message
            // it was saying starts over.
            if params?["willRetry"] as? Bool == true {
                sawDelta = false
                return [.chat(.again)]
            }
            let error = params?["error"] as? [String: Any]
            if let message = error?["message"] as? String ?? params?["message"] as? String { return [.failed(message)] }
            return []
        default:
            return []
        }
    }

    private func threadID(_ json: [String: Any]) -> String? {
        let container = (json["id"] as? Int) == 2 ? json["result"] as? [String: Any]
            : json["method"] as? String == "thread/started" ? json["params"] as? [String: Any] : nil
        return (container?["thread"] as? [String: Any])?["id"] as? String
    }

    private func activity(_ item: [String: Any]) -> ToolActivity? {
        switch item["type"] as? String {
        case "commandExecution":
            return ToolActivity(tool: "search_notes", summary: "Looked through notes")
        case "fileChange":
            let paths = changedPaths(item)
            let title = paths.first.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? "a note"
            return ToolActivity(tool: "edit_note", summary: "Edited \(title)", paths: paths)
        default:
            return nil
        }
    }

    private func changedPaths(_ item: [String: Any]) -> [String] {
        (item["changes"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }.map {
            $0.hasPrefix(root) ? String($0.dropFirst(root.count)) : $0
        }
    }
}
