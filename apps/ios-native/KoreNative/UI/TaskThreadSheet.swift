import SwiftUI

/// A task shared with an agent, opened: its details, what was said, the
/// notes it links, and what the user can do about it. Its words and dates
/// are edited in the other sheet (`edit`).
struct TaskThreadSheet: View {
    let task: TaskItem
    /// Every agent with a task, to hand this one to.
    let agents: [String]
    let take: (TaskStep) async -> TaskBatch
    let edit: () -> Void
    let openNote: (NoteSummary) -> Void

    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var opened: OpenedThread?
    @State private var reply = TaskReply()
    @State private var busy = false
    /// The last step was refused for what is under the task, which is new.
    @State private var changed = false

    var body: some View {
        KoreSheet(title: "Task", leading: ("Edit", edit)) {
            VStack(alignment: .leading, spacing: Tokens.space4) {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.iconGap) {
                    TaskMark(state: task.state).onFirstTextLine(capHeight: Tokens.inter(17, .semibold).capHeight)
                    Text(task.words.isEmpty ? "Untitled task" : task.words)
                        .font(.inter(17, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                        .accessibilityAddTraits(.isHeader)
                }
                facts
                if let opened {
                    TaskThreadDetails(details: opened.details)
                    TaskThreadLog(comments: opened.thread.comments)
                    linkRows(opened.notes)
                    if reply.kind == .handOver { TaskReceiverPicker(agents: agents.filter { $0 != task.assignee }, offersUser: task.assignee != nil, receiver: $reply.receiver) }
                    TaskLineField(prompt: reply.prompt(on: task), text: $reply.words, focuses: reply.kind != .comment && reply.receiver.typed == nil, ready: !busy && reply.step != nil) {
                        if let step = reply.step { run(step) }
                    }
                    .id(reply.kind)
                    if reply.kind == .comment { steps(opened) } else {
                        VStack(alignment: .leading, spacing: Tokens.space2) {
                            KorePill(title: "Cancel") { write(.comment) }
                            if let arrival = reply.arrival(on: task) { note(arrival) }
                        }
                    }
                }
            }
            .padding(.top, Tokens.space2)
        }
        // A page to read: the list and the tab bar never show through it.
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .task { await load() }
    }

    /// Who has it, its day, its note.
    private var facts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.space2) {
                Button { write(reply.kind == .handOver ? .comment : .handOver) } label: {
                    KorePillLabel(title: TaskPerson.name(of: task.assignee), leading: AnyView(TaskAvatar(agent: task.assignee, size: 20)),
                                  kind: .chip(active: reply.kind == .handOver), menu: true)
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Hand over, \(TaskPerson.name(of: task.assignee)) has it")
                if let due = task.due {
                    KorePill(title: ([TaskRow.dueLabel(due)] + [task.dueTime].compactMap { $0 }).joined(separator: " · "), icon: "Calendar", action: edit)
                }
                KorePill(title: TasksScreen.heading(task.noteTitle), icon: "Note") { open(store.note(for: task)) }
            }
        }
        .scrollClipDisabled()
    }

    @ViewBuilder private func linkRows(_ notes: [NoteSummary]) -> some View {
        if !notes.isEmpty {
            KoreCard {
                ForEach(notes) { note in
                    Button { open(note) } label: {
                        KoreRow(glyph: "Note", title: note.displayTitle, accessory: .chevron).padding(.horizontal, Tokens.rowPadding)
                    }
                    .buttonStyle(KorePressStyle())
                }
            }
        }
    }

    /// Only a task that waits for an ok can be approved or sent back.
    @ViewBuilder private func steps(_ opened: OpenedThread) -> some View {
        if task.waitsForApproval {
            VStack(alignment: .trailing, spacing: Tokens.space2) {
                HStack(spacing: Tokens.space2) {
                    Spacer(minLength: 0)
                    KorePill(title: "Send back") { write(.sendBack) }
                    KorePill(title: "Approve", kind: .primary) { run(.approve(seen: opened.thread)) }
                }
                .disabled(busy)
                if let step = opened.lastStep(of: task) { note(step) }
                if changed { note("This changed meanwhile. Read it again before you approve it.") }
            }
        }
    }

    /// What follows from the step above it.
    private func note(_ words: String) -> some View {
        Text(words)
            .font(.kore(.secondary))
            .foregroundStyle(Color(token: Tokens.textMuted))
    }

    private func write(_ kind: TaskReply.Kind) {
        withAnimation(.koreSnappy) { reply = TaskReply(kind, on: task, agents: agents) }
    }

    /// A comment stays on the sheet; any other step ends with it. One the
    /// note refused shows what it says now, or closes when the task is gone.
    private func run(_ step: TaskStep) {
        guard !busy else { return }
        busy = true
        Task {
            let batch = await take(step)
            if batch.failed == 0 {
                guard case .comment = step else { return dismiss() }
                reply.words = ""
            }
            await load()
            changed = batch.isStale
            busy = false
        }
    }

    private func load() async {
        guard let found = await store.thread(of: task) else { return dismiss() }
        withAnimation(.koreSnappy) { opened = found }
    }

    private func open(_ note: NoteSummary) {
        dismiss()
        openNote(note)
    }
}

