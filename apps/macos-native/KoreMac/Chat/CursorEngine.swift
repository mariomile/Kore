import Foundation

/// Chat through the Cursor CLI installed on this Mac, billed to the user's
/// Cursor plan: the Kore Mac app's "cursor-cli" provider
/// (packages/core/src/ai/cursor-cli.ts). Read-only by design: Cursor reads
/// notes with its own tools in the vault, under three fences that each hold
/// on their own: `.cursor/cli.json` written into the vault before the run
/// (reads allowed; every `private: true` note, `.kore/` and `.git/` denied;
/// writes, deletes, the shell, the web, Grep and MCP denied outright),
/// `--mode ask`, and no `--force`, which headless writes would need.
struct CursorEngine: ChatEngine {
    let system: String
    let model: String

    static let id = "cursor-cli"

    /// Registered at launch: Cursor joins the model picker, never automations.
    static let host = HostEngine(
        id: id,
        name: "Cursor",
        logo: "MarkCursor",
        via: "your Cursor plan · read-only",
        // Cursor's own router: which models a plan has is Cursor's to say.
        models: [AIModelOption(id: "auto", label: "Auto", featured: true)],
        retired: ["default"],
        canEdit: false,
        installed: { installed },
        make: { system, model, _ in CursorEngine(system: system, model: model) }
    )

    static let missing = "The Cursor CLI isn't installed on this Mac. Get it at cursor.com/cli, then sign in once in Terminal with `cursor-agent login`."
    static let rulesHidden = "Your rules for agents are private, and Cursor reads them on its own. Pick another model, or make AGENTS.md and CLAUDE.md not private."
    /// Cursor's stream teardown, leaked as text after the answer (known upstream).
    static let dropped = "The Cursor CLI stream dropped. Send the message again."

    static var installed: Bool { AgentCLI.binary("cursor-agent") != nil }

    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error> {
        let root = tools.vault.root.standardizedFileURL.path
        let input = AgentCLI.input(history, accepts: [])
        let privatePaths = AgentCLI.privatePaths(in: tools.vault)
        // Nothing turns Cursor's own reading of the rules off.
        guard !AgentRules.areHidden(by: privatePaths) else {
            return AsyncThrowingStream { $0.finish(throwing: AgentCLI.Failure(message: Self.rulesHidden)) }
        }
        do {
            try Self.writePermissions(root: root, privatePaths: privatePaths)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: AgentCLI.Failure(message: "Couldn’t prepare the Cursor CLI’s permissions in this vault.")) }
        }
        let prompt = "<instructions>\n\(system)\n\n\(Self.rules)\n</instructions>\n\n\(input.text)"
        return AgentCLI.stream(
            name: "cursor-agent",
            missing: Self.missing,
            arguments: Self.arguments(root: root, model: model, prompt: prompt),
            root: root,
            // The prompt rides argv; stdin closes empty so the CLI never waits on it.
            input: "",
            friendly: Self.friendly,
            reader: LineParser()
        )
    }

    private static let rules = """
    You are answering inside the user's vault: the working directory, a folder of Markdown files. You can read notes but never change them.
    When a question could be answered by the notes, list and read the Markdown files before answering (read-only: never modify anything). Do not narrate your reads.
    """ + "\n" + AgentCLI.vaultRules

    // MARK: The run

    /// cursorCliArgs: Cursor's read-only posture, workspace trust answered
    /// for the headless run, the prompt as the trailing argument.
    static func arguments(root: String, model: String, prompt: String) -> [String] {
        ["-p", "--output-format", "stream-json", "--mode", "ask", "--trust", "--workspace", root]
            + ["--model", model]
            + [prompt]
    }

    /// cursorCliPermissionsJson: deny wins over allow, paths are relative to
    /// the vault, and a denied path stays unreadable fail-closed.
    static func permissions(privatePaths: [String]) -> String {
        let deny = ["Shell(*)", "WebFetch(*)", "Write(**)", "Delete(**)", "Grep(**)", "Mcp(:)", "Read(.kore/**)", "Read(.git/**)"]
            + privatePaths.flatMap(AgentCLI.denyPatterns).map { "Read(\($0))" }
        let json = try? JSONSerialization.data(withJSONObject: ["permissions": ["allow": ["Read(**)", "Ls(**)"], "deny": deny]],
                                               options: [.withoutEscapingSlashes, .sortedKeys])
        return json.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Writes `.cursor/cli.json` in the vault before each run (the project
    /// config wins over the user's global one).
    static func writePermissions(root: String, privatePaths: [String]) throws {
        let folder = URL(fileURLWithPath: root).appendingPathComponent(".cursor", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let contents = permissions(privatePaths: privatePaths)
        guard !contents.isEmpty else { throw AgentCLI.Failure(message: "permissions") }
        try Data(contents.utf8).write(to: folder.appendingPathComponent("cli.json"), options: .atomic)
    }

    static func friendly(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("writableiterable is closed") { return dropped }
        if lower.contains("login") || lower.contains("log in") || lower.contains("authenticat") || lower.contains("not signed") {
            return "The Cursor CLI isn't signed in. Open Terminal, run `cursor-agent login`, and sign in once."
        }
        return message
    }

    static func isTransient(_ text: String) -> Bool { text.range(of: "WritableIterable is closed", options: .caseInsensitive) != nil }

    /// Cursor's text with its leaked stream teardown lines cut off the end.
    static func stripTransient(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let last = lines.last, isTransient(last) {
            lines.removeLast()
            while lines.last == "" { lines.removeLast() }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: stream-json

/// parseCursorCliLine: assistant messages arrive whole per turn segment and
/// are often repeated; a repeat or a prefix of the last one is dropped, a
/// longer one adds only what is new. `result` ends the run.
private final class LineParser: AgentLineReader {
    private var lastText = ""

    func read(_ line: String, send: (String) -> Void) -> [AgentLine] {
        guard let data = line.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = json["type"] as? String else { return [] }
        switch type {
        case "assistant":
            let blocks = (json["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            let text = CursorEngine.stripTransient(blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined())
            guard !text.isEmpty, text != lastText, !lastText.hasPrefix(text) else { return [] }
            if !lastText.isEmpty, text.hasPrefix(lastText) {
                let delta = String(text.dropFirst(lastText.count))
                lastText = text
                return [.chat(.text(delta))]
            }
            // A new segment after a tool call: a paragraph apart from the last.
            let lead = lastText.isEmpty ? "" : "\n\n"
            lastText = text
            return [.chat(.text(lead + text))]
        case "result":
            let said = json["result"] as? String ?? ""
            guard json["is_error"] as? Bool == true else { return [.finished] }
            if CursorEngine.isTransient(said) { return lastText.isEmpty ? [.failed(CursorEngine.dropped)] : [.finished] }
            return [.failed(said.isEmpty ? "The Cursor CLI stopped." : said)]
        default:
            return []
        }
    }
}
