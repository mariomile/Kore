import Foundation

/// One app of Settings, Connect Agents: its name, where it runs, its brand
/// mark, what gets Kore into it, and how to tell its grant apart. Shared by
/// the iPhone's AgentsPage and the Mac's settings; model only, no UI.
struct AgentDestination: Identifiable, Sendable {
    /// What gets Kore into an app: one button, then what is left to do there.
    struct Setup: Sendable {
        let button: String
        /// What the button copies first.
        var copies: String?
        /// The page it opens after.
        var opens: String?
        let steps: [String]
    }

    let name: String
    let detail: String
    /// A brand mark; nil wears the generic plug.
    let mark: String?
    /// The sites it signs in from, and the name pattern of a coding agent,
    /// which signs in from the computer it runs on.
    var hosts: [String] = []
    var matches: String?
    /// Built from the Kore link; nil for an app Kore doesn't know, which
    /// takes the link and the key as they are.
    var setup: (@Sendable (_ link: String) -> Setup)?
    var id: String { name }

    /// The one app that also takes Kore as a file: the Mac makes it (ChatGPTPlugin).
    static let chatGPT = "ChatGPT"
    static let chatGPTPlugins = "https://chatgpt.com/plugins"

    static let cloud = [
        AgentDestination(name: "Claude", detail: "Web, desktop and iPhone", mark: "MarkClaude", hosts: ["claude.ai", "claude.com"], matches: "claude") { link in
            Setup(button: "Add to Claude", opens: claudeInstallURL(link),
                  steps: ["Claude opens with Kore filled in. Press Add, then Connect.", tapTheNumber])
        },
        AgentDestination(name: chatGPT, detail: "Web and app", mark: "MarkOpenAI", hosts: ["chatgpt.com", "openai.com"], matches: "chatgpt|openai") { link in
            Setup(button: "Copy link and open ChatGPT", copies: link, opens: chatGPTPlugins,
                  steps: ["In Plugins, press Add, then Add custom MCP server, and paste.", "Press Connect, then tap the number in Kore."])
        },
        AgentDestination(name: "Grok", detail: "Web and app", mark: "MarkGrok", hosts: ["grok.com", "x.ai"], matches: "grok|xai") { link in
            Setup(button: "Copy link and open Grok", copies: link, opens: "https://grok.com/connectors",
                  steps: ["Choose New Connector, then Custom, and paste.", tapTheNumber])
        },
        AgentDestination(name: "Instinct", detail: "WhatsApp and iMessage", mark: "MarkInstinct", hosts: ["instinct.com", "instinct.co"], matches: "instinct") { link in
            Setup(button: "Copy message",
                  copies: "Add this remote MCP server and call it Kore: \(link). It uses streamable HTTP with OAuth sign-in.",
                  steps: ["Send the message to Instinct and open the link it answers with.", tapTheNumber])
        },
    ]

    /// The coding agents, in Tauri's order. On the Mac they start `kore mcp`
    /// themselves; set up from the iPhone they reach Kore Cloud by its link
    /// (`remoteCodingAgentSetup`, core cloud/agent-setup.ts).
    static let mac = [
        AgentDestination(name: "Claude Code", detail: "On your Mac", mark: "MarkClaude", matches: "claude code|claude-code") { link in
            Setup(button: "Copy command", copies: "claude mcp add --transport http kore \(link)",
                  steps: ["On your computer, run it in Terminal.", "In Claude Code, type /mcp, choose kore and sign in.", tapTheNumber])
        },
        AgentDestination(name: "Cursor", detail: "On your Mac", mark: "MarkCursor",
                         hosts: ["cursor.com", "cursor.sh", "anysphere.cursor-mcp", "anysphere.cursor-retrieval"], matches: "cursor") { link in
            Setup(button: "Copy JSON", copies: "{\n  \"mcpServers\": {\n    \"kore\": {\n      \"url\": \"\(link)\"\n    }\n  }\n}",
                  steps: ["In Cursor, open Settings, then MCP, add a new server and paste it.", tapTheNumber])
        },
        AgentDestination(name: "Codex", detail: "On your Mac", mark: "MarkOpenAI", matches: "codex") { link in
            Setup(button: "Copy command", copies: "codex mcp add kore --url \(link) && codex mcp login kore",
                  steps: ["On your computer, run it in Terminal. It opens the sign-in.", tapTheNumber])
        },
    ]

    static let known = cloud + mac

    static let anyOther = AgentDestination(name: "Any other app", detail: "Anything that supports MCP", mark: nil)

    private static let tapTheNumber = "Tap the number in Kore."

    /// Claude's Add custom connector dialog with Kore filled in (`claudeConnectorInstallUrl`).
    private static func claudeInstallURL(_ link: String) -> String {
        var c = URLComponents(string: "https://claude.ai/customize/connectors")!
        c.queryItems = [.init(name: "modal", value: "add-custom-connector"), .init(name: "connectorName", value: "Kore"), .init(name: "connectorUrl", value: link)]
        return c.url!.absoluteString
    }

    /// The app that signs in from `host`. A name is whatever the app calls
    /// itself, so an app known only by name wears no logo.
    static func signingIn(from host: String) -> AgentDestination? {
        known.first { $0.hosts.contains { host == $0 || host.hasSuffix(".\($0)") } }
    }

    /// The app behind a grant: by its site; a coding agent, which signs in
    /// from its own computer, by its name; a grant from before Kore Cloud kept
    /// the site, by its name too.
    static func behind(_ grant: CloudAgent) -> AgentDestination? {
        guard let host = grant.host else { return (mac + cloud).first { $0.isNamed(grant.name) } }
        if ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) { return mac.first { $0.isNamed(grant.name) } }
        return signingIn(from: host)
    }

    private func isNamed(_ name: String) -> Bool {
        matches.map { name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } ?? false
    }
}

/// An app that Kore Cloud let in: one row, however many times it signed in.
struct ConnectedAgent: Identifiable, Sendable {
    let id: String
    let name: String
    let mark: String?
    let grants: [CloudAgent]

    /// What it may do; nil on a Kore Cloud that doesn't say.
    var access: AgentAccess? {
        let given = grants.compactMap(\.access)
        return given.contains(.write) ? .write : given.first
    }

    /// What it may do, in its row.
    var summary: String {
        switch access {
        case .write: "Reads and edits"
        case .read: "Reads only"
        case nil: "Connected through Kore Cloud"
        }
    }

    /// The sites it signed in from.
    var hosts: [String] { Array(Set(grants.compactMap(\.host))).sorted() }

    /// Known apps in the page's order, one row each, then the unknown ones,
    /// a row per sign-in: nothing says two of them are the same app.
    static func rows(_ grants: [CloudAgent]) -> [ConnectedAgent] {
        let found = grants.map { (grant: $0, app: AgentDestination.behind($0)) }
        let known = AgentDestination.known.compactMap { app -> ConnectedAgent? in
            let own = found.filter { $0.app?.id == app.id }.map(\.grant)
            return own.isEmpty ? nil : ConnectedAgent(id: app.id, name: app.name, mark: app.mark, grants: own)
        }
        return known + found.filter { $0.app == nil }.map { ConnectedAgent(id: $0.grant.id, name: $0.grant.name, mark: nil, grants: [$0.grant]) }
    }
}
