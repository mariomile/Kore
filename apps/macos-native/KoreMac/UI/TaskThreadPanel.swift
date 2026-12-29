import SwiftUI

/// What an opened task shows under its words: its details, what was said,
/// the notes it links, and what the user can do about it.
struct TaskThreadPanel: View {
    let task: TaskItem
    let desk: TaskDesk
    /// Every agent with a task, to hand this one to.
    let agents: [String]
    static let fieldID = "tasks.line"

    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var opened: OpenedThread?
    @State private var busy = false
    @FocusState private var onControls: Bool
    private var reply: TaskReply { desk.reply }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            if let opened {
                @Bindable var desk = desk
                TaskThreadDetails(details: opened.details)
                TaskThreadLog(comments: opened.thread.comments)
                linkRows(opened.notes)
                if reply.kind == .handOver {
                    TaskReceiverPicker(agents: agents.filter { $0 != task.assignee }, offersUser: task.assignee != nil, receiver: $desk.reply.receiver, cancel: cancel)
                }
                TaskLineField(prompt: reply.prompt(on: task), text: $desk.reply.words,
                              opens: !reply.words.isEmpty || reply.kind != .comment && reply.receiver.typed == nil,
                              ready: !busy && reply.step != nil, cancel: cancel) {
                    if let step = reply.step { run(step) }
                }
                .id(reply.kind)
                steps(opened)
            }
        }
        .padding(.top, MacTokens.space1)
        .frame(maxWidth: 480, alignment: .leading)
        .task(id: store.revision) { await load() }
        .onChange(of: onControls) { _, on in desk.onControls = on }
        .onDisappear { desk.onControls = false }
    }

    @ViewBuilder private func linkRows(_ notes: [NoteSummary]) -> some View {
        if !notes.isEmpty {
            ChipFlow(spacing: MacTokens.space2) {
                ForEach(notes) { note in
                    Button { session.go(.note(note.path)) } label: {
                        HStack(spacing: MacTokens.space2) {
                            KoreIcon(name: "Note", size: 14)
                            Text(note.displayTitle).font(MacTokens.control).foregroundStyle(MacTokens.text).lineLimit(1)
                            KoreIcon(name: "ChevronRight", size: 12)
                        }
                        .foregroundStyle(MacTokens.textSecondary)
                        .padding(.horizontal, MacTokens.space3)
                        .frame(height: MacTokens.space8)
                        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surface))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.korePlain)
                }
            }
            .focused($onControls)
        }
    }

    /// Only a task that waits for an ok can be approved or sent back.
    @ViewBuilder private func steps(_ opened: OpenedThread) -> some View {
        ChipFlow(spacing: MacTokens.space2) {
            if reply.kind != .comment {
                step("Cancel") { write(.comment) }
            } else {
                if task.waitsForApproval {
                    Button { run(.approve) } label: {
                        TaskChipLabel(title: "Approve  ⌘↩", tone: .primary)
                    }
                    .buttonStyle(.korePlain)
                    // With words typed, Return in the field sends them first.
                    .keyboardShortcut(reply.words.isEmpty ? KeyboardShortcut(.return, modifiers: .command) : nil)
                    .accessibilityLabel("Approve")
                    step("Send back") { write(.sendBack) }
                }
                step("Hand over", icon: "User") { write(.handOver) }
                step("Open note", icon: "Note") { session.go(.note(task.notePath)) }
            }
        }
        .disabled(busy)
        .focused($onControls)
        if let note = reply.kind != .comment ? reply.arrival(on: task) : task.waitsForApproval ? opened.lastStep(of: task) : nil {
            Text(note)
                .font(MacTokens.secondary)
                .foregroundStyle(MacTokens.textSecondary)
        }
    }

    private func step(_ title: String, icon: String? = nil, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            TaskChipLabel(title: title) { if let icon { KoreIcon(name: icon, size: 14) } }
        }
        .buttonStyle(.korePlain)
    }

    private func write(_ kind: TaskReply.Kind) {
        withAnimation(MacTokens.snappy) { desk.reply = TaskReply(kind, on: task, agents: agents) }
    }

    /// Esc in a field: back to the comment, then the task closes.
    private func cancel() {
        if reply.kind == .comment { desk.close() } else { write(.comment) }
    }

    /// What was typed goes only once it is in the note.
    private func run(_ step: TaskStep) {
        guard !busy else { return }
        busy = true
        desk.take(step, on: task) { busy = false }
    }

    private func load() async {
        guard let found = await store.thread(of: task), !Task.isCancelled else { return }
        opened = found
    }
}

