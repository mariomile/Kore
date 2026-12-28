import Foundation

/// How an agent is shown wherever it appears: its name as people write it,
/// and the logo of its brand.
enum AgentLook {
    /// `claude-code` reads as `Claude Code`; an unknown slug as words.
    static func name(_ agent: String) -> String {
        let known = ["claude-code": "Claude Code", "claude": "Claude", "codex": "Codex", "chatgpt": "ChatGPT", "grok": "Grok",
                     "gemini": "Gemini", "cursor": "Cursor", "kore": "Kore", "kore-chat": "Kore chat"]
        if let name = known[agent] { return name }
        let words = agent.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The logo in Logos.xcassets, or nil for the generic bot; Kore's own
    /// mark is `MarkKore`.
    static func mark(_ agent: String) -> String? {
        if agent.hasPrefix("kore") { return "MarkKore" }
        if agent.hasPrefix("claude") { return "MarkClaude" }
        if agent.hasPrefix("codex") || agent.hasPrefix("chatgpt") || agent.hasPrefix("openai") { return "MarkOpenAI" }
        if agent.hasPrefix("grok") { return "MarkGrok" }
        if agent.hasPrefix("gemini") { return "MarkGemini" }
        if agent.hasPrefix("cursor") { return "MarkCursor" }
        return nil
    }
}
