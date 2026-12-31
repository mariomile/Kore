import SwiftUI

/// A task on the Tasks page. At rest it is one drawing (`TaskFace`), so a long
/// list scrolls without building it again; typed in or opened, it is the
/// SwiftUI row that holds the field and what was said (`LiveTaskRow`).
struct TaskRow: View {
    let task: TaskItem
    let done: Bool
    let selected: Bool
    /// Its words are being typed.
    let editing: Bool
    /// Its details and what was said show under its words.
    let opened: Bool
    let context: Context
    let desk: TaskDesk
    static let fieldID = "tasks.words"

    enum Room {
        case wide
        /// Who has it is an avatar, and its note is in the opened task.
        case narrow
        /// A column of the board: the words take its width, the rest goes under them.
        case card
    }

    /// What its list says for it, so the row need not.
    struct Context {
        /// Every agent with a task. While there is one, each row says who has it.
        let agents: [String]
        /// Under Today, the day goes without saying.
        let showsDay: Bool
        let room: Room
        /// Its own agent counts while the list of agents is still being read.
        func showsPerson(on task: TaskItem) -> Bool { !agents.isEmpty || task.assignee != nil }
    }
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    /// Its popover was asked for: a row that never opens one goes without.
    @State private var panelled = false

    var body: some View {
        Group {
            if editing || opened {
                LiveTaskRow(task: task, done: done, selected: selected, editing: editing, opened: opened, context: context, desk: desk, source: source)
                    .contextMenu { menu }
            } else {
                TaskFace(look: look, selected: selected, origin: store.note(for: task).displayTitle,
                         act: TaskFace.Actions(tick: { desk.tick(task) }, click: { desk.click(task.id, flags: $0) }, open: { session.go(.note(task.notePath)) },
                                               menu: { NSHostingMenu(rootView: menu.environment(session)) }))
            }
        }
        .background {
            if panelled {
                Color.clear.popover(isPresented: panelShown, arrowEdge: .bottom) {
                    if let panel = desk.panel { popover(panel).environment(store).environment(session) }
                }
            }
        }
        .onChange(of: panelShown.wrappedValue, initial: true) { _, shown in if shown { panelled = true } }
    }

    private var panelShown: Binding<Bool> {
        Binding(get: { desk.panel?.row == task.id }, set: { if !$0 { desk.panel = nil } })
    }

    private var menu: TaskMenu { TaskMenu(task: task, edit: { desk.clear(); desk.edited = task }, desk: desk) }

    /// What its box says: a task opened again is open at the click, though its
    /// line is still the ticked one until the reload.
    static func state(of task: TaskItem, done: Bool) -> NoteMarks.TaskState {
        done ? .done : task.checked ? .todo : task.state
    }

    private var look: TaskLook {
        let words = task.words, embeds = task.embeds
        return TaskLook(words: words.isEmpty && embeds.isEmpty ? task.shownText : words, embeds: embeds, state: Self.state(of: task, done: done),
                        priority: done ? 0 : task.priority, due: context.showsDay ? task.due.map { TaskLook.Due($0, done: done) } : nil,
                        time: done ? nil : task.dueTime, person: context.showsPerson(on: task) ? TaskLook.Person(task.assignee) : nil,
                        update: done ? nil : task.update.map(TaskText.plain), origin: context.room == .narrow ? nil : source,
                        room: context.room, depth: task.depth, inks: MacInks.shared.version)
    }

    @ViewBuilder private func popover(_ panel: TaskDesk.Panel) -> some View {
        switch panel.kind {
        case .move:
            TaskMovePicker(tasks: panel.tasks, close: { desk.panel = nil }, move: { desk.move(panel.tasks, to: $0, label: $1) })
        case .schedule:
            let schedule = { (day: Date?) in
                desk.panel = nil
                desk.schedule(panel.tasks, on: day)
            }
            DateField(day: panel.tasks.compactMap(\.due).first, pick: { schedule($0) }, clear: { schedule(nil) },
                      close: { desk.panel = nil })
        }
    }

    /// The task's note: a daily note reads as its short date (`Dec 9`).
    private var source: String {
        let note = store.note(for: task)
        if let day = MacSession.dayFormatter.date(from: note.title) { return day.formatted(.dateTime.month(.abbreviated).day()) }
        return note.displayTitle
    }
}

