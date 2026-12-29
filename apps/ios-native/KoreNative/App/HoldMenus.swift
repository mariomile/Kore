import SwiftUI

/// What holding a tab offers: where that tab was lately, then what it makes
/// new, by the page it shows.
@MainActor
struct HoldMenus {
    let store: VaultStore
    let tabs: OpenTabs
    /// The latest chats, newest first: as many as the menu shows.
    let chats: [(id: UUID, title: String)]
    let openNote: (String) -> Void
    let openChat: (ChatArrival) -> Void

    /// Asked before the bar turns to the tab, so Daily still knows its day.
    func menu(_ slot: TabHold.Slot) -> HoldMenu {
        switch slot {
        case .tab(.daily): daily
        case .tab(.all): notes
        case .tab(.tasks): tasks
        case .chat: chat
        }
    }

    /// What VoiceOver starts from any tab.
    var actions: [HoldMenu.Item] {
        [HoldMenu.Item(id: "note", title: "New note") { IntentInbox.shared.newNote = true },
         HoldMenu.Item(id: "task", title: "New task", action: newTask),
         HoldMenu.Item(id: "write", title: "Write in today") { write(in: .now) },
         HoldMenu.Item(id: "record", title: "Record") { IntentInbox.shared.record = true }]
    }

    /// Daily on `day`, the caret at its end.
    func write(in day: Date) {
        if Calendar.current.isDateInToday(day) { tabs.openToday() } else { tabs.open(day: day) }
        let path = store.daily.path(for: day)
        // After the pager settles on the day and its editor is built.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            NotificationCenter.default.post(name: .koreWriteAtEnd, object: path)
        }
    }

    // MARK: Each tab's

    private var daily: HoldMenu {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        let days = (0..<6).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map { day in
            HoldMenu.Item(id: day.ISO8601Format(), title: DatePrefs.recentDay(day), icon: "CalendarDays") { tabs.open(day: day) }
        }
        let record = HoldMenu.Item(id: "record", title: "Record for today", icon: "Microphone") { IntentInbox.shared.record = true }
        // Another day open on Daily is the one you mean; from anywhere else, today.
        let open = tabs.tab == .daily ? tabs.note.flatMap(store.dailyDate) : nil
        let day = open.flatMap { calendar.isDateInToday($0) ? nil : $0 }
        return HoldMenu(heading: "Recent days", rows: days + [record],
                        add: HoldMenu.Item(id: "write", title: "Write in \(day.map { DatePrefs.monthDay($0) } ?? "today")") { write(in: day ?? .now) })
    }

    private var notes: HoldMenu {
        let recent = store.recentlyOpened(NotesHomeList.recentCount)
        return HoldMenu(heading: "Recently opened",
                        rows: recent.map { note in HoldMenu.Item(id: note.path, title: note.displayTitle, icon: "Note", note: note) { openNote(note.path) } },
                        empty: store.loaded ? "No notes opened yet" : nil, add: newNote)
    }

    /// Born where Notes is: in the folder or of the type it shows.
    private var newNote: HoldMenu.Item {
        let place = tabs.fronts[.all]?.shown
        let title = switch place {
        case .folder(let folder) where !folder.isEmpty: "New note in \(store.folderLabel(folder))"
        case .type(let key): "New \(store.type(key)?.name ?? "note")"
        default: "New note"
        }
        return HoldMenu.Item(id: "new", title: title) {
            tabs.tab = .all
            tabs.all.append(store.newDraft(at: place))
        }
    }

    private var tasks: HoldMenu {
        let views: [TaskView] = [.upcoming, .projects, .inbox, .today]
        return HoldMenu(heading: "Tasks", rows: views.map { view in
            HoldMenu.Item(id: view.id, title: view.title, icon: view.icon) {
                UserDefaults.standard.set(view.rawValue, forKey: TaskView.key)
                tabs.open(.tasks)
            }
        }, add: HoldMenu.Item(id: "new", title: "New task for today", action: newTask))
    }

    private var chat: HoldMenu {
        HoldMenu(heading: "Recent chats",
                 rows: chats.map { chat in HoldMenu.Item(id: chat.id.uuidString, title: chat.title, icon: "Chat") { openChat(.conversation(chat.id)) } },
                 empty: "No past chats", add: HoldMenu.Item(id: "new", title: "New chat") { openChat(.new) })
    }

    private func newTask() {
        tabs.open(.tasks)
        IntentInbox.shared.newTask = true
    }
}

extension VaultStore {
    /// The notes opened last on this phone, latest first, as Tauri's noteOpens.
    func recentlyOpened(_ count: Int) -> [NoteSummary] {
        var recent: [NoteSummary] = []
        for (path, _) in opens.sorted(by: { $0.value > $1.value }) where path.hasSuffix(".md") {
            if let note = note(at: path) { recent.append(note) }
            if recent.count == count { break }
        }
        return recent
    }

    /// The notes a list of recent ones shows, and its name: those opened last,
    /// or on a phone where none was opened yet those changed last.
    func lately(_ count: Int) -> (heading: String, notes: [NoteSummary]) {
        let opened = recentlyOpened(count)
        return opened.isEmpty && loaded ? ("Recently edited", Array(notes.prefix(count))) : ("Recently opened", opened)
    }

    /// A new note where a tab is: in its folder, of its type, or else at the
    /// vault's top. A folder that is a type's home makes one of that type.
    /// `values` are fields a note of a type starts with. It has no file until
    /// something is written in it.
    func newDraft(at place: TabFront.Shown?, values: [String: FrontmatterValue] = [:]) -> NoteSummary {
        switch place {
        case .folder(let folder): newDraft(in: folder, values: values)
        case .type(let key): newDraft(of: type(key), values: values)
        case .note, nil: newDraft()
        }
    }
}
