import SwiftUI

/// About this note, opened from the note's ••• menu: what the note is, its
/// open tasks, its latest decision, the agents that touched it this week,
/// and "Ask about this note", which opens Chat focused on it. Each section
/// hides itself when empty. Tauri's NoteAboutDrawer
/// (apps/desktop/src/mobile/note-about-drawer.tsx), in the same order.
struct NoteAboutSheet: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var tasks: [TaskItem] = []
    @State private var ticked: Set<String> = []
    @State private var decision: String?
    @State private var modified: Date?
    @State private var runs: [AgentRun] = []

    /// Rows the Agents section shows; older runs stay in the note's ink.
    static let maxAgentRows = 3

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.space5) {
                header
                if !tasks.isEmpty { tasksSection }
                if let decision { decisionSection(decision) }
                if !runs.isEmpty { agentsSection }
                askButton
            }
            .padding(.top, Tokens.space5)
            .padding(.bottom, Tokens.space6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // The sheet is the raised surface; its cards sink into the app tone.
        .presentationBackground(Color(token: Tokens.surface))
        .task { load() }
        .accessibilityIdentifier("note-about")
    }

    // MARK: Sections

    /// Icon tile, the note's name, its type and when it last changed.
    private var header: some View {
        HStack(spacing: Tokens.space3) {
            KoreIcon(name: "Note", size: 18)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: Tokens.space2 + 2, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
            VStack(alignment: .leading, spacing: 2) {
                Text(note.displayTitle)
                    .font(.inter(17, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.inter(13))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.sectionInset)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String? {
        let type = store.types(of: note.path).first.map { $0.tag.split(separator: "/").last.map(String.init) ?? $0.tag }
        let parts = [type, modified.map { Self.editedLabel($0) }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var tasksSection: some View {
        section("Tasks") {
            VStack(spacing: 0) {
                ForEach(tasks) { task in
                    TaskRow(task: task, ticked: ticked.contains(task.id)) { tick(task) } open: { dismiss() }
                }
            }
        }
    }

    private func decisionSection(_ text: String) -> some View {
        section("Latest decision") {
            Text(text)
                .font(.inter(15))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Tokens.space4)
                .padding(.vertical, Tokens.space3)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceApp)))
                .padding(.horizontal, Tokens.screenMargin)
                .textSelection(.enabled)
        }
    }

    private var agentsSection: some View {
        section("Agents") {
            VStack(alignment: .leading, spacing: Tokens.space3) {
                ForEach(runs.prefix(Self.maxAgentRows)) { run in
                    HStack(alignment: .top, spacing: Tokens.space3) {
                        AgentTile(agent: run.agent.lowercased(), size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            (Text(Self.agentName(run.agent)).font(.inter(15, .medium)).foregroundStyle(Color(token: Tokens.text))
                                + Text(" " + (run.kind(of: note.path) == .added ? "created this note" : "edited it")).font(.inter(15)).foregroundStyle(Color(token: Tokens.textSecondary)))
                            Text(Self.recency(Date(timeIntervalSince1970: Double(run.endMs) / 1000)))
                                .font(.inter(12))
                                .foregroundStyle(Color(token: Tokens.textMuted))
                            if let why = run.why.first {
                                Text("Why: \(why)")
                                    .font(.inter(13))
                                    .foregroundStyle(Color(token: Tokens.textSecondary))
                                    .padding(.top, 2)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, Tokens.sectionInset)
        }
    }

    /// A sunken pill: Chat opens on a new conversation with this note attached.
    private var askButton: some View {
        Button {
            Haptics.selection()
            let path = note.path
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                NotificationCenter.default.post(name: .koreAskAboutNote, object: path)
            }
        } label: {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: "Sparkles", size: 20).foregroundStyle(Color(token: Tokens.accent))
                Text("Ask about this note")
                    .font(.inter(16))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Tokens.space4)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceApp)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .padding(.horizontal, Tokens.screenMargin)
        .accessibilityIdentifier("ask-about-note")
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            SectionTitle(text: title).padding(.horizontal, Tokens.sectionInset)
            content()
        }
    }

    // MARK: Data

    private func load() {
        let vault = store.vault
        tasks = vault.tasks(in: note.path)
        let source = (try? vault.read(note.path)) ?? ""
        decision = LatestDecision.of(source)
        modified = (try? vault.url(for: note.path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        runs = AgentInk.shared.touches(of: note.path)
    }

    /// Ticks it in the file; the row stays, struck, until the sheet reopens.
    private func tick(_ task: TaskItem) {
        Haptics.selection()
        if ticked.contains(task.id) { ticked.remove(task.id) } else { ticked.insert(task.id) }
        Task {
            if await !store.toggle(task) { tasks = store.vault.tasks(in: note.path); ticked = [] }
        }
    }

    // MARK: Labels

    /// "edited at 14:20", "edited yesterday", "edited Mon", "edited Dec 3".
    static func editedLabel(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "edited at \(date.formatted(date: .omitted, time: .shortened))" }
        return "edited \(recency(date, now: now).replacingOccurrences(of: "Yesterday", with: "yesterday"))"
    }

    /// Tauri's formatRecencyLabel: the time today, Yesterday, the weekday
    /// within a week, else the month and day.
    static func recency(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) || calendar.isDate(date, inSameDayAs: calendar.date(byAdding: .day, value: -1, to: now) ?? now) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days < 7, days > 0 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// The slug as people say it: `claude` is Claude, `claude-code` is Claude Code.
    static func agentName(_ slug: String) -> String {
        guard slug == slug.lowercased() else { return slug }
        return slug.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

extension Notification.Name {
    /// Chat on a new conversation with the note at this path attached.
    static let koreAskAboutNote = Notification.Name("koreAskAboutNote")
}
