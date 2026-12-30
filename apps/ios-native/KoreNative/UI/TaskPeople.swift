import SwiftUI

/// Who has a task, on a disc: the brand's logo for an agent Kore knows, its
/// initial for any other, and the user's own initial on ink.
struct TaskAvatar: View {
    /// Nil for the user.
    let agent: String?
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            Circle().fill(Color(token: agent == nil ? Tokens.text : Tokens.surfaceActive))
            if let agent {
                if AgentLook.mark(agent.lowercased()) != nil {
                    AgentGlyph(agent: agent.lowercased(), size: size * 0.58)
                } else {
                    initial(of: agent, ink: Tokens.text)
                }
            } else if ChatSettings.name.isEmpty {
                KoreIcon(name: "User", size: size * 0.62).foregroundStyle(Color(token: Tokens.surface))
            } else {
                initial(of: ChatSettings.name, ink: Tokens.surface)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func initial(of name: String, ink: UIColor) -> some View {
        Text(name.prefix(1).uppercased())
            .font(.inter(size * 0.56, .semibold))
            .foregroundStyle(Color(token: ink))
    }
}

/// A task's box as its state draws it: the ring, the ticked ring, or the
/// marks an agent leaves (in progress, waiting for the user's ok).
struct TaskMark: View {
    let state: NoteMarks.TaskState
    var size: CGFloat = 22

    var body: some View {
        switch state {
        case .todo, .done:
            // One view for both, so the tick draws itself in the ring, and back out of it.
            KoreIcon(name: "Circle", size: size)
                .decoration {
                    TaskTick(form: .ring).trim(from: 0, to: state == .done ? 1 : 0).stroke(style: TaskTick.line(size))
                        .animation(.koreSmooth, value: state)
                }
                .foregroundStyle(Color(token: state == .done ? Tokens.accent : Tokens.textMuted))
        case .progress, .deferred, .cancelled, .waiting:
            Canvas { canvas, area in
                // The glyph as wide as the icons' ring, which has a margin.
                let frame = CGRect(origin: .zero, size: area).insetBy(dx: area.width * 0.08, dy: area.height * 0.08)
                func ink(_ token: UIColor) -> CGColor { Color(token: token).resolve(in: canvas.environment).cgColor }
                canvas.withCGContext { context in
                    TaskGlyph.draw(state, in: frame, accent: ink(Tokens.accent), muted: ink(Tokens.textMuted), warning: ink(Tokens.warning), context: context)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}

/// The line under a task's words: who has it, its day, its priority and
/// repeat, then what was last said, cut to the row's width.
struct TaskRowMeta: View {
    let task: TaskItem
    let context: TaskRow.Context

    /// Nothing to say under the words: no line.
    static func isEmpty(_ task: TaskItem, _ context: TaskRow.Context) -> Bool {
        !context.showsPerson && task.priority == 0 && task.repeatRule == nil && task.update == nil && day(of: task, context) == nil
    }

    /// Inside Today the day goes without saying; its time does not.
    private static func day(of task: TaskItem, _ context: TaskRow.Context) -> String? {
        guard let due = task.due else { return nil }
        return [context.showsDay ? TaskRow.dueLabel(due) : nil, task.dueTime].compactMap { $0 }.nonEmpty?.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: Tokens.space2) {
            if context.showsPerson {
                HStack(spacing: Tokens.space1 + 2) {
                    TaskAvatar(agent: task.assignee)
                    Text(TaskPerson.name(of: task.assignee)).lineLimit(1)
                }
                .fixedSize()
                .foregroundStyle(Color(token: Tokens.textSecondary))
            }
            if task.priority > 0 {
                KoreIcon(name: "Flag", size: 14)
                    .foregroundStyle(Color(token: task.priority == 2 ? Tokens.highPriority : Tokens.textSecondary))
                    .accessibilityLabel(TaskRow.priorityName(task.priority))
            }
            if let day = Self.day(of: task, context), let due = task.due {
                fact(day, icon: "Calendar")
                    .foregroundStyle(Color(token: due < Calendar.current.startOfDay(for: .now) ? Tokens.destructive : Calendar.current.isDateInToday(due) ? Tokens.accent : Tokens.textSecondary))
            }
            if let rule = task.repeatRule {
                fact(TaskRepeats.label(rule), icon: "Refresh")
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
            if let update = task.update {
                Text(TaskText.plain(update)).lineLimit(1).foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
        .font(.kore(.secondary))
    }

    /// Not a `Label`: a List row sets its icon and words in columns of its own.
    private func fact(_ words: String, icon: String) -> some View {
        HStack(spacing: Tokens.space1) {
            KoreIcon(name: icon, size: 14)
            Text(words).lineLimit(1)
        }
        .fixedSize()
    }
}

private extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}

/// The agents' tasks nobody started, in one row until it is tapped.
struct TaskFoldRow: View {
    let tasks: [TaskItem]
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Tokens.iconGap) {
                KoreIcon(name: open ? "ChevronDown" : "ChevronRight", size: 16)
                    .frame(width: Tokens.iconColumn)
                Text(open ? "Show less" : "\(tasks.count) not started")
                    .font(.kore(.secondary))
                if !open {
                    HStack(spacing: -4) {
                        ForEach(TaskPerson.agents(in: tasks).prefix(4), id: \.self) { agent in
                            TaskAvatar(agent: agent, size: 20)
                                .decoration(Circle().strokeBorder(Color(token: Tokens.surfaceApp), lineWidth: 1.5))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .padding(.horizontal, Tokens.rowPadding)
            .frame(minHeight: Tokens.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
    }
}