extension TaskStep {
    /// The notice's icon.
    var icon: String {
        switch self {
        case .approve, .comment: "CheckCircle"
        case .sendBack: "Undo"
        case .handOver: "User"
        }
    }
}

private struct TaskReceiverPicker: View {
    let agents: [String]
    let offersUser: Bool
    @Binding var receiver: TaskReply.Receiver
    @FocusState private var naming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space2) {
                    if offersUser { chip(nil, picks: .user) }
                    ForEach(agents, id: \.self) { chip($0, picks: .agent($0)) }
                    KorePill(title: "Another agent", icon: "Bot", kind: .chip(active: receiver.typed != nil)) {
                        withAnimation(.koreSnappy) { receiver = .typing("") }
                    }
                }
            }
            .scrollClipDisabled()
            if let typed = receiver.typed {
                TextField("Agent’s name", text: Binding(get: { typed }, set: { receiver = .typing($0) }))
                    .font(.kore(.control))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($naming)
                    .onAppear { naming = true }
                    .padding(.horizontal, Tokens.space4)
                    .frame(minHeight: KoreLayout.target)
                    .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
            }
        }
    }

    private func chip(_ agent: String?, picks: TaskReply.Receiver) -> some View {
        Button { withAnimation(.koreSnappy) { receiver = picks } } label: {
            KorePillLabel(title: TaskPerson.name(of: agent), leading: AnyView(TaskAvatar(agent: agent, size: 20)), kind: .chip(active: receiver == picks))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(receiver == picks ? .isSelected : [])
    }
}

private struct TaskThreadDetails: View {
    let details: [String]

    var body: some View {
        if !details.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.space1) {
                ForEach(details.enumerated(), id: \.offset) { _, detail in
                    HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                        Text("•").foregroundStyle(Color(token: Tokens.textMuted)).accessibilityHidden(true)
                        Text(TaskText.plain(detail)).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                }
            }
            .font(.kore(.control))
            .textSelection(.enabled)
        }
    }
}

/// What was said about the task, oldest first.
private struct TaskThreadLog: View {
    let comments: [TaskComment]

    var body: some View {
        if !comments.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.space3) {
                ForEach(comments.enumerated(), id: \.offset) { _, comment in
                    HStack(alignment: .top, spacing: Tokens.iconGap) {
                        TaskAvatar(agent: comment.isUser ? nil : comment.by, size: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                                Text(TaskPerson.name(of: comment.isUser ? nil : comment.by))
                                    .font(.kore(.secondary, .semibold))
                                    .foregroundStyle(Color(token: Tokens.text))
                                if let date = comment.date {
                                    Text(DatePrefs.recency(date)).font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                                }
                            }
                            Text(TaskText.plain(comment.text))
                                .font(.kore(.control))
                                .foregroundStyle(Color(token: Tokens.textSecondary))
                                .textSelection(.enabled)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// One line to write, sent with Return or its arrow.
private struct TaskLineField: View {
    let prompt: String
    @Binding var text: String
    /// Takes the keyboard as it appears.
    let focuses: Bool
    /// What is written can go.
    let ready: Bool
    let send: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: Tokens.space2) {
            TextField(prompt, text: $text, axis: .vertical)
                .lineLimit(1...4)
                .font(.kore(.control))
                .foregroundStyle(Color(token: Tokens.text))
                .submitLabel(.send)
                .focused($focused)
                .onChange(of: text) { old, new in
                    guard new.contains("\n") else { return }
                    // Return types one; a paste brings its own, and stays to be read.
                    let isReturn = new.count == old.count + 1
                    text = new.replacingOccurrences(of: "\n", with: isReturn ? "" : " ")
                    if isReturn, ready { send() }
                }
                .padding(.vertical, Tokens.space3)
                .accessibilityIdentifier("task-line")
            Button(action: send) {
                KoreIcon(name: "ArrowUp", size: 18)
                    .foregroundStyle(Color(token: ready ? Tokens.textOnAccent : Tokens.textMuted))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color(token: ready ? Tokens.accentFill : Tokens.surfaceActive)))
                    .frame(width: KoreLayout.target, height: KoreLayout.target)
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!ready)
            .accessibilityLabel("Send")
        }
        .padding(.leading, Tokens.space4)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        .onAppear { if focuses { focused = true } }
    }
}
