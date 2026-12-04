import AppIntents

/// The app's phrases for Siri and its tiles in Shortcuts and Spotlight.
struct KoreShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddToTodayIntent(),
            phrases: ["Add to Today in \(.applicationName)", "Capture in \(.applicationName)", "Note in \(.applicationName)"],
            shortTitle: "Add to Today",
            // Shortcuts and Spotlight take only SF Symbol names here.
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: NewNoteIntent(),
            phrases: ["New note in \(.applicationName)", "Write in \(.applicationName)"],
            shortTitle: "New Note",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: OpenNoteIntent(),
            phrases: ["Open \(\.$target) in \(.applicationName)", "Open a note in \(.applicationName)"],
            shortTitle: "Open Note",
            systemImageName: "doc.text"
        )
        AppShortcut(
            intent: CompleteTaskIntent(),
            phrases: ["Complete a task in \(.applicationName)", "Mark \(\.$task) done in \(.applicationName)"],
            shortTitle: "Complete Task",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: FindNotesIntent(),
            phrases: ["Find notes in \(.applicationName)", "Search \(.applicationName)"],
            shortTitle: "Find Notes",
            systemImageName: "magnifyingglass"
        )
    }
}
