import Foundation

/// The Tasks page's lists in two steps (second Astra report, item 4): every
/// view's groups, its open count and the tags, worked out once per change of
/// the tasks, the pins, the filters, the day or the daily layout; then the
/// search, priority and due narrowing, for the one view on screen only.
/// Typing in the search never groups the vault's tasks again.
@MainActor
final class TaskListing {
    /// What the groups depend on. `day` makes midnight a change.
    struct Source: Equatable {
        let store: ObjectIdentifier
        let tasks: Int
        let notes: Int
        let filters: TaskFilters
        let person: TaskPerson
        let day: Date
        let daily: String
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
    /// Looked for again only when the vault's notes changed, never for a task.
    private var folderNotes: Set<String> = []
    /// How many times every view was grouped and the tags scanned.
    private(set) var groupings = 0

    /// Groups again only when `source` changed.
    func update(_ source: Source, open openTasks: [TaskItem], done: [TaskItem], layout: DailyLayout, now: Date,
                paths: () -> [String], resolve: (String) -> String?, pinned: () -> Set<String>) {
        guard source != self.source else { return }
        if source.store != self.source?.store || source.notes != self.source?.notes { folderNotes = TaskProjects.folderNotes(in: paths()) }
        self.source = source
        groupings += 1
        let pins = pinned()
        // Show archived lists the ticked tasks with the open ones.
        let listed = openTasks + (source.filters.archived ? done : [])
        let projects = TaskProjects.build(tasks: listed, folderNotes: folderNotes, resolve: resolve)
        byView = Dictionary(uniqueKeysWithValues: TaskView.allCases.map { v in
            (v, v.groups(v == .done ? done : listed, layout: layout, now: now, filters: source.filters, person: source.person, pinned: pins, projects: projects))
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
