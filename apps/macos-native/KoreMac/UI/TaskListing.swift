import Foundation

/// The Tasks page's lists in two steps (second Astra report, item 4): every
/// view's groups, its open count and the tags, worked out once per change of
/// the tasks, the pins, the projects, the filters, the day or the daily layout; then the
/// search, priority and due narrowing, for the one view on screen only.
/// Typing in the search never groups the vault's tasks again.
@MainActor
final class TaskListing {
    /// What the groups depend on. `day` makes midnight a change.
    struct Source: Equatable {
        let store: ObjectIdentifier
        let tasks: Int
        let notes: Notes
        let filters: TaskFilters
        let person: TaskPerson
        let day: Date
        let daily: String
    }

    /// What the groups take from the vault's notes, by path. Any other change
    /// of the notes comes with one of the tasks, or has nothing to do with
    /// them; a linked note made later in a project counts from the next grouping.
    struct Notes: Equatable {
        var pins: Set<String> = []
        var folderNotes: Set<String> = []
    }

    /// What one page narrows its view by.
    struct Narrowing: Equatable {
        var view: TaskView
        var text = ""
        var priority = "any"
        var due = "any"

        var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty && priority == "any" && due == "any" }
    }

    private(set) var source: Source?
    private(set) var byView: [TaskView: [TaskGroup]] = [:]
    /// The open tasks the filters and the person let through.
    private(set) var open = 0
    /// Whose tasks the lists can be narrowed to.
    private(set) var people: [TaskPerson.Choice] = []
    /// The open tasks' tags, most used first, for the filter menu.
    private(set) var tags: [TasksPage.TagCount] = []
    /// How many times every view was grouped and the tags scanned.
    private(set) var groupings = 0

    private struct NotesVersion: Equatable { let store: ObjectIdentifier, notes: Int }
    private var notes: (of: NotesVersion, found: Notes)?

    /// The pinned notes and the folder notes, looked for once per change of the list.
    func notes(in store: VaultStore) -> Notes {
        let version = NotesVersion(store: ObjectIdentifier(store), notes: store.notesVersion)
        if let notes, notes.of == version { return notes.found }
        let found = Notes(pins: Set(store.notes.filter(\.pinned).map(\.path)), folderNotes: TaskProjects.folderNotes(in: store.notes.map(\.path)))
        notes = (version, found)
        return found
    }

    /// Groups again only when `source` changed. `resolve` names the note path a link means.
    func update(_ source: Source, open openTasks: [TaskItem], done: [TaskItem], layout: DailyLayout, now: Date, resolve: (String) -> String?) {
        guard source != self.source else { return }
        self.source = source
        groupings += 1
        // Show archived lists the ticked tasks with the open ones.
        let listed = openTasks + (source.filters.archived ? done : [])
        let projects = TaskProjects.build(tasks: listed, folderNotes: source.notes.folderNotes, resolve: resolve)
        byView = Dictionary(uniqueKeysWithValues: TaskView.allCases.map { v in
            (v, v.groups(v == .done ? done : listed, layout: layout, now: now, filters: source.filters, person: source.person, pinned: source.notes.pins, projects: projects))
        })
        let countable = openTasks.filter { !$0.checked && (source.filters.checkboxes || $0.isListed) }
        open = countable.count(where: source.person.shows)
        people = TaskPerson.choices(in: countable, chosen: source.person)
        tags = TasksPage.tagCounts(openTasks)
    }

    /// One page's narrowed view, kept until the groups or its narrowing change.
    final class Page {
        private var key: (groupings: Int, narrowing: Narrowing)?
        private var groups: [TaskGroup] = []
        private(set) var narrowings = 0
        /// Counts the lists made: the page's rows changed.
        private(set) var version = 0

        @MainActor func groups(_ narrowing: Narrowing, in listing: TaskListing) -> [TaskGroup] {
            if let key, key.groupings == listing.groupings, key.narrowing == narrowing { return groups }
            key = (listing.groupings, narrowing)
            version += 1
            let all = listing.byView[narrowing.view] ?? []
            groups = narrowing.isEmpty ? all : TaskListing.narrowed(all, narrowing)
            if !narrowing.isEmpty { narrowings += 1 }
            return groups
        }
    }

    /// Every word must match the task or its note's title (`#tag` words are tags),
    /// with the priority and due filters. What matches is never folded away.
    nonisolated static func narrowed(_ all: [TaskGroup], _ narrowing: Narrowing) -> [TaskGroup] {
        let words = narrowing.text.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
        return all.compactMap { group in
            var g = group
            g.folded = []
            g.tasks = (group.tasks + group.folded).filter { task in
                words.allSatisfy { task.text.localizedStandardContains($0) || task.noteTitle.localizedStandardContains($0) } && TaskFilter.keep(task, priority: narrowing.priority, due: narrowing.due)
            }
            return g.tasks.isEmpty ? nil : g
        }
    }
}
