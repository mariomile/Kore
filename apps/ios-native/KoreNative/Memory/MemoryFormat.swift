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

    static func time(_ date: Date) -> String { DatePrefs.time(date) }
}
