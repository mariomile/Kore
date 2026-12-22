import SwiftUI

// The chat's visual pieces on the Mac (Mario 2026-12-20, mock
// native-mac/chat-redesign-2026-12-20): the model chip and its menu, the
// split's notes as pills over the field, the empty page, and the reply's
// step glyphs and touched-note cards. The sections come from the shared
// Chat/ModelSections.swift, so the iPhone's menu lists the same models.

// MARK: Model chip and menu

extension ChatModelChoice {
    /// What the chip and the empty page call the model: an engine's own
    /// default goes by the engine's name ("Claude Code"), on-device by its own.
    var macName: String {
        if onDevice { return "Apple Intelligence" }
        if let host, model == "default" { return host.name }
        return short
    }
}

/// The composer's model chip: the engine's mark, the model's short name,
/// what it is for, ⌄. Opens the model menu.
struct ChatModelChip: View {
    @Bindable var chat: ChatController
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        Button { open.toggle() } label: {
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
                if let tier = chat.model.tier {
                    KoreIcon(name: tier.icon, size: 12).foregroundStyle(MacTokens.textMuted)
                }
                KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 30)
            .background(Capsule().fill(open ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : MacTokens.surfaceHover.opacity(0.6)))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .iconHelp("Model: \(chat.model.name)")
        .accessibilityLabel("Model: \(chat.model.name)")
        .accessibilityIdentifier("chat.model")
        .popover(isPresented: $open, arrowEdge: .top) {
            ChatModelPopover(chat: chat) { open = false }
        }
    }
}

/// Each engine's current models with its mark and what they are for, the
/// on-device model, the rest behind "Other models", and Add a provider.
private struct ChatModelPopover: View {
    @Bindable var chat: ChatController
    let done: () -> Void
    @State private var store = AIStore.shared
    @State private var showsOthers = false

    var body: some View {
        let sections = ModelSections.sections(hosts: HostEngines.all, providers: store.providers,
                                          models: { store.models(for: $0) }, current: chat.model)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    head(section.title, section.via)
                    ForEach(section.featured) { item in modelRow(item) }
                    if showsOthers, !section.others.isEmpty {
                        ForEach(section.others) { item in modelRow(item) }
                    }
                }
                Spacer().frame(height: MacTokens.space2)
                row(picked: chat.model == .apple, id: "model-apple/apple", action: { pick(.apple) }) {
                    KoreIcon(name: "Lock", size: 16).foregroundStyle(MacTokens.textSecondary)
                    Text("Apple Intelligence").font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Spacer(minLength: MacTokens.space2)
                    Text("On this Mac").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
                }
                let others = ModelSections.otherCount(sections)
                if others > 0 {
                    row(picked: false, id: "model-others", action: { withAnimation(MacTokens.snappy) { showsOthers.toggle() } }) {
                        KoreIcon(name: "Layers", size: 16).foregroundStyle(MacTokens.textSecondary)
                        Text(showsOthers ? "Fewer models" : "Other models").font(MacTokens.row).foregroundStyle(MacTokens.text)
                        Spacer(minLength: MacTokens.space2)
                        Text("\(others)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).monospacedDigit()
                        KoreIcon(name: showsOthers ? "ChevronDown" : "ChevronRight", size: 12).foregroundStyle(MacTokens.textMuted)
                    }
                }
                row(picked: false, id: "model-add", action: {
                    done()
                    MacSession.current?.openSettings(.ai)
                }) {
                    KoreIcon(name: "Plus", size: 16).foregroundStyle(MacTokens.textSecondary)
                    Text("Add a provider…").font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Spacer(minLength: 0)
                }
            }
            .padding(MacTokens.space1)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 340)
        .frame(maxHeight: 560)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func pick(_ choice: ChatModelChoice) {
        chat.model = choice
        done()
    }

    private func head(_ title: String, _ via: String) -> some View {
        HStack(spacing: MacTokens.space2) {
            Text(title)
            Spacer(minLength: MacTokens.space2)
            Text(via).lineLimit(1)
        }
        .font(MacTokens.meta)
        .foregroundStyle(MacTokens.textMuted)
        .padding(.horizontal, MacTokens.space2)
        .padding(.top, MacTokens.space3)
        .padding(.bottom, MacTokens.space1)
    }

    private func modelRow(_ item: ModelMenuItem) -> some View {
        let picked = chat.model == item.choice
        return row(picked: picked, id: "model-\(item.choice.id)", action: { pick(item.choice) }) {
            ProviderMark(logo: item.logo, size: 16, brand: true).foregroundStyle(MacTokens.text)
            Text(item.label).font(picked ? MacTokens.font(MacTokens.textXs, .semibold) : MacTokens.row)
                .foregroundStyle(MacTokens.text).lineLimit(1)
            if item.isNew { MacNewBadge() }
            Spacer(minLength: MacTokens.space2)
            if let tier = item.tier {
                HStack(spacing: MacTokens.space1) {
                    KoreIcon(name: tier.icon, size: 12)
                    Text(tier.label)
                }
                .font(MacTokens.secondary)
                .foregroundStyle(MacTokens.textMuted)
            }
            KoreIcon(name: "Check", size: 14).foregroundStyle(MacTokens.accent).opacity(picked ? 1 : 0)
        }
    }

    private func row<Content: View>(picked: Bool, id: String, action: @escaping () -> Void,
                                    @ViewBuilder _ content: () -> Content) -> some View {
        MenuRow(picked: picked, action: action, content: content())
            .accessibilityIdentifier(id)
            .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// One row of the model menu: the surface ramp marks hover and the pick.
private struct MenuRow<Content: View>: View {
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
        .onPointer { hovering = $0 }
    }
}