/// Who takes the task: the user, an agent that has one, or a name typed.
private struct TaskReceiverPicker: View {
    let agents: [String]
    let offersUser: Bool
    @Binding var receiver: TaskReply.Receiver
    let cancel: () -> Void

    var body: some View {
        ChipFlow(spacing: MacTokens.space2) {
            if offersUser { chip(nil, picks: .user) }
            ForEach(agents, id: \.self) { chip($0, picks: .agent($0)) }
            Button { receiver = .typing("") } label: {
                TaskChipLabel(title: "Another agent", tone: receiver.typed == nil ? .plain : .active) { KoreIcon(name: "Bot", size: 14) }
            }
            .buttonStyle(.korePlain)
        }
        if let typed = receiver.typed {
            KeyField(text: Binding(get: { typed }, set: { receiver = .typing($0) }), placeholder: "Agent’s name", weight: .regular,
                     accessibilityLabel: "Agent’s name", cancel: cancel)
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.space8)
                .background(Capsule().fill(MacTokens.surface))
        }
    }

    private func chip(_ agent: String?, picks: TaskReply.Receiver) -> some View {
        Button { receiver = picks } label: {
            TaskChipLabel(title: TaskPerson.name(of: agent), tone: receiver == picks ? .active : .plain) { TaskAvatar(agent: agent, size: 18) }
        }
        .buttonStyle(.korePlain)
        .accessibilityAddTraits(receiver == picks ? .isSelected : [])
    }
}

private struct TaskThreadDetails: View {
    let details: [String]

    var body: some View {
        if !details.isEmpty {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                ForEach(details.enumerated(), id: \.offset) { _, detail in
                    HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                        Text("•").foregroundStyle(MacTokens.textMuted).accessibilityHidden(true)
                        Text(TaskText.plain(detail)).foregroundStyle(MacTokens.text)
                    }
                }
            }
            .font(MacTokens.row)
            .textSelection(.enabled)
        }
    }
}

/// What was said about the task, oldest first.
private struct TaskThreadLog: View {
    let comments: [TaskComment]

    var body: some View {
        if !comments.isEmpty {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                ForEach(comments.enumerated(), id: \.offset) { _, comment in
                    HStack(alignment: .top, spacing: MacTokens.space2) {
                        TaskAvatar(agent: comment.isUser ? nil : comment.by)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                                Text(TaskPerson.name(of: comment.isUser ? nil : comment.by)).font(MacTokens.font(MacTokens.textXs, .medium))
                                if let date = comment.date {
                                    Text(DatePrefs.recency(date)).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                                }
                            }
                            Text(TaskText.plain(comment.text)).font(MacTokens.row).textSelection(.enabled)
                        }
                        .foregroundStyle(MacTokens.text)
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
    let opens: Bool
    /// What is written can go.
    let ready: Bool
    let cancel: () -> Void
    let send: () -> Void

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            KeyField(text: $text, placeholder: prompt, weight: .regular, accessibilityLabel: prompt,
                     submit: { if ready { send() } }, cancel: cancel, id: TaskThreadPanel.fieldID, opens: opens, selectsAll: false)
            Button(action: send) {
                KoreIcon(name: "ArrowUp", size: 14)
                    .foregroundStyle(ready ? MacTokens.textOnAccent : MacTokens.textMuted)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(ready ? MacTokens.accentFill : MacTokens.surfaceActive))
                    .contentShape(Circle())
            }
            .buttonStyle(.korePlain)
            .disabled(!ready)
            .accessibilityLabel("Send")
        }
        .padding(.leading, MacTokens.space3)
        .padding(.trailing, MacTokens.space1)
        .frame(height: MacTokens.space8)
        .background(Capsule().fill(MacTokens.surface))
    }
}
