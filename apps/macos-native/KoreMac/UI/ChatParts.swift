import SwiftUI

// The chat's visual pieces on the Mac (mock
// native-mac/chat-models-2026-12-22): the model chip and its menu with the
// effort, the open notes as pills over the field, the empty page, and the
// notes a reply changed. Text on the page, no cards. The sections come from
// the shared Chat/ModelSections.swift, so the iPhone's menu lists the same.

// MARK: Model chip and menu

extension ChatModelChoice {
    /// What the chip and the empty page call the model.
    var macName: String {
        if onDevice { return "Apple Intelligence" }
        return short
    }
}

/// The composer's model chip: the engine's mark, the model's short name, the
/// effort, ⌄. Bare until the pointer is on it; opens the model menu.
struct ChatModelChip: View {
    @Bindable var chat: ChatController
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        Button { open.toggle() } label: {
            // In a narrow pane the model's name outlasts the effort and the arrow.
            ViewThatFits(in: .horizontal) {
                face(effort: chat.effort, arrow: true)
                face(effort: nil, arrow: true)
                face(effort: nil, arrow: false)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 30)
            .background(Capsule().fill(open ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .iconHelp("Model: \(chat.model.name)")
        .accessibilityLabel("Model: \(chat.model.name)")
        .accessibilityIdentifier("chat.model")
        // Up from the page's foot; down from the empty page, which has the room.
        .popover(isPresented: $open, arrowEdge: chat.isEmpty ? .bottom : .top) {
            ChatModelPopover(chat: chat) { open = false }
        }
    }

    private func face(effort: ChatEffort?, arrow: Bool) -> some View {
        HStack(spacing: MacTokens.space2) {
            if chat.model.onDevice {
                KoreIcon(name: "Lock", size: 14).foregroundStyle(MacTokens.textSecondary)
            } else {
                ProviderMark(logo: chat.model.logo, size: 14, brand: true).foregroundStyle(MacTokens.text)
            }
            Text(chat.model.macName)
                .font(MacTokens.font(MacTokens.textSm, .medium))
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
            if let effort {
                Text(effort.shortName).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            if arrow { KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted) }
        }
    }
}

/// The models Settings shows here, each engine's under its name, the
/// on-device model, how hard the picked one thinks, and the way to Settings.
private struct ChatModelPopover: View {
    @Bindable var chat: ChatController
    let done: () -> Void
    @State private var store = AIStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(store.modelSections(current: chat.model).filter { !$0.listed.isEmpty }) { section in
                        ModelSectionHead(title: section.title, via: section.via)
                        ForEach(section.listed) { item in modelRow(item) }
                    }
                    Spacer().frame(height: MacTokens.space2)
                    row(picked: chat.model == .apple, id: "model-apple/apple", action: { pick(.apple) }) {
                        KoreIcon(name: "Lock", size: 16).foregroundStyle(MacTokens.textSecondary)
                        Text("Apple Intelligence").font(MacTokens.row).foregroundStyle(MacTokens.text)
                        Spacer(minLength: MacTokens.space2)
                        Text("Private").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
                        check(chat.model == .apple)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 440)
            .fixedSize(horizontal: false, vertical: true)
            if let effort = chat.effort {
                ModelSectionHead(title: "Effort")
                EffortPicker(levels: chat.model.efforts, effort: Binding(get: { effort }, set: { chat.effort = $0 }))
                    .padding(.horizontal, MacTokens.space1)
            }
            Spacer().frame(height: MacTokens.space2)
            row(picked: false, id: "model-manage", action: {
                done()
                MacSession.current?.openSettings(.ai)
            }) {
                KoreIcon(name: "Sliders", size: 16).foregroundStyle(MacTokens.textSecondary)
                Text("Manage models…").font(MacTokens.row).foregroundStyle(MacTokens.text)
                Spacer(minLength: 0)
            }
        }
        .menuCard(width: 340)
    }

    private func pick(_ choice: ChatModelChoice) {
        chat.model = choice
        done()
    }

    private func check(_ picked: Bool) -> some View {
        KoreIcon(name: "Check", size: 14).foregroundStyle(MacTokens.accent).opacity(picked ? 1 : 0)
    }

