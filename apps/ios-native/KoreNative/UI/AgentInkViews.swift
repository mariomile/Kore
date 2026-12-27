import SwiftUI

/// Agent ink's faces (Tauri's agent-ink/away-card.tsx and the line mark of
/// line-author-shading.tsx): the "While you were away" card on today's page,
/// the bar an open mark brings (AgentInkMarks), and the list behind See changes.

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
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: Tokens.space3) {
                    HStack(spacing: -4) {
                        ForEach(agents, id: \.self) { agent in
                            AgentTile(agent: agent.lowercased(), size: 24)
                                .clipShape(Circle())
                                // Side by side, each keeps its own edge.
                                .decoration(Circle().stroke(Color(token: Tokens.surface), lineWidth: 1.5))
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AgentInk.summary(away).joined(separator: " "))
                            .font(.kore(.control))
                            .foregroundStyle(Color(token: Tokens.text))
                        Text("Since \(Self.since(away)), while you were away")
                            .font(.kore(.secondary))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: Tokens.space2) {
                    InkButton(title: "See changes", look: .filled) { seeing = true }
                    InkButton(title: "Keep", look: .quiet) {
                        Haptics.selection()
                        withAnimation(.koreSnappy) { ink.keep(away.map(\.id)) }
                    }
                    if away.count == 1 {
                        InkButton(title: "Undo", look: .quiet) {
                            withAnimation(.koreSnappy) { ink.undo(away, in: store.vault).announce() }
                        }
                    }
                }
                // The buttons' 44 targets reach into the card's inset.
                .padding(.vertical, -4)
            }
            .padding(Tokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(token: Tokens.surface), in: RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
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

/// A small pill on agent ink, a 44 pt target: `line` under a line of the
/// note; on the away card `filled` is the one to look at first and `quiet`
/// only its words.
struct InkButton: View {
    enum Look {
        /// Under a line of the note; the one to look at first on a card; the others there.
        case line, filled, quiet

        var font: Font { self == .line ? .inter(14, .medium) : .kore(.control) }
        var inset: CGFloat { self == .line ? Tokens.space3 : Tokens.space4 }
        var height: CGFloat { self == .line ? 32 : 36 }
    }
    let title: String
    var look = Look.line
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(look.font)
                .foregroundStyle(Color(token: look == .quiet ? Tokens.textSecondary : Tokens.text))
                .padding(.horizontal, look.inset)
                .frame(height: look.height)
                .background(Color(token: fill), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier("ink-\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
    }

    private var fill: UIColor {
        switch look {
        case .line, .filled: selected ? Tokens.surfaceActive : Tokens.surfaceHover
        case .quiet: .clear
        }
    }
}

/// What an open mark says and does, at the page's foot: who and when, Keep and
/// Undo while its runs can still go back, and Why, which shows the reasons.
struct AgentInkBar: View {
    let open: OpenInk
    @Environment(\.tabBarClearance) private var tabBarClearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reading = false

    var body: some View {
        let block = open.block, why = block.why
        VStack(alignment: .leading, spacing: 0) {
            // The buttons go under the name where they do not fit beside it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Tokens.space3) { who(block).frame(maxWidth: .infinity, alignment: .leading); actions(block, why: why) }
                VStack(alignment: .leading, spacing: 0) { who(block).padding(.top, Tokens.space2); actions(block, why: why) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            if reading, let why {
                Text("\u{201C}\(why)\u{201D}")
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, Tokens.space2)
                    .padding(.bottom, Tokens.space2)
                    .transition(.opacity)
            }
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, Tokens.space2)
        .padding(.vertical, Tokens.space1)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent-ink-bar")
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { open.barTopMoved($0) }
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space3 + tabBarClearance)
        .transition(reduceMotion ? .opacity : .offset(y: Tokens.space6).combined(with: .opacity))
    }

    private func who(_ block: AgentBlock) -> some View {
        HStack(spacing: Tokens.space2) {
            AgentGlyph(agent: block.agent.lowercased(), size: 16, ink: Tokens.textSecondary)
            Text(block.who())
                .font(.inter(15))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineLimit(1)
                .accessibilityIdentifier("agent-ink-who")
        }
    }

    private func actions(_ block: AgentBlock, why: String?) -> some View {
        HStack(spacing: Tokens.space2) {
            if !block.runIds.isEmpty {
                InkButton(title: "Keep", action: open.keep)
                InkButton(title: "Undo", action: open.undo)
            }
            if why != nil {
                InkButton(title: "Why", selected: reading) {
                    Haptics.selection()
                    withAnimation(.koreSnappy) { reading.toggle() }
                }
            }
        }
        .fixedSize()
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
                    .listRowBackground(Color(token: Tokens.surface))
                }
            }
            .koreList()
            .navigationTitle("Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Color(token: Tokens.controlTint)) }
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
        case .added: return "Added"
        case .deleted: return "Deleted"
        case .edited:
            let added = run.addedLines(path).count
            return added == 0 ? "Edited" : "Edited · \(added) new line\(added == 1 ? "" : "s")"
        }
    }
}
