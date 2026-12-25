import SwiftUI

/// Agent ink's faces (Tauri's agent-ink/away-card.tsx and the line mark of
/// line-author-shading.tsx): the "While you were away" card on today's page,
/// the mark under the lines a run wrote, and the list behind See changes.

/// What agents did since you last worked, one sentence per agent, with the
/// ways to look, to keep it all, or (for a single run) to undo it. Nothing
/// when no agent worked since.
struct AwayCard: View {
    @State private var ink = AgentInk.shared
    @State private var seeing = false
    @Environment(VaultStore.self) private var store

    var body: some View {
        let away = ink.away
        if !away.isEmpty {
            let agents = away.map(\.agent).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(spacing: Tokens.space2) {
                    HStack(spacing: -4) {
                        ForEach(agents, id: \.self) { AgentTile(agent: $0.lowercased(), size: 20) }
                    }
                    Text("While you were away · since \(Self.since(away))")
                        .font(.inter(13))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .lineLimit(1)
                }
                Text(AgentInk.summary(away).joined(separator: " "))
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.text))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Tokens.space2) {
                    InkButton(title: "See changes", icon: "History") { seeing = true }
                    InkButton(title: "Keep", icon: "CheckCircle") {
                        Haptics.selection()
                        withAnimation(.koreSnappy) { ink.keep(away.map(\.id)) }
                    }
                    if away.count == 1 {
                        InkButton(title: "Undo", icon: "Undo") {
                            withAnimation(.koreSnappy) { ink.undo(away, in: store.vault).announce() }
                        }
                    }
                }
                .padding(.top, Tokens.space1)
            }
            .padding(Tokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(token: Tokens.surfaceHover), in: RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
            .padding(.horizontal, Tokens.space4)
            .padding(.bottom, Tokens.space5)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("While you were away")
            .accessibilityIdentifier("agent-away-card")
            .sheet(isPresented: $seeing) { InkChanges(runs: away).environment(store).repaintsWithAppearance() }
            .transition(.opacity)
        }
    }

    /// "9:41 AM", or "yesterday 9:41 AM" for a run that started before today.
    static func since(_ runs: [AgentRun]) -> String {
        let start = Date(timeIntervalSince1970: Double(runs.map(\.startMs).min() ?? 0) / 1000)
        let time = DatePrefs.time(start)
        return Calendar.current.isDateInToday(start) ? time : "yesterday \(time)"
    }
}

extension InkUndo {
    /// Says what the Undo did, and what it left alone.
    @MainActor func announce() {
        Haptics.notify(left.isEmpty ? .success : .warning)
        IntentInbox.shared.notice = words
    }
}

/// A small pill on agent ink: the label and its icon, a 44 pt target.
struct InkButton: View {
    let title: String
    var icon: String?
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { KoreIcon(name: icon, size: 16) }
                Text(title).font(.inter(14, .medium))
            }
            .foregroundStyle(Color(token: Tokens.text))
            .padding(.horizontal, Tokens.space3)
            .frame(height: 32)
            .background(Color(token: selected ? Tokens.surfaceActive : Tokens.surface), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier("ink-\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }
}

/// The mark under the lines an agent run wrote in a note: who and when, and
/// Keep, Undo, Why. Why swaps the byline for the run's reasons.
struct InkMark: View {
    let run: AgentRun
    var onKeep: () -> Void
    var onUndo: () -> Void
    @State private var why = false

    var body: some View {
        HStack(spacing: Tokens.space2) {
            AgentTile(agent: run.agent.lowercased(), size: 22)
            Group {
                if why, !run.why.isEmpty {
                    Text("\u{201C}\(run.why.joined(separator: " · "))\u{201D}")
                } else {
                    Text("\(run.agent) · \(DatePrefs.time(Date(timeIntervalSince1970: Double(run.endMs) / 1000)))")
                }
            }
            .font(.inter(13))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
            // The reason takes the room Keep and Undo leave while it shows.
            if !why {
                InkButton(title: "Keep", action: onKeep).fixedSize()
                InkButton(title: "Undo", action: onUndo).fixedSize()
            }
            if !run.why.isEmpty {
                InkButton(title: "Why", selected: why) {
                    Haptics.selection()
                    withAnimation(.koreSnappy) { why.toggle() }
                }
                .fixedSize()
            }
        }
        .padding(.leading, 5)
        .padding(.trailing, Tokens.space1)
        .frame(minHeight: 36)
        .background(Color(token: Tokens.surfaceHover), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        // The room is the line's width: the mark hugs its words from the left.
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent-ink-mark")
    }
}

/// See changes: every run since you last worked, its reasons, and the notes
/// it touched (tap one to open it).
struct InkChanges: View {
    let runs: [AgentRun]
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(runs) { run in
                    Section {
                        ForEach(run.paths, id: \.self) { path in
                            Button {
                                dismiss()
                                IntentInbox.shared.openPath = path
                            } label: {
                                HStack(spacing: Tokens.space3) {
                                    KoreIcon(name: run.kind(of: path) == .added ? "NotePlus" : "Note", size: 18)
                                        .foregroundStyle(Color(token: Tokens.textMuted))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(Self.title(path, in: store))
                                            .font(.inter(16, .medium))
                                            .foregroundStyle(Color(token: Tokens.text))
                                        Text(Self.detail(run, path))
                                            .font(.inter(13))
                                            .foregroundStyle(Color(token: Tokens.textMuted))
                                    }
                                }
                                .frame(minHeight: 44)
                            }
                            .disabled(run.kind(of: path) == .deleted)
                        }
                    } header: {
                        HStack(spacing: Tokens.space2) {
                            AgentTile(agent: run.agent.lowercased(), size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(run.agent) · \(DatePrefs.time(Date(timeIntervalSince1970: Double(run.startMs) / 1000)))")
                                    .font(.inter(13, .medium))
                                    .foregroundStyle(Color(token: Tokens.textSecondary))
                                if !run.why.isEmpty {
                                    Text(run.why.joined(separator: " · "))
                                        .font(.inter(13))
                                        .foregroundStyle(Color(token: Tokens.textMuted))
                                }
                            }
                        }
                        .textCase(nil)
                    }
                }
            }
            .navigationTitle("Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// A daily note by its day ("Thursday, December 10"), others by title.
    private static func title(_ path: String, in store: VaultStore) -> String {
        if let day = store.dailyDate(of: path) {
            return DatePrefs.mobileDayTitle(day)
        }
        return store.note(at: path)?.title ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private static func detail(_ run: AgentRun, _ path: String) -> String {
        switch run.kind(of: path) {
        case .added: "Added"
        case .deleted: "Deleted"
        case .edited:
            run.addedLines(path).count == 0 ? "Edited" : "Edited · \(run.addedLines(path).count) new line\(run.addedLines(path).count == 1 ? "" : "s")"
        }
    }
}