/// "NEW" on a model out for less than a month.
private struct MacNewBadge: View {
    var body: some View {
        Text("NEW")
            .font(MacTokens.font(MacTokens.text2xs, .semibold))
            .foregroundStyle(MacTokens.accentSoftText)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(MacTokens.accentSoft))
            .accessibilityLabel("New")
    }
}

// MARK: Context over the field

/// The notes the next message carries: "In this split" and the split's notes
/// (each can be taken off), then the notes added with + or @.
struct ChatContextPills: View {
    @Bindable var chat: ChatController

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: MacTokens.space2) {
                if !chat.splitContext.isEmpty {
                    HStack(spacing: MacTokens.space1) {
                        KoreIcon(name: "SplitRight", size: 12)
                        Text("In this split").font(MacTokens.font(MacTokens.textXs))
                    }
                    .foregroundStyle(MacTokens.textMuted)
                    .fixedSize()
                    ForEach(chat.splitContext) { note in
                        NotePill(note: note) { chat.hiddenSplit.insert(note.path) }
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
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).strokeBorder(MacTokens.border))
    }
}

// MARK: Empty page

/// A new chat: the model's mark, the greeting, what it reads, and four ways in.
struct ChatEmptyState: View {
    @Bindable var chat: ChatController
    let ask: (String) -> Void
    @Environment(VaultStore.self) private var store

    /// The page it was opened to change.
    private var page: LivePageEntry? { chat.current.page.map(store.pages.pinned) }

    var body: some View {
        VStack(spacing: MacTokens.space6) {
            VStack(spacing: MacTokens.space3) {
                Group {
                    if chat.model.onDevice {
                        KoreIcon(name: "Lock", size: 24).foregroundStyle(MacTokens.textSecondary)
                    } else {
                        ProviderMark(logo: chat.model.logo, size: 26, brand: true).foregroundStyle(MacTokens.text)
                    }
                }
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius2xl, style: .continuous).fill(MacTokens.surfaceHover))
                Text(page.map { "What should change in \($0.name)?" } ?? ChatGreeting.line(name: ChatSettings.name))
                    .font(MacTokens.font(MacTokens.text2xl, .semibold))
                    .foregroundStyle(MacTokens.text)
                Text(reads).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
            }
            if page == nil {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: MacTokens.space3)], spacing: MacTokens.space3) {
                    ForEach(starters, id: \.text) { starter in
                        StarterCard(text: starter.text, detail: starter.detail, icon: starter.icon) { ask(starter.text) }
                    }
                }
                .frame(maxWidth: 560)
            }
        }
        .padding(.horizontal, MacTokens.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("chat.empty")
    }

    private var model: String { chat.model.macName }

    private var reads: String {
        if page != nil { return "Kore tries every change on your notes before it keeps it." }
        let n = chat.context.count
        if !chat.splitContext.isEmpty { return "\(model) reads the \(n == 1 ? "note" : "\(n) notes") in this split." }
        if n > 0 { return "\(model) reads \(n == 1 ? chat.context[0].displayTitle : "\(n) notes")." }
        return "\(model) searches your notes as it answers."
    }

    private var starters: [(text: String, detail: String, icon: String)] {
        var out: [(text: String, detail: String, icon: String)] = [
            ("Summarize my week", "From your daily notes", "CalendarDays"),
            ("What should I focus on today?", "Tasks and due dates", "Sun"),
        ]
        if let note = chat.context.first {
            out.append(("What does \(note.displayTitle) still need?", chat.splitContext.isEmpty ? "From \(note.displayTitle)" : "From the notes in this split", "Note"))
        } else {
            out.append(("What did I decide this month?", "Decisions across your notes", "Sym-lightbulb"))
        }
        out.append(("Which follow-ups am I missing?", "People and meetings", "Flag"))
        return out
    }
}

private struct StarterCard: View {
    let text: String
    let detail: String
    let icon: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: icon, size: 16)
                    .foregroundStyle(MacTokens.accent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(MacTokens.surface))
                VStack(alignment: .leading, spacing: 2) {
                    Text(text).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(2).multilineTextAlignment(.leading)
                    Text(detail).font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(MacTokens.space3)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityIdentifier("chat.starter")
    }
}

// MARK: Reply pieces

/// A step's icon on a small round tile.
struct MacStepGlyph: View {
    let icon: String

    var body: some View {
        KoreIcon(name: icon, size: 12)
            .frame(width: 22, height: 22)
            .background(Circle().fill(MacTokens.surfaceHover))
    }
}

/// The notes a reply read or changed (ActivityRuns.touched), as page cards;
/// a click opens the note.
struct MacTouchedNotes: View {
    let notes: [ActivityRuns.TouchedNote]
    let open: (String) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            ForEach(notes) { note in card(note) }
        }
    }

    private func card(_ note: ActivityRuns.TouchedNote) -> some View {
        TouchedCard(title: note.title(in: store), crumb: note.crumb, edited: note.edited) { open(note.path) }
    }
}

private struct TouchedCard: View {
    let title: String
    let crumb: String
    let edited: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "Note", size: 12).foregroundStyle(MacTokens.textSecondary)
                    Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
                    Spacer(minLength: 0)
                    if edited { Text("Edited").font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.success) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    ForEach([0.9, 0.65, 0.8], id: \.self) { share in
                        Capsule().fill(MacTokens.borderStrong).frame(width: 120 * share, height: 3)
                    }
                }
                if !crumb.isEmpty {
                    Text(crumb).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                }
            }
            .padding(MacTokens.space3)
            .frame(width: 168, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .iconHelp(edited ? "Edited · open \(title)" : "Open \(title)")
        .accessibilityIdentifier("chat.touched")
    }
}
