import AppIntents
import Foundation

extension Notification.Name {
    /// Posted with the vault-relative path after something other than the
    /// open editor wrote a note (a Shortcut, Siri), so an editor showing it
    /// can reload instead of writing a conflict copy over it.
    static let koreNoteChangedOnDisk = Notification.Name("koreNoteChangedOnDisk")
}

/// Quick capture from anywhere: Siri, Spotlight, the Action button, a
/// Shortcut, the lock screen. The thought lands in today's daily note, the
/// same file the Mac app opens, without opening Kore.
struct AddToTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Today"
    static let description = IntentDescription("Adds a line to today's note in your Kore vault.")

    @Parameter(title: "Text", requestValueDialog: "What do you want to add?")
    var text: String

    @Parameter(title: "As a to-do", default: false)
    var asTask: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to Today") { \.$asTask }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return .result(dialog: "Nothing to add.") }
        let vault = Vault.resolve()
        let path = DailyLayout.load(root: vault.root).path(for: Date())
        try vault.append((asTask ? "- [ ] " : "- ") + words, to: path)
        await noteChanged(path)
        return .result(dialog: asTask ? "Added a to-do to today." : "Added to today.")
    }
}

/// Opens Kore on a fresh note, keyboard up.
struct NewNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "New Note"
    static let description = IntentDescription("Opens Kore on a new, empty note.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.newNote = true
        return .result()
    }
}

/// What an intent asked the app to do when it opened it. The app reads it
/// on launch and whenever it comes to the front.
@MainActor
@Observable
final class IntentInbox {
    static let shared = IntentInbox()
    var newNote = false
    /// A note to open (Open Note, a Spotlight result).
    var openPath: String?
    /// Words to search for on the All notes tab.
    var search: String?
}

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
