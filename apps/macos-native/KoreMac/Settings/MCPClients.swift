import Foundation

/// The coding agents on this Mac that run `kore mcp` themselves (Tauri's
/// `mcp_clients.rs` and `agents-local-apps.tsx`): whether each already has a
/// `kore` server in its own config, and adding it. Claude Code is added with
/// its own `claude mcp add`; Cursor's JSON config is edited in place (a
/// `.kore-backup` copy first); Codex gets the one command to paste.
/// They run the `kore` CLI this app ships (`cliPath`).
enum MCPClients {
    enum Client: String, CaseIterable, Sendable {
        case claudeCode = "Claude Code", cursor = "Cursor", codex = "Codex"

        var config: URL? {
            let home = FileManager.default.homeDirectoryForCurrentUser
            switch self {
            case .claudeCode: return home.appendingPathComponent(".claude.json")
            case .cursor: return home.appendingPathComponent(".cursor/mcp.json")
            case .codex: return nil
            }
        }
    }

    enum Problem: LocalizedError {
        case noKore, notInstalled(String), badConfig(String), failed(String)
        var errorDescription: String? {
            switch self {
            case .noKore: "This build of Kore has no `kore` command for your agents to run."
            case .notInstalled(let app): "\(app) isn't installed on this Mac."
            case .badConfig(let why): "The config file \(why), so Kore left it alone."
            case .failed(let why): why
            }
        }
    }

    /// The `kore` CLI this app ships beside its own executable, built from
    /// master (ci/bundle-cli.sh). Nil only in a build made without it.
    static var cliPath: String? {
        guard let cli = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("kore").path else { return nil }
        return FileManager.default.isExecutableFile(atPath: cli) ? cli : nil
    }

    /// `codex mcp add kore -- <cli> mcp`, shell-quoted.
    static func codexCommand(_ cli: String) -> String { addCommand("codex", cli, readOnly: false) }

    /// `<client> mcp add kore -- <cli> mcp [--read-only]` (agent-skill.ts mcpClientSetup).
    static func addCommand(_ client: String, _ cli: String, readOnly: Bool) -> String {
        ([client, "mcp", "add", "kore", "--", cli] + args(readOnly)).map(quote).joined(separator: " ")
    }

    /// The `mcpServers` config any MCP client pastes; it names no vault, so it
    /// serves the vault Kore opened last and survives moving it.
    static func configJSON(_ cli: String, readOnly: Bool) -> String {
        let config = ["mcpServers": ["kore": ["command": cli, "args": args(readOnly)] as [String: Any]]]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func args(_ readOnly: Bool) -> [String] { ["mcp"] + (readOnly ? ["--read-only"] : []) }

    private static func quote(_ s: String) -> String {
        s.range(of: #"^[A-Za-z0-9_./:=@%+-]+$"#, options: .regularExpression) != nil ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The client's config names a `kore … mcp` server anywhere under an
    /// `mcpServers` object (Claude Code keeps one per project as well).
    static func connected(_ client: Client) -> Bool {
        guard let url = client.config, let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) else { return false }
        return hasKore(json)
    }

    private static func hasKore(_ value: Any) -> Bool {
        if let map = value as? [String: Any] {
            for (key, child) in map {
                if key == "mcpServers", let servers = child as? [String: Any] {
                    for case let server as [String: Any] in servers.values {
                        let command = server["command"] as? String ?? ""
                        let args = server["args"] as? [String] ?? []
                        if ((command as NSString).lastPathComponent as NSString).deletingPathExtension == "kore", args.contains("mcp") { return true }
                    }
                } else if hasKore(child) { return true }
            }
        } else if let items = value as? [Any] {
            return items.contains(where: hasKore)
        }
        return false
    }

    static func connect(_ client: Client) throws {
        guard let cli = cliPath else { throw Problem.noKore }
        switch client {
        case .claudeCode:
            guard let claude = AgentCLI.binary("claude") else { throw Problem.notInstalled("Claude Code") }
            _ = run(claude, ["mcp", "remove", "--scope", "user", "kore"])
            let (ok, err) = run(claude, ["mcp", "add", "--scope", "user", "kore", "--", cli, "mcp"])
            if !ok { throw Problem.failed("claude mcp add failed: \(err)") }
        case .cursor:
            guard let url = client.config else { return }
            guard FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) else { throw Problem.notInstalled("Cursor") }
            try setServer(["command": cli, "args": ["mcp"]], in: url)
        case .codex:
            break
        }
    }

    /// Takes Kore out of the client's own config, as `connect` put it there.
    static func disconnect(_ client: Client) throws {
        switch client {
        case .claudeCode:
            guard let claude = AgentCLI.binary("claude") else { throw Problem.notInstalled("Claude Code") }
            let (ok, err) = run(claude, ["mcp", "remove", "--scope", "user", "kore"])
            if !ok { throw Problem.failed("claude mcp remove failed: \(err)") }
        case .cursor:
            if let url = client.config { try setServer(nil, in: url) }
        case .codex:
            break
        }
        if connected(client) { throw Problem.failed("Kore is still in \(client.rawValue)’s config under another name or project: remove it there.") }
    }

    /// Writes the `kore` server into a JSON config, or takes it out, and
    /// leaves the rest as it is, with a `.kore-backup` copy first.
    static func setServer(_ server: [String: Any]?, in url: URL) throws {
        var config: [String: Any] = [:]
        if let data = try? Data(contentsOf: url), !data.isEmpty {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) else { throw Problem.badConfig("isn't valid JSON") }
            guard let object = parsed as? [String: Any] else { throw Problem.badConfig("isn't a JSON object") }
            config = object
            try data.write(to: url.appendingPathExtension("kore-backup"), options: .atomic)
        }
        var servers = config["mcpServers"] as? [String: Any] ?? [:]
        servers["kore"] = server
        config["mcpServers"] = servers
        let out = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try (out + Data("\n".utf8)).write(to: url, options: .atomic)
    }

    private static func run(_ binary: String, _ args: [String]) -> (Bool, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = AgentCLI.searchPath
        process.environment = env
        let err = Pipe()
        process.standardError = err
        process.standardOutput = Pipe()
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (false, error.localizedDescription) }
        process.waitUntilExit()
        let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (process.terminationStatus == 0, text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
