import AppIntents
import Foundation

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
        let path = vault.todayPath()
        try vault.append((asTask ? "- [ ] " : "- ") + words, to: path)
        noteChanged(path)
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

/// Opens Kore on the capture sheet's task field: the Add to Today control.
struct OpenCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a Task to Today"
    static let description = IntentDescription("Opens Kore ready to add a task to today's note.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.captureTask = true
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
    /// Open the capture sheet on its task field.
    var captureTask = false
    /// Open the capture sheet recording an audio memo.
    var record = false
    /// A note to open (Open Note, a Spotlight result).
    var openPath: String?
    /// Words to search for on the All notes tab.
    var search: String?
    /// A tag (without `#`) tapped in a note: All notes filtered by it.
    var tag: String?
    /// A type to open, on one of its views: from a note's block, or search.
    var type: TypeOpening?
    /// A day a note's date link or chip points at: that day in Daily.
    var day: Date?
    /// Tasks opens its new-task sheet for today (the capture sheet's Task
    /// with nothing typed).
    var newTask = false
    /// A task Tasks opens: one just captured with text, in its edit sheet,
    /// focused (Tauri's capture drawer), or one that waits for an ok.
    var editTask: TaskItem?
    /// The view a block was just put in a note to show: its card opens the
    /// options on its name.
    @ObservationIgnored var namingView: String?
    /// A short notice at the bottom of the screen: a link that can't open yet,
    /// a file moved from a screen that is gone.
    private(set) var notice: PropertyNotice?

    @discardableResult
    func tell(_ text: String, icon: String = "Info", undo: (() -> Void)? = nil, button: String = "Undo") -> PropertyNotice.ID {
        let line = PropertyNotice(text: text, icon: icon, undo: undo, button: button)
        notice = line
        return line.id
    }

    /// Takes the notice down, unless another came since.
    func forget(_ id: PropertyNotice.ID) { if notice?.id == id { notice = nil } }

    /// Where a `[[Note#Heading]]` or `[[Note#^block]]` link lands: the
    /// note's editor scrolls there once it has laid the note out.
    var anchor: NoteAnchor?
    /// What an agent asked to show (`open_note`): the editor of that note lights it once.
    var show: AgentShowRequest?
}

/// A type's page to open; on its first view with no `view`.
struct TypeOpening: Equatable {
    let key: String
    var view: String?
}

/// Where a note opened from somewhere else lands.
struct NoteAnchor: Equatable {
    enum Spot: Equatable {
        /// What a link names: a heading's text, or `^id` for a block.
        case fragment(String)
        /// Words a search matched: the page shows where they are.
        case words(String)
        /// The line at a place in the note's text.
        case offset(Int)
    }

    let path: String
    let spot: Spot
}
