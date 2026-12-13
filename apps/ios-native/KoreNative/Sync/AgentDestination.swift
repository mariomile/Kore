import Foundation

/// One row of Settings, Other AIs, "Add Kore to" (Tauri's `CLOUD_AGENTS` and
/// `MAC_AGENTS`): its name, where it runs, its brand mark, and for the agents
/// that reach Kore through Kore Cloud, how to tell its grant apart.
/// Shared by the iPhone's AgentsPage and the Mac's settings.
struct AgentDestination: Identifiable, Sendable {
    let name: String
    let detail: String
    /// A brand mark; nil wears the generic plug.
    let mark: String?
    /// The sites it signs in from, and the name pattern for older grants.
    var hosts: [String] = []
    var matches: String?
    var id: String { name }

    func serves(_ agent: CloudAgent) -> Bool {
        if let host = agent.host { return hosts.contains { host == $0 || host.hasSuffix(".\($0)") } }
        return matches.map { agent.name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } ?? false
    }

    static let cloud = [
        AgentDestination(name: "Claude", detail: "Web, desktop and iPhone", mark: "MarkClaude", hosts: ["claude.ai", "claude.com"], matches: "claude"),
        AgentDestination(name: "ChatGPT", detail: "Web and app", mark: "MarkOpenAI", hosts: ["chatgpt.com", "openai.com"], matches: "chatgpt|openai"),
        AgentDestination(name: "Grok", detail: "Web and app", mark: "MarkGrok", hosts: ["grok.com", "x.ai"], matches: "grok|xai"),
        AgentDestination(name: "Instinct", detail: "WhatsApp and iMessage", mark: nil, hosts: ["instinct.com", "instinct.co"], matches: "instinct"),
    ]

    static let mac = [
        AgentDestination(name: "Claude Code", detail: "On your Mac", mark: "MarkClaude"),
        AgentDestination(name: "Cursor", detail: "On your Mac", mark: "MarkCursor"),
        AgentDestination(name: "Codex", detail: "On your Mac", mark: "MarkOpenAI"),
    ]
}
