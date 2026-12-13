import Foundation

/// How the Memory views label an episode: its day, time and agent.
/// Shared by the iPhone's MemoryScreen and the Mac's MemoryPage.
enum MemoryFormat {
    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return f
    }()

    static func date(_ episode: MemoryEpisode) -> Date? {
        (episode.started ?? episode.ended).flatMap(MemoryDates.parse)
    }

    /// `Today`, `Yesterday`, else the weekday and short date.
    static func dayLabel(_ date: Date?) -> String {
        guard let date else { return "Earlier" }
        let cal = Calendar.current
        if cal.isDateInToday(date) || date > Date() { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return dayFormat.string(from: date)
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// `claude-code` reads as `Claude Code`; an unknown slug as words.
    static func agentName(_ agent: String) -> String {
        let known = ["claude-code": "Claude Code", "claude": "Claude", "codex": "Codex", "chatgpt": "ChatGPT", "grok": "Grok",
                     "gemini": "Gemini", "cursor": "Cursor", "kore": "Kore", "kore-chat": "Kore chat"]
        if let name = known[agent] { return name }
        let words = agent.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The logo an agent's tile shows (Logos.xcassets), or nil for the
    /// generic bot; Kore's own mark is `MarkKore`.
    static func agentMark(_ agent: String) -> String? {
        if agent.hasPrefix("kore") { return "MarkKore" }
        if agent.hasPrefix("claude") { return "MarkClaude" }
        if agent == "codex" || agent.hasPrefix("chatgpt") || agent.hasPrefix("openai") { return "MarkOpenAI" }
        if agent.hasPrefix("grok") { return "MarkGrok" }
        if agent.hasPrefix("gemini") { return "MarkGemini" }
        if agent.hasPrefix("cursor") { return "MarkCursor" }
        return nil
    }
}
