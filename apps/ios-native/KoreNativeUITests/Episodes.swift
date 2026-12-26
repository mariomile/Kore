import Foundation

/// A made-up type with made-up notes, for the tests of its table.
enum Episodes {
    private static let statuses = ["Planned", "In progress", "Blocked", "Done"]
    private static let subjects = ["Paper boats", "Night garden", "A long walk along the river with everyone from the old school", "Tin roof", "Blue door", "Salt and rope", "Window seat"]

    /// The type's view as it is before anyone touches it, whatever the test before left.
    static let arguments = ["-kore.type.view.episode", "table", "-kore.type.sorts.episode", "()", "-kore.type.tableGroup.episode", "", "-kore.type.hidden.episode", "()"]

    static func write(_ count: Int, to vault: String) throws {
        let files = FileManager.default
        try? files.removeItem(atPath: vault + "/Episodes")
        try files.createDirectory(atPath: vault + "/Episodes", withIntermediateDirectories: true)
        try files.createDirectory(atPath: vault + "/tags", withIntermediateDirectories: true)
        try """
        ---
        kore: tag
        icon: icon:rocket
        folder: Episodes
        properties:
          - name: Status
            key: status
            type: status
            options: [Planned, In progress, Blocked, Done]
          - name: Priority
            key: priority
            type: select
            options: [Low, Medium, High]
          - name: Due
            key: due
            type: date
          - name: Aired
            key: aired
            type: checkbox
          - name: Minutes
            key: minutes
            type: number
          - name: About
            key: about
            type: text
        ---
        # Episode
        """.write(toFile: vault + "/tags/episode.md", atomically: true, encoding: .utf8)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        for number in 1...count {
            let due = day.string(from: Date(timeIntervalSinceNow: Double(number * 2 - 9) * 86_400))
            let title = subjects[number % subjects.count] + String(format: " %02d", number)
            try """
            ---
            tags: [episode]
            status: \(statuses[number % 4])
            priority: \(["Low", "Medium", "High"][number % 3])
            due: \(due)
            aired: \(number % 4 == 3)
            minutes: \(12 + number)
            about: A made up summary that runs long enough to need more than one line in the list, number \(number).
            ---
            # \(title)
            """.write(toFile: vault + "/Episodes/\(title).md", atomically: true, encoding: .utf8)
        }
    }

    static func remove(from vault: String) {
        try? FileManager.default.removeItem(atPath: vault + "/Episodes")
        try? FileManager.default.removeItem(atPath: vault + "/tags/episode.md")
    }
}
