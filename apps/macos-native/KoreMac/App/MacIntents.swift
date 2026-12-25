import AppIntents
import AppKit

/// Kore in Shortcuts, Spotlight actions and Siri on the Mac: add a line or a
/// to-do to today's note without opening the window, start a note, open
/// today. The same actions the iPhone offers (Intents/CaptureIntents.swift).
struct MacAddToTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Today"
    static let description = IntentDescription("Adds a line to today's note in your Kore vault.")

    @Parameter(title: "Text", requestValueDialog: "What do you want to add?")
    var text: String

    @Parameter(title: "As a to-do", default: false)
    var asTask: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to Today") { \.$asTask }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await QuickEntry.add(text, asTask: asTask) else { return .result(dialog: "Open a vault in Kore Native first.") }
        return .result(dialog: asTask ? "Added a to-do to today." : "Added to today.")
    }
}

struct MacNewNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "New Note"
    static let description = IntentDescription("Opens Kore Native on a new, empty note.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        MacSession.current?.newNote()
        return .result()
    }
}

struct MacOpenTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today"
    static let description = IntentDescription("Opens today's note in Kore Native.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        MacSession.current?.go(.today)
        return .result()
    }
}

struct MacQuickEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Quick Entry"
    static let description = IntentDescription("Opens Kore's Quick Entry panel over the app you're in.")

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickEntry.shared.show()
        return .result()
    }
}

struct KoreMacShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: MacAddToTodayIntent(), phrases: ["Add to today in \(.applicationName)", "Add to \(.applicationName)"],
                    shortTitle: "Add to Today", systemImageName: "square.and.pencil")
        AppShortcut(intent: MacNewNoteIntent(), phrases: ["New note in \(.applicationName)"],
                    shortTitle: "New Note", systemImageName: "note.text.badge.plus")
        AppShortcut(intent: MacOpenTodayIntent(), phrases: ["Open today in \(.applicationName)"],
                    shortTitle: "Today", systemImageName: "calendar")
    }
}
