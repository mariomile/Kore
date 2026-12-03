import Foundation
import Observation

/// The app's single source of state: the vault and its note list. Disk work
/// runs off the main thread; the main thread only swaps in finished arrays.
@MainActor
@Observable
final class VaultStore {
    private(set) var notes: [NoteSummary] = []
    private(set) var loaded = false
    private(set) var source: Vault.ListSource = .walk

    @ObservationIgnored let vault = Vault.resolve()
    @ObservationIgnored private(set) lazy var daily = DailyLayout.load(root: vault.root)
    /// Bumped on every save, so day dots and rows that read the disk refresh.
    private(set) var revision = 0

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: vault.url(for: path).path)
    }

    func load() async {
        Perf.shared.begin("list_load")
        let vault = self.vault
        let result = await Task.detached(priority: .userInitiated) { vault.listNotes() }.value
        notes = result.notes
        source = result.source
        loaded = true
        Perf.shared.end("list_load")
        print("[kore-native] list_count \(result.notes.count) source=\(result.source.rawValue)")
        if result.source == .index { warmSearch() }
    }

    /// Full-text results for the current query; nil while there is no query.
    private(set) var searchResults: [NoteSummary]?
    /// True when the results come ranked from the index, false when they are
    /// a plain filter of the list (a vault without `.kore/index.sqlite`).
    private(set) var searchIsRanked = true
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    /// Searches the index off the main thread. Keystrokes are coalesced
    /// (120 ms) so a word typed fast runs one query, not one per letter:
    /// a cancelled Swift task cannot stop a query already inside SQLite.
    func search(_ query: String) {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { searchResults = nil; return }
        let vault = self.vault
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            Perf.shared.begin("search")
            let found = await Task.detached(priority: .userInitiated) { vault.search(q) }.value
            guard !Task.isCancelled else { return }
            searchIsRanked = found != nil
            searchResults = found ?? filtered(q)
            Perf.shared.end("search")
        }
    }

    /// The first query on a large index pays for cold pages (1.7 s measured on
    /// a 425 MB index). One throwaway query after launch moves that cost off
    /// the user's first search.
    private func warmSearch() {
        let vault = self.vault
        Task.detached(priority: .utility) { _ = vault.search("a", limit: 1) }
    }

    func filtered(_ query: String) -> [NoteSummary] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return notes }
        return notes.filter {
            $0.title.localizedStandardContains(q) || $0.preview.localizedStandardContains(q) || $0.folder.localizedStandardContains(q)
        }
    }

    // MARK: Tasks

    /// Open tasks across the vault; nil until the first load.
    private(set) var tasks: [TaskItem]?
    /// Notes written by this app since launch: the index does not know their
    /// tasks yet, so they are read from disk.
    @ObservationIgnored private var written: Set<String> = []

    func loadTasks() async {
        Perf.shared.begin("tasks_load")
        let vault = self.vault, fresh = written
        tasks = await Task.detached(priority: .userInitiated) { vault.openTasks(fresh: fresh) }.value
        Perf.shared.end("tasks_load")
    }

    /// Ticks the task in its file. False when the line moved or vanished
    /// under us (the list then reloads from disk).
    func toggle(_ task: TaskItem) async -> Bool {
        let vault = self.vault
        let result = await Task.detached(priority: .userInitiated) { () -> String? in try? vault.toggleTask(task) }.value
        guard let text = result else {
            written.insert(task.notePath)
            await loadTasks()
            return false
        }
        didSave(path: task.notePath, text: text)
        return true
    }

    /// The row for a task's note, also for daily notes the list leaves out.
    func note(for task: TaskItem) -> NoteSummary {
        notes.first(where: { $0.path == task.notePath })
            ?? NoteSummary(path: task.notePath, title: task.noteTitle, preview: "", modified: task.noteModified, folder: (task.notePath as NSString).deletingLastPathComponent)
    }

    func newNote() -> NoteSummary? {
        guard let path = try? vault.createNote() else { return nil }
        let note = NoteSummary(path: path, title: "Untitled", preview: "", modified: Date(), folder: "")
        notes.insert(note, at: 0)
        return note
    }

    /// After a save: refresh the row and float it to the top, as Kore's list does.
    /// A note born outside the list (a new daily) joins it.
    func didSave(path: String, text: String) {
        revision += 1
        written.insert(path)
        let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let summary = NoteText.summarize(String(text.prefix(4096)), fileName: fileName)
        var note = notes.firstIndex(where: { $0.path == path }).map { notes.remove(at: $0) }
            ?? NoteSummary(path: path, title: "", preview: "", modified: Date(), folder: (path as NSString).deletingLastPathComponent)
        note.title = summary.title
        note.preview = summary.preview
        note.modified = Date()
        notes.insert(note, at: 0)
    }
}
