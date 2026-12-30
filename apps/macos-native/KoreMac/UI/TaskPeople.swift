import SwiftUI

/// Who has a task: an agent's avatar, or the user's own initial on ink.
struct TaskAvatar: View {
    /// Nil for the user.
    let agent: String?
    var size: CGFloat = 20

    var body: some View {
        if let agent { AgentAvatar(agent: agent, size: size) } else {
            ZStack {
                Circle().fill(MacTokens.text)
                if ChatSettings.name.isEmpty {
                    KoreIcon(name: "User", size: size * 0.6)
                } else {
                    Text(ChatSettings.name.prefix(1).uppercased()).font(MacTokens.font(size * 0.5, .semibold))
                }
            }
            .foregroundStyle(MacTokens.surface)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}

/// Whose tasks a filter shows: one avatar, or an icon for more than one.
struct TaskPersonFace: View {
    let person: TaskPerson
    var size: CGFloat = 20

    var body: some View {
        switch person {
        case .everyone: KoreIcon(name: "User", size: size * 0.75)
        case .agents: KoreIcon(name: "Bot", size: size * 0.75)
        case .you: TaskAvatar(agent: nil, size: size)
        case .agent(let name): TaskAvatar(agent: name, size: size)
        }
    }
}

/// A task's box as its state draws it: the ring, the filled tick, or the
/// marks an agent leaves (in progress, waiting for the user's ok).
struct TaskMark: View {
    let state: NoteMarks.TaskState
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            switch state {
            case .todo:
                Circle().strokeBorder(MacTokens.textSecondary, lineWidth: 1.25)
            case .done:
                Circle().fill(MacTokens.accentFill).transition(.scale(scale: 0.6).combined(with: .opacity))
            case .progress, .deferred, .cancelled, .waiting:
                Canvas { canvas, area in
                    func ink(_ color: Color) -> CGColor { color.resolve(in: canvas.environment).cgColor }
                    canvas.withCGContext { context in
                        TaskGlyph.draw(state, in: CGRect(origin: .zero, size: area), accent: ink(MacTokens.accent),
                                       muted: ink(MacTokens.textMuted), warning: ink(MacTokens.warning), context: context)
                    }
                }
            }
            // The disc fills and the tick draws itself in it.
            TaskTick().trim(from: 0, to: state == .done ? 1 : 0).stroke(MacTokens.textOnAccent, style: TaskTick.line(size * 0.75))
                .frame(width: size * 0.75, height: size * 0.75)
                .animation(MacTokens.smooth, value: state)
        }
        .frame(width: size, height: size)
    }
}

/// The page's filled chip: a view, whose tasks, a step of an opened task.
struct TaskChipLabel<Leading: View>: View {
    enum Tone { case plain, active, primary }
    let title: String
    var count = 0
    var tone = Tone.plain
    /// Opens a picker.
    var menu = false
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            leading
            Text(title).lineLimit(1)
            if count > 0 { Text("\(count)").opacity(0.7).monospacedDigit() }
            if menu { KoreIcon(name: "ChevronDown", size: 12).opacity(0.7) }
        }
        .font(MacTokens.control)
        .foregroundStyle(ink)
        .padding(.horizontal, MacTokens.space3)
        .frame(height: MacTokens.rowSingle)
        .background(Capsule().fill(fill))
        .contentShape(Capsule())
        .fixedSize()
    }

    private var ink: Color {
        switch tone {
        case .plain: MacTokens.textSecondary
        case .active: MacTokens.accentSoftText
        case .primary: MacTokens.textOnAccent
        }
    }

    private var fill: Color {
        switch tone {
        case .plain: MacTokens.surfaceHover
        case .active: MacTokens.accentSoft
        case .primary: MacTokens.accentFill
        }
    }
}

extension TaskChipLabel where Leading == EmptyView {
    init(title: String, count: Int = 0, tone: Tone = .plain) {
        self.init(title: title, count: count, tone: tone) { EmptyView() }
    }
}

/// Whose tasks the page shows, and the picker that changes it.
struct TaskPersonChip: View {
    @Binding var person: TaskPerson
    @Binding var filters: TaskFilters
    let people: [TaskPerson.Choice]
    @State private var choosing = false

    var body: some View {
        Button { choosing.toggle() } label: {
            TaskChipLabel(title: person.shownName, tone: person == .everyone ? .plain : .active, menu: true) {
                TaskPersonFace(person: person, size: 18)
            }
        }
        .buttonStyle(.korePlain)
        .accessibilityLabel("Whose tasks: \(person.shownName)")
        .accessibilityIdentifier("tasks.person")
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
            ChoicePicker(prompt: "Whose tasks…", empty: "Nobody by that name", rows: rows) { choosing = false }
        }
    }

    private func rows(_ query: String) -> [PickerChoice] {
        let shown = people.filter { query.isEmpty || $0.person.shownName.localizedStandardContains(query) }
        let rows = shown.map { choice in
            PickerChoice(id: "person:" + choice.person.rawValue, title: choice.person.shownName, face: .person(choice.person),
                         trailing: "\(choice.count)", picked: choice.person == person) { person = choice.person }
        }
        guard query.isEmpty else { return rows }
        return rows + [PickerChoice(id: "checkboxes", section: "Also show", title: "Checkboxes in notes", face: .icon("Checklist"),
                                    picked: filters.checkboxes, keepsOpen: true) { filters.checkboxes.toggle() }]
    }
}

/// The agents' tasks nobody started, in one row until it is clicked.
struct TaskFoldRow: View {
    let tasks: [TaskItem]
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: open ? "ChevronDown" : "ChevronRight", size: 14).frame(width: 16)
                Text(open ? "Show less" : "\(tasks.count) not started").font(MacTokens.row)
                if !open {
                    HStack(spacing: -MacTokens.space1) {
                        ForEach(TaskPerson.agents(in: tasks).prefix(4), id: \.self) { TaskAvatar(agent: $0) }
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(MacTokens.textSecondary)
            .frame(minHeight: MacTokens.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .accessibilityIdentifier("tasks.fold")
    }
}

extension [TaskPerson.Choice] {
    /// The agents among them.
    var agents: [String] {
        compactMap { choice -> String? in if case .agent(let name) = choice.person { name } else { nil } }
    }
}