/// A task being typed in, or open on its details and what was said. Its
/// measures are the ones `TaskDrawing` keeps, so a row does not move as it opens.
struct LiveTaskRow: View {
    let task: TaskItem
    let done: Bool
    let selected: Bool
    let editing: Bool
    let opened: Bool
    let context: TaskRow.Context
    let desk: TaskDesk
    /// The name of the note it is in, as the row shows it.
    let source: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
            Button { desk.tick(task) } label: {
                TaskMark(state: TaskRow.state(of: task, done: done)).contentShape(Circle())
            }
            .buttonStyle(KorePress(scale: 0.88))
            .onFirstTextLine(MacTokens.textXs)
            .accessibilityLabel(task.waitsForApproval ? "Open to approve" : done ? "Reopen" : "Complete")
            VStack(alignment: .leading, spacing: 2) {
                if context.room == .card {
                    content
                    said
                    ChipFlow(spacing: MacTokens.space2) {
                        facts
                        if showsPerson { person }
                        origin.frame(height: 20)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
                        content
                        facts
                    }
                    said
                }
            }
            // Two lines make a `rowDouble`; one line stays inside `rowSingle`.
            .padding(.vertical, 5)
            if context.room != .card {
                Spacer(minLength: MacTokens.space4)
                // Under who has it, the notes line up in a column of their own.
                if showsPerson { person.frame(width: context.room == .wide ? 104 : nil, alignment: .leading).onFirstTextLine(MacTokens.textXs) }
                if context.room == .wide { origin.frame(width: showsPerson ? 136 : nil, alignment: .leading) }
            }
        }
        .padding(.leading, CGFloat(task.depth) * MacTokens.space6)
        .padding(.vertical, opened ? MacTokens.space2 : 0)
        .frame(minHeight: MacTokens.rowSingle)
        .background {
            RoundedRectangle(cornerRadius: opened ? MacTokens.radiusXl : MacTokens.radiusMd, style: .continuous)
                .fill(opened ? MacTokens.surfaceApp : selected ? MacTokens.accentSoft : .clear)
                .padding(.horizontal, -MacTokens.space2)
        }
        .contentShape(Rectangle())
    }

    /// Its priority, day and time.
    @ViewBuilder private var facts: some View {
        if task.priority > 0, !done { PriorityFlag(priority: task.priority) }
        if let due = task.due, context.showsDay || opened { DueChip(due: due, done: done) }
        if let time = task.dueTime, !done { Text(time).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit() }
    }

    private var showsPerson: Bool { context.showsPerson(on: task) }

    private var person: some View {
        HStack(spacing: MacTokens.space2) {
            TaskAvatar(agent: task.assignee)
            if context.room != .narrow { Text(TaskPerson.name(of: task.assignee)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1) }
        }
        .accessibilityElement()
        .accessibilityLabel(TaskPerson.name(of: task.assignee))
    }

    /// What was said last, or, opened, its details and everything said.
    @ViewBuilder private var said: some View {
        if opened {
            TaskThreadPanel(task: task, desk: desk, agents: context.agents)
        } else if let update = task.update, !done {
            Text(TaskText.plain(update)).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
        }
    }

    /// The note it is in, a click away.
    private var origin: some View {
        Button { session.go(.note(task.notePath)) } label: {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: "Note", size: 12)
                Text(source).lineLimit(1)
            }
            .font(MacTokens.font(MacTokens.text2xs))
            .foregroundStyle(MacTokens.textMuted)
        }
        .buttonStyle(.korePlain)
        .help(store.note(for: task).displayTitle)
    }

    /// Its words, or the field over them, then what it embeds, a line each.
    private var content: some View {
        let shown = task.words, embeds = task.embeds
        return VStack(alignment: .leading, spacing: 2) {
            if editing { field } else if !shown.isEmpty || embeds.isEmpty { words(shown.isEmpty ? task.shownText : shown) }
            ForEach(Array(embeds.enumerated()), id: \.offset) { TaskEmbedLine(embed: $1, done: done, leads: shown.isEmpty && !editing && $0 == 0).accessibilityAddTraits(selected ? .isSelected : []) }
        }
    }

    @ViewBuilder private func words(_ shown: String) -> some View {
        let text = Text(shown)
            .font(opened ? MacTokens.headline : MacTokens.row)
            .foregroundStyle(done ? MacTokens.textMuted : MacTokens.text)
            .strikethrough(done, color: MacTokens.textMuted)
            .accessibilityAddTraits(selected ? .isSelected : [])
        // Opened, a click under the words is the panel's: the words close it.
        if opened { text.onTapGesture { desk.close() } } else { text }
    }

    /// The words typed in place: the field lies over them, so the row wraps
    /// and the chips after it sit as they do at rest.
    private var field: some View {
        Text(desk.draft.isEmpty ? " " : desk.draft)
            .font(MacTokens.row)
            .opacity(0)
            .accessibilityHidden(true)
            .frame(minWidth: 160, alignment: .leading)
            .overlay {
                KeyField(text: Binding(get: { desk.draft }, set: { desk.draft = $0 }), placeholder: "Empty task", size: MacTokens.textXs, weight: .regular,
                         accessibilityLabel: "Task", leave: { desk.leave(task) }, id: TaskRow.fieldID, wraps: true, selectsAll: false, suggests: store)
                    // The words start where they do at rest, and wrap no sooner.
                    .padding(.trailing, -2)
            }
    }
}

/// A post, video or picture in a task, on one line under its words.
private struct TaskEmbedLine: View {
    let embed: InlineEmbed
    let done: Bool
    /// The task has no words of its own: this line reads as them.
    let leads: Bool

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            switch embed.kind {
            case .post:
                Image("BrandX").resizable().scaledToFit().frame(width: 10, height: 10).frame(width: 12, height: 12)
            case .video: KoreIcon(name: "Play", size: 12)
            case .picture: KoreIcon(name: "Image", size: 12)
            }
            Text(embed.label).lineLimit(1).strikethrough(leads && done, color: MacTokens.textMuted)
        }
        .font(leads ? MacTokens.row : MacTokens.meta)
        .foregroundStyle(done ? MacTokens.textMuted : leads ? MacTokens.text : MacTokens.textSecondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("task.embed")
    }
}
