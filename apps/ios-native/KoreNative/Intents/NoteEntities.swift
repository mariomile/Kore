import AppIntents
import CoreSpotlight
import Foundation

/// A note, as Siri, Spotlight and Shortcuts see it. It follows iOS 27's Notes
/// schema (`.notes.note`), so the system knows it is a note and can act on it
/// in plain words; as an `IndexedEntity` it goes into Spotlight's semantic
/// index with Kore named as its source. The id is the vault path, as in Kore.
@AppEntity(schema: .notes.note)
struct NoteEntity: IndexedEntity {
    static let defaultQuery = NoteEntityQuery()

    let id: String
    var name: String
    var content: String?
    var attachments: [IntentFile]
    var folder: FolderEntity?
    var isPinned: Bool
    var creationDate: Date?
    var modificationDate: Date?

    init(_ note: NoteSummary, content: String? = nil) {
        id = note.path
        name = note.displayTitle
        self.content = content ?? note.preview
        attachments = []
        folder = note.folder.isEmpty ? nil : FolderEntity(path: note.folder)
        isPinned = note.pinned
        creationDate = nil
        modificationDate = note.modified
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: content.map { "\($0)" })
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = name
        attributes.contentDescription = content
        attributes.contentModificationDate = modificationDate
        if let folder { attributes.keywords = folder.id.split(separator: "/").map(String.init) }
        return attributes
    }
}

struct NoteEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [NoteEntity] {
        let vault = Vault.resolve()
        return identifiers.compactMap { path in vault.summary(of: path).map { NoteEntity($0) } }
    }

    func entities(matching string: String) async throws -> [NoteEntity] {
        Vault.resolve().search(string).map { NoteEntity($0) }
    }

    func suggestedEntities() async throws -> [NoteEntity] {
        Vault.resolve().listNotes().notes.prefix(20).map { NoteEntity($0) }
    }
}

/// A folder of the vault (`.notes.folder`). The id is its vault-relative path.
@AppEntity(schema: .notes.folder)
struct FolderEntity {
    static let defaultQuery = FolderEntityQuery()

    let id: String
    var name: String
    var account: AccountEntity?
    var parentFolder: FolderEntity?

    init(path: String) {
        id = path
        name = (path as NSString).lastPathComponent
        account = .vault
        let parent = (path as NSString).deletingLastPathComponent
        parentFolder = parent.isEmpty ? nil : FolderEntity(path: parent)
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct FolderEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [FolderEntity] {
        identifiers.map { FolderEntity(path: $0) }
    }

    func entities(matching string: String) async throws -> [FolderEntity] {
        try await suggestedEntities().filter { $0.id.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [FolderEntity] {
        Set(Vault.resolve().listNotes().notes.map(\.folder)).filter { !$0.isEmpty }.sorted().map { FolderEntity(path: $0) }
    }
}

/// The schema's account: Kore has one, the vault.
@AppEntity(schema: .notes.account)
struct AccountEntity {
    static let defaultQuery = AccountEntityQuery()
    static let vault = AccountEntity(id: "vault", name: "Kore")

    let id: String
    var name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct AccountEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [AccountEntity] {
        identifiers.contains(AccountEntity.vault.id) ? [.vault] : []
    }

    func suggestedEntities() async throws -> [AccountEntity] { [.vault] }
}

/// An open checkbox in a note: what "mark it done" acts on, from Siri, a
/// Shortcut or the Today widget. Its id is the Tasks tab's: path#offset.
struct TaskEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Task"
    static let defaultQuery = TaskEntityQuery()

    let id: String
    @Property(title: "Task") var text: String
    @Property(title: "Note") var noteTitle: String
    let notePath: String
    let offset: Int
    let raw: String

    init(_ task: TaskItem) {
        id = task.id
        notePath = task.notePath
        offset = task.offset
        raw = task.raw
        text = task.text
        // A daily note reads as its day, not 2026-12-04.
        noteTitle = NoteSummary(path: task.notePath, title: task.noteTitle, preview: "", modified: task.noteModified, folder: "").displayTitle
    }

    var item: TaskItem {
        TaskItem(notePath: notePath, offset: offset, raw: raw, text: text, noteTitle: noteTitle, noteModified: .distantPast)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(text)", subtitle: "\(noteTitle)")
    }
}

struct TaskEntityQuery: EntityStringQuery {
    /// Re-reads each task's note, so a task that moved or was ticked since
    /// is found where it is now, or not at all.
    func entities(for identifiers: [String]) async throws -> [TaskEntity] {
        let vault = Vault.resolve()
        let paths = Set(identifiers.compactMap { id in id.lastIndex(of: "#").map { String(id[..<$0]) } })
        let open = paths.flatMap { vault.tasks(in: $0) }
        return open.filter { identifiers.contains($0.id) }.map(TaskEntity.init)
    }

    func entities(matching string: String) async throws -> [TaskEntity] {
        Vault.resolve().openTasks(fresh: []).filter { $0.text.localizedStandardContains(string) }.prefix(20).map(TaskEntity.init)
    }

    /// Today's tasks first, then the newest elsewhere.
    func suggestedEntities() async throws -> [TaskEntity] {
        Vault.resolve().todayFirstTasks(limit: 20).map(TaskEntity.init)
    }
}
