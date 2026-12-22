import Foundation
import Observation

/// MCP servers for the chat's agent CLIs (packages/core/src/ai/mcp.ts):
/// external tools Claude Code and Codex may use in a vault run, set up in
/// Settings > Connect Agents. The shape is kept here; the env values (tokens) go
/// to the Keychain under the Kore app's names (`mcp:<id>:<KEY>`) and reach
/// the CLI through its environment, never its command line.
struct McpServer: Codable, Identifiable, Hashable, Sendable {
    enum Transport: Codable, Hashable, Sendable {
        case stdio(command: String, args: [String])
        case http(url: String)
    }

    var id = UUID().uuidString
    /// Slug-safe: it is also the tool prefix (`mcp__<name>__<tool>`).
    var name: String
    var transport: Transport
    var envKeys: [String] = []
    var enabled = true
    /// Kore's own server (PageToolServer): the variable of the run that holds its bearer token.
    var tokenKey: String? = nil

    static func secretName(_ id: String, _ key: String) -> String { "mcp:\(id):\(key)" }

    /// What the user typed, as a server name (the Kore app's toServerName).
    static func slug(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "[^a-z0-9_-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
    }
}

@MainActor
@Observable
final class McpServers {
    static let shared = McpServers()
    private static let key = "kore.mac.mcpServers"

    private(set) var all: [McpServer] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([McpServer].self, from: data) { all = stored }
        Self.snapshot = all
    }

    func add(_ server: McpServer, secrets: [String: String]) {
        for (key, value) in secrets { Keychain.setString(value, McpServer.secretName(server.id, key)) }
        all.append(server)
        save()
    }

    /// Servers set up in the Kore app (the one-time import), ids kept so
    /// their Keychain env values still match; a known id or name is left out.
    @discardableResult
    func adopt(_ servers: [McpServer]) -> Int {
        let new = servers.filter { server in !all.contains { $0.id == server.id || $0.name == server.name } }
        guard !new.isEmpty else { return 0 }
        all += new
        save()
        return new.count
    }

    func setEnabled(_ id: String, _ on: Bool) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].enabled = on
        save()
    }

    func remove(_ id: String) {
        if let server = all.first(where: { $0.id == id }) {
            for key in server.envKeys { Keychain.setString(nil, McpServer.secretName(id, key)) }
        }
        all.removeAll { $0.id == id }
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Self.key)
        Self.snapshot = all
    }

    /// The list as the engines read it off the main actor.
    nonisolated(unsafe) private static var snapshot: [McpServer] = []

    /// This run's servers: the enabled ones with their env read from the Keychain.
    nonisolated static func resolved() -> (servers: [McpServer], env: [String: String]) {
        let servers = snapshot.filter(\.enabled)
        var env: [String: String] = [:]
        for server in servers {
            for key in server.envKeys { env[key] = Keychain.string(McpServer.secretName(server.id, key)) ?? "" }
        }
        return (servers, env)
    }

    /// Claude Code's `--mcp-config` document.
    nonisolated static func claudeConfig(_ servers: [McpServer]) -> String? {
        guard !servers.isEmpty else { return nil }
        var entries: [String: Any] = [:]
        for server in servers {
            switch server.transport {
            case .stdio(let command, let args): entries[server.name] = ["command": command, "args": args]
            case .http(let url):
                var entry: [String: Any] = ["type": "http", "url": url]
                if let key = server.tokenKey { entry["headers"] = ["Authorization": "Bearer ${\(key)}"] }
                entries[server.name] = entry
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": entries]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Codex's `-c mcp_servers.*` overrides.
    nonisolated static func codexArgs(_ servers: [McpServer]) -> [String] {
        func toml(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        return servers.flatMap { server -> [String] in
            switch server.transport {
            case .http(let url):
                return ["-c", "mcp_servers.\(server.name).url=\(toml(url))"]
                    // A run can't ask, and Codex refuses what it would ask about.
                    + (server.tokenKey.map { ["-c", "mcp_servers.\(server.name).bearer_token_env_var=\(toml($0))",
                                              "-c", "mcp_servers.\(server.name).default_tools_approval_mode=\(toml("approve"))"] } ?? [])
            case .stdio(let command, let args):
                return ["-c", "mcp_servers.\(server.name).command=\(toml(command))",
                        "-c", "mcp_servers.\(server.name).args=[\(args.map(toml).joined(separator: ", "))]"]
            }
        }
    }
}
