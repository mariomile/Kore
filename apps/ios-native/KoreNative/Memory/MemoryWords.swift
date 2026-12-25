import Foundation

/// The words Memory says about what agents did, the same on the Mac and the
/// iPhone. The kit's own names (episode, transit, dream, loop) stay in its files.
enum MemoryWords {
    // MARK: Sessions

    static func notes(_ count: Int) -> String { count == 1 ? "1 note" : "\(count) notes" }

    /// Under a session's title in the list: `Claude Code, 5:35pm, 2 notes`.
    static func row(_ episode: MemoryEpisode) -> String {
        var parts = [MemoryFormat.agentName(episode.agent)]
        if let date = MemoryFormat.date(episode) { parts.append(MemoryFormat.time(date)) }
        if !episode.touched.isEmpty { parts.append(notes(episode.touched.count)) }
        return parts.joined(separator: ", ")
    }

    /// Under an open session's title: `Claude Code, today at 5:35pm, 35 min`.
    static func meta(_ episode: MemoryEpisode, now: Date = .now) -> String {
        var parts = [MemoryFormat.agentName(episode.agent)]
        if let date = MemoryFormat.date(episode) { parts.append("\(day(date, now: now)) at \(MemoryFormat.time(date))") }
        if let minutes = episode.durationMin, minutes > 0 { parts.append("\(minutes) min") }
        return parts.joined(separator: ", ")
    }

    /// `today`, `yesterday`, else the short date, inside a sentence.
    private static func day(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) || date > now { return "today" }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: before) { return "yesterday" }
        return DatePrefs.shortDate(date, now: now)
    }

    /// A session with no write-up of its own.
    static let fromTheLog = "The agent didn’t write up this session. Kore put it together from its log."

    /// Where something an agent learned stands, when it is in no note.
    static func unfiled(_ fact: MemoryEpisodeFact) -> String { fact.queued ? "Waiting to be filed" : "No note yet" }

    // MARK: Overview

    /// `A fact from Codex, for Preferences`.
    static func waiting(_ entry: MemoryTransit) -> String {
        let kind = kinds[entry.kind] ?? entry.kind
        let article = kind.first.map { "aeiou".contains($0) } == true ? "An" : "A"
        let line = "\(article) \(kind) from \(MemoryFormat.agentName(entry.agent))"
        return entry.target == "?" ? line : line + ", for \(MemoryText.stem(MemoryText.linkName(entry.target)))"
    }

    private static let kinds = ["observation": "preference", "loop": "commitment", "block": "priority"]

    /// What an open loop waits for: you, an agent, or a state of its own.
    static func waitsFor(_ loop: MemoryLoop) -> String? {
        var parts: [String] = []
        if loop.status == "waiting-user" { parts.append("Waiting on you") }
        if let owner = loop.owner, owner != "user" { parts.append(MemoryFormat.agentName(owner)) }
        if let state = loop.state, state != "open" { parts.append(MemoryFormat.agentName(state)) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static func closed(_ count: Int) -> String { "\(count) closed, still in the list" }

    /// Who wrote, and with what: `Claude Code, log episode`.
    static func writer(_ run: MemoryRun) -> String {
        "\(MemoryFormat.agentName(run.agent)), \(run.skill.replacingOccurrences(of: "-", with: " "))"
    }

    /// A day the kit wrote (`2026-12-28`, or a full time) as people write it;
    /// one it can't read stays as it is.
    static func day(_ raw: String?, now: Date = .now) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return (KoreLink.isoDay(raw) ?? MemoryDates.parse(raw)).map { DatePrefs.shortDate($0, now: now) } ?? raw
    }

    /// `Today, 5:36pm`, else `Dec 21, 3:00am`.
    static func moment(_ raw: String, now: Date = .now) -> String {
        guard let date = MemoryDates.parse(raw) else { return String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ") }
        return Calendar.current.isDate(date, inSameDayAs: now) ? "Today, \(DatePrefs.time(date))" : DatePrefs.dateTime(date, now: now)
    }
}
