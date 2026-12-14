import Foundation

/// One row of Settings, Connect Agents (Tauri's `CLOUD_AGENTS` and
/// `MAC_AGENTS`, agent-destinations.tsx): its name, where it runs, its brand
/// mark, how Kore gets into it, and for the agents that reach Kore through
/// Kore Cloud, how to tell its grant apart. Shared by the iPhone's
/// AgentsPage and the Mac's settings; model only, no UI.
struct AgentDestination: Identifiable, Sendable {
    /// How Kore gets into an agent (`AddKoreBy`).
    enum AddBy: Sendable {
        /// Its connector dialog with Kore filled in, from the link.
        case install(url: @Sendable (String) -> String, howTo: String)
        /// A page of its own where the link is pasted.
        case connector(url: String, howTo: String)
        /// A message that asks the agent to add Kore itself.
        case message
        /// A coding agent set up away from its Mac (Tauri's RemoteCodingSteps,
        /// core cloud/agent-setup.ts): lines to run or paste, built from the link.
        case commands([Command])
        /// Any other app: the link where it asks for a server URL.
        case other
    }

    /// One step of `commands`: its words, its button, and what the button
    /// copies (nil: a step with no button).
    struct Command: Sendable {
        let text: String
        let label: String
        let value: (@Sendable (String) -> String)?
    }

    let name: String
    let detail: String
    /// A brand mark; nil wears the generic plug.
    let mark: String?
    var addBy: AddBy = .other
    /// The sites it signs in from, and the name pattern for older grants.
    var hosts: [String] = []
    var matches: String?
    var id: String { name }

    func serves(_ agent: CloudAgent) -> Bool {
        if let host = agent.host { return hosts.contains { host == $0 || host.hasSuffix(".\($0)") } }
        return matches.map { agent.name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } ?? false
    }

    /// Claude's Add custom connector dialog with Kore filled in (`claudeConnectorInstallUrl`).
    static func claudeInstallURL(_ link: String) -> String {
        var c = URLComponents(string: "https://claude.ai/customize/connectors")!
        c.queryItems = [.init(name: "modal", value: "add-custom-connector"), .init(name: "connectorName", value: "Kore"), .init(name: "connectorUrl", value: link)]
        return c.url!.absoluteString
    }

    /// The message that asks an agent to add Kore by itself (`agentSetupMessage`).
    static func setupMessage(_ link: String) -> String {
        "Add this remote MCP server and call it Kore: \(link). It uses streamable HTTP with OAuth sign-in."
    }

    /// `remoteCodingAgentSetup` (core cloud/agent-setup.ts), word for word.
    static func claudeCodeCommand(_ link: String) -> String { "claude mcp add --transport http kore \(link)" }
    static func codexCommand(_ link: String) -> String { "codex mcp add kore --url \(link) && codex mcp login kore" }
    static func cursorJSON(_ link: String) -> String {
        "{\n  \"mcpServers\": {\n    \"kore\": {\n      \"url\": \"\(link)\"\n    }\n  }\n}"
    }

    static let cloud = [
        AgentDestination(name: "Claude", detail: "Web, desktop and iPhone", mark: "MarkClaude",
                         addBy: .install(url: claudeInstallURL, howTo: "Claude opens Add custom connector with Kore filled in: press Add."),
                         hosts: ["claude.ai", "claude.com"], matches: "claude"),
        AgentDestination(name: "ChatGPT", detail: "Web and app", mark: "MarkOpenAI",
                         addBy: .connector(url: "https://chatgpt.com/plugins", howTo: "In ChatGPT, open Plugins, press +, choose Add custom MCP server and paste the link as the Server URL."),
                         hosts: ["chatgpt.com", "openai.com"], matches: "chatgpt|openai"),
        AgentDestination(name: "Grok", detail: "Web and app", mark: "MarkGrok",
                         addBy: .connector(url: "https://grok.com/connectors", howTo: "In Grok, open Connectors, choose New Connector, then Custom, and paste the link."),
                         hosts: ["grok.com", "x.ai"], matches: "grok|xai"),
        AgentDestination(name: "Instinct", detail: "WhatsApp and iMessage", mark: "MarkInstinct", addBy: .message,
                         hosts: ["instinct.com", "instinct.co"], matches: "instinct"),
    ]

    /// The coding agents, in Tauri's order. On the Mac they start `kore mcp`
    /// themselves; set up from the iPhone they reach Kore Cloud by its link.
    static let mac = [
        AgentDestination(name: "Claude Code", detail: "On your Mac", mark: "MarkClaude",
                         addBy: .commands([
                             Command(text: "On your computer, run this in Terminal.", label: "Copy command", value: claudeCodeCommand),
                             Command(text: "In Claude Code, type /mcp, choose kore and sign in.", label: "", value: nil),
                         ]),
                         matches: "claude code|claude-code"),
        AgentDestination(name: "Cursor", detail: "On your Mac", mark: "MarkCursor",
                         addBy: .commands([Command(text: "In Cursor, open Settings, then MCP, add a new server and paste this.", label: "Copy JSON", value: cursorJSON)]),
                         hosts: ["cursor.com", "cursor.sh"], matches: "cursor"),
        AgentDestination(name: "Codex", detail: "On your Mac", mark: "MarkOpenAI",
                         addBy: .commands([Command(text: "On your computer, run this in Terminal. It signs Codex in.", label: "Copy command", value: codexCommand)]),
                         matches: "codex"),
    ]

    static let anyOther = AgentDestination(name: "Any other app", detail: "Anything that supports MCP", mark: nil)
}