    private func modelRow(_ item: ModelMenuItem) -> some View {
        let picked = chat.model == item.choice
        return row(picked: picked, id: "model-\(item.choice.id)", action: { pick(item.choice) }) {
            ProviderMark(logo: item.logo, size: 16, brand: true).foregroundStyle(MacTokens.text)
            Text(item.label).font(picked ? MacTokens.font(MacTokens.textXs, .semibold) : MacTokens.row)
                .foregroundStyle(MacTokens.text).lineLimit(1)
            if item.isNew { Text("New").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted) }
            Spacer(minLength: MacTokens.space2)
            if let tier = item.tier { Text(tier.label).font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted) }
            check(picked)
        }
    }

    private func row<Content: View>(picked: Bool, id: String, action: @escaping () -> Void,
                                    @ViewBuilder _ content: () -> Content) -> some View {
        ModelMenuRow(picked: picked, action: action, content: content())
            .accessibilityIdentifier(id)
            .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// The maker over its models, and how they are reached: the menu and Settings.
struct ModelSectionHead: View {
    let title: String
    var via = ""
    var inset = MacTokens.space2

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            Text(title)
            Spacer(minLength: MacTokens.space2)
            Text(via).lineLimit(1)
        }
        .font(MacTokens.meta)
        .foregroundStyle(MacTokens.textMuted)
        .padding(.horizontal, inset)
        .padding(.top, MacTokens.space3)
        .padding(.bottom, MacTokens.space1)
    }
}

/// One row of the model menu: the surface ramp marks hover and the pick.
private struct ModelMenuRow<Content: View>: View {
    let picked: Bool
    let action: () -> Void
    let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) { content }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(picked ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .rowFocusRing()
        .onPointer { hovering = $0 }
    }
}

/// How hard the model thinks, one level per segment: the menu and Settings.
struct EffortPicker: View {
    let levels: [ChatEffort]
    @Binding var effort: ChatEffort

    var body: some View {
        SegmentedPicker(levels, selected: Binding(get: { effort.rawValue }, set: { raw in
            if let picked = ChatEffort(rawValue: raw) { effort = picked }
        }), fills: true) { $0.shortName }
            .accessibilityIdentifier("chat.effort")
    }
}

// MARK: Context over the field

/// Tells the chat which notes are open around it: they ride every message, and
/// `ChatContextPills` shows them. One for the window, not one per chat page:
/// the pages share a conversation, and one kept off screen misses changes.
struct ChatOpenNotes: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    private struct Key: Equatable {
        let paths: [String]
        let version: Int
    }

    var body: some View {
        Color.clear
            .onChange(of: Key(paths: session.chatNotePaths, version: store.notesVersion), initial: true) { _, key in
                session.chat.showOpen(key.paths.compactMap { store.note(at: $0) }, vault: store.vault)
            }
    }
}

/// The notes the next message carries: the one the chat was opened on, "In
/// this split" and the split's notes (each can be taken off), then the notes
/// added with + or @.
struct ChatContextPills: View {
    @Bindable var chat: ChatController
    @Environment(MacSession.self) private var session

    var body: some View {
        let split = Set(session.splitNotePaths)
        let beside = chat.openContext.filter { split.contains($0.path) }
        ScrollView(.horizontal) {
            HStack(spacing: MacTokens.space2) {
                ForEach(chat.openContext.filter { !split.contains($0.path) }) { note in
                    NotePill(note: note) { chat.leftOut.insert(note.path) }
                }
                if !beside.isEmpty {
                    HStack(spacing: MacTokens.space1) {
                        KoreIcon(name: "SplitRight", size: 12)
                        Text("In this split").font(MacTokens.font(MacTokens.textXs))
                    }
                    .foregroundStyle(MacTokens.textMuted)
                    .fixedSize()
                    ForEach(beside) { note in
                        NotePill(note: note) { chat.leftOut.insert(note.path) }
                    }
                }
                ForEach(chat.attached) { note in
                    NotePill(note: note) { chat.attached.removeAll { $0.path == note.path } }
                }
            }
            .padding(.horizontal, MacTokens.space1)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("chat.context")
    }
}

/// A note in the context: a small page, its title and folder, ✕ takes it off.
private struct NotePill: View {
    let note: NoteSummary
    let remove: () -> Void

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            MiniPage()
            VStack(alignment: .leading, spacing: 0) {
                Text(note.displayTitle).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
                    .accessibilityIdentifier("chat.context.note")
                let crumb = NotePlace.crumbs(note.path).joined(separator: " / ")
                if !crumb.isEmpty {
                    Text(crumb).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
                }
            }
            .lineLimit(1)
            Button(action: remove) {
                KoreIcon(name: "Close", size: 12).foregroundStyle(MacTokens.textMuted).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .iconHelp("Leave \(note.displayTitle) out")
            .accessibilityLabel("Leave \(note.displayTitle) out")
        }
        .padding(.leading, MacTokens.space1)
        .padding(.trailing, MacTokens.space1)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surfaceHover))
    }
}

