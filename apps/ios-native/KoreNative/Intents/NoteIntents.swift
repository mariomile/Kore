import AppIntents
import Foundation
import UniformTypeIdentifiers
import WidgetKit

/// Opens a note in Kore. Also what a tap on a Kore note in Spotlight runs.
@AppIntent(schema: .system.open)
struct OpenNoteIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Note"

    @Parameter(title: "Note")
    var target: NoteEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.openPath = target.id
        return .result()
    }
}

/// "Search Kore for…": opens the All notes tab with the query typed in.
@AppIntent(schema: .system.searchInApp)
struct SearchInKoreIntent: ShowInAppSearchResultsIntent {
    static let title: LocalizedStringResource = "Search in Kore"
    static let searchScopes: [StringSearchScope] = [.general]

    @Parameter(title: "Search")
    var criteria: StringSearchCriteria

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentInbox.shared.search = criteria.term
        return .result()
    }
}

/// Notes matching some words, handed back to Siri or the next Shortcut step.
struct FindNotesIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Notes"
    static let description = IntentDescription("Finds notes in your Kore vault by their words.")

    @Parameter(title: "Words")
    var words: String

    static var parameterSummary: some ParameterSummary { Summary("Find notes with \(\.$words)") }

    func perform() async throws -> some IntentResult & ReturnsValue<[NoteEntity]> & ProvidesDialog {
        let found = Vault.resolve().search(words).map { NoteEntity($0) }
        let names = found.prefix(3).map(\.name).joined(separator: ", ")
        let dialog: IntentDialog = switch found.count {
        case 0: "No notes match \(words)."
        case 1: "Found \(names)."
        default: "Found \(found.count) notes: \(names)\(found.count > 3 ? "…" : "")."
        }
        return .result(value: found, dialog: dialog)
    }
}

/// "Make a note in Kore called…": a new Markdown file in the vault.
@AppIntent(schema: .notes.createNote)
struct CreateNoteIntent {
    @Parameter(title: "Name")
    var name: String
    @Parameter(title: "Text")
    var content: String?
    @Parameter(title: "Attachments", default: [], supportedContentTypes: [.item])
    var attachments: [IntentFile]
    @Parameter(title: "Folder")
    var folder: FolderEntity?
    @Parameter(title: "Pinned", default: false)
    var isPinned: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<NoteEntity> {
        let vault = Vault.resolve()
        let files = try attachments.map { try vault.saveAttachment($0.data, named: $0.filename) }
        let body = ([content ?? ""] + files.map { "![[\($0)]]" }).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let path = try vault.createNote(named: name, body: body, in: folder?.id ?? "", pinned: isPinned)
        noteChanged(path)
        guard let note = vault.summary(of: path) else { throw IntentError.missing }
        return .result(value: NoteEntity(note))
    }
}

/// "Add … to my Roadmap note": a line at the end of that note.
@AppIntent(schema: .notes.appendText)
struct AppendToNoteIntent {
    @Parameter(title: "Note")
    var target: NoteEntity
    @Parameter(title: "Text")
    var content: String

    func perform() async throws -> some IntentResult & ReturnsValue<NoteEntity> {
        let vault = Vault.resolve()
        try vault.append(content, to: target.id)
        noteChanged(target.id)
        guard let note = vault.summary(of: target.id) else { throw IntentError.missing }
        return .result(value: NoteEntity(note))
    }
}

/// Ticks a task in its note: from Siri, a Shortcut, or the Today widget.
struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let description = IntentDescription("Marks a task in your Kore vault as done.")

    @Parameter(title: "Task")
    var task: TaskEntity

    init() {}
    init(task: TaskEntity) { self.task = task }

    static var parameterSummary: some ParameterSummary { Summary("Complete \(\.$task)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try Vault.resolve().toggleTask(task.item, onlyComplete: true)
        noteChanged(task.notePath)
        return .result(dialog: "Done: \(task.text)")
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case missing

    var localizedStringResource: LocalizedStringResource { "That note is no longer in the vault." }
}

/// Tells the app (an open editor, the Tasks list) and the widgets that
/// `path` changed under them, from whichever process ran the intent.
func noteChanged(_ path: String) {
    VaultChangeSignal.post(path)
    WidgetCenter.shared.reloadAllTimelines()
    // Spotlight too: the app may not be running to index it.
    if let note = Vault.resolve().summary(of: path) {
        Task.detached(priority: .background) { await NoteSearchIndex.update(note) }
    }
}
