import Foundation

/// Points what the agents on this Mac already run at this app's own `kore`.
/// Their MCP configs and Kore's skills were set up by the Kore app (Tauri),
/// so they name `Kore.app/Contents/MacOS/kore`, which stopped moving with
/// the Kore app's last release; this app ships the CLI built from master.
/// On each vault open:
/// - every `kore` server whose command is another app bundle's `kore` gets
///   this bundle's, its arguments untouched (Claude Code, Claude Desktop,
///   Cursor, Codex);
/// - the skills Kore manages that point elsewhere are rewritten (a file the
///   user edited or Kore did not write stays, `AgentSkills`).
/// Only a copy installed in an Applications folder does: one run from the disk
/// image, from Downloads (macOS runs it from a temporary path) or from a build
/// folder would leave the agents a command that is soon gone.
enum AgentLinks {
    /// The configs that can name a `kore` server, JSON or Codex's TOML.
    static var configs: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".claude.json"),
            home.appendingPathComponent(".cursor/mcp.json"),
            home.appendingPathComponent(".codex/config.toml"),
            home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json"),
        ]
    }

    static func refresh(vault: URL) {
        guard let cli = MCPClients.cliPath, isInstalled(cli) else { return }
        Task.detached(priority: .utility) {
            for url in configs { repoint(url, to: cli) }
            let skills = AgentSkills.skills(vault: vault, cli: cli).filter { $0.state == .stale }
            try? AgentSkills.install(skills)
        }
    }

    /// `path` is inside an app in `/Applications` or the user's own.
    static func isInstalled(_ path: String) -> Bool {
        let own = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        return ["/Applications/", own + "/"].contains { path.hasPrefix($0) }
    }

    /// `"command": "…/X.app/Contents/MacOS/kore"` in JSON, `command = "…"` in TOML.
    private static let command = try! NSRegularExpression(
        pattern: #"((?:"command"\s*:|\bcommand\s*=)\s*")([^"\n]*/[^"/\n]+\.app/Contents/MacOS/kore)(")"#)

    /// `text` with every other app bundle's `kore` command replaced by `cli`;
    /// nil when there is none, so the file is left as it is.
    static func repointed(_ text: String, to cli: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        let stale = command.matches(in: text, range: range).contains { match in
            Range(match.range(at: 2), in: text).map { text[$0] != cli } ?? false
        }
        guard stale else { return nil }
        let template = NSRegularExpression.escapedTemplate(for: cli)
        return command.stringByReplacingMatches(in: text, range: range, withTemplate: "$1\(template)$3")
    }

    /// Rewrites one config in place, a `.kore-backup` copy first (as Add does).
    private static func repoint(_ url: URL, to cli: String) {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8),
              let next = repointed(text, to: cli) else { return }
        // An atomic write makes a new file: keep the old one's permissions
        // (Claude Code keeps its config, and so its copy, readable by the user only).
        let permissions = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions]
        do {
            for (target, bytes) in [(url.appendingPathExtension("kore-backup"), data), (url, Data(next.utf8))] {
                try bytes.write(to: target, options: .atomic)
                if let permissions {
                    try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
                }
            }
        } catch {
            NSLog("Kore: could not point \(url.path) at this app's kore: \(error.localizedDescription)")
        }
    }
}