/// A page in miniature: a white sheet with three lines.
private struct MiniPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach([0.75, 1.0, 0.85], id: \.self) { share in
                Capsule().fill(MacTokens.borderStrong).frame(width: 16 * share, height: 2)
            }
        }
        .frame(width: 26, height: 26)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surface))
        .decoration(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).strokeBorder(MacTokens.border))
    }
}

// MARK: Empty page

/// The greeting over a new chat's composer; in a chat opened to change a
/// page, what it asks about that page.
struct ChatGreetingLine: View {
    let page: LivePageEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Text(page.map { "What should change in \($0.name)?" } ?? ChatGreeting.line(name: ChatSettings.name))
                .font(MacTokens.font(MacTokens.textSubject, .bold))
                .foregroundStyle(MacTokens.text)
                .accessibilityIdentifier("chat.empty")
            if page != nil {
                Text("Kore tries every change on your notes before it keeps it.")
                    .font(MacTokens.row)
                    .foregroundStyle(MacTokens.textSecondary)
            }
        }
        .padding(.horizontal, MacTokens.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Ways into a new chat, as rows of text under its composer; as many as fit.
struct ChatStarters: View {
    let chat: ChatController
    let ask: (String) -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            rows(4)
            rows(2)
            Color.clear.frame(height: 0)
        }
    }

    private func rows(_ count: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(starters.prefix(count), id: \.text) { starter in
                StarterRow(text: starter.text, icon: starter.icon) { ask(starter.text) }
            }
        }
    }

    private var starters: [(text: String, icon: String)] {
        let third = chat.context.first.map { (text: "What does \($0.displayTitle) still need?", icon: "Note") }
        return [
            (text: "Summarize my week", icon: "CalendarDays"),
            (text: "What should I focus on today?", icon: "Sun"),
            third ?? (text: "What did I decide this month?", icon: "Sym-lightbulb"),
            (text: "Which follow-ups am I missing?", icon: "Flag"),
        ]
    }
}

private struct StarterRow: View {
    let text: String
    let icon: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: icon, size: 18).foregroundStyle(MacTokens.textMuted)
                Text(text).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacTokens.space4)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityIdentifier("chat.starter")
    }
}

// MARK: Reply pieces

/// A note the reply changed, as a row under it: the title opens the note,
/// the count shows what changed, Undo puts all of it back.
struct ChangedNoteRow<Line: View>: View {
    let note: ActivityRuns.ChangedNote
    let title: String
    let open: () -> Void
    let undo: () -> Void
    @ViewBuilder let line: (ToolActivity) -> Line
    @State private var hovering = false
    @State private var showsLines = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MacTokens.space3) {
                Button(action: open) {
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: "Note", size: 16).foregroundStyle(MacTokens.textMuted)
                        Text(title).font(MacTokens.font(MacTokens.textSm, .medium))
                            .foregroundStyle(hovering ? MacTokens.accent : MacTokens.text)
                        if !note.crumb.isEmpty {
                            Text(note.crumb).font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).layoutPriority(-1)
                        }
                    }
                    .lineLimit(1)
                    .contentShape(Rectangle())
                }
                .onPointer { hovering = $0 }
                .iconHelp("Open \(title)")
                .accessibilityIdentifier("chat.changed")
                Spacer(minLength: MacTokens.space2)
                Button { withAnimation(MacTokens.snappy) { showsLines.toggle() } } label: {
                    Text(note.count).foregroundStyle(MacTokens.textMuted).contentShape(Rectangle())
                }
                .accessibilityIdentifier("chat.changes")
                if note.undone {
                    Text("Undone").foregroundStyle(MacTokens.textMuted)
                } else if !note.undoable.isEmpty {
                    Button(action: undo) { Text("Undo").foregroundStyle(MacTokens.text).contentShape(Rectangle()) }
                        .accessibilityLabel("Undo changes to \(title)")
                        .accessibilityIdentifier("chat.undo")
                }
            }
            .buttonStyle(.korePlain)
            .font(MacTokens.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 32)
            if showsLines {
                VStack(alignment: .leading, spacing: 0) { ForEach(note.lines) { line($0) } }
                    .padding(.leading, MacTokens.space6)
                    .transition(.opacity)
            }
        }
    }
}
