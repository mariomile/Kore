import SwiftUI

/// What a new pane shows (Tauri's PaneLauncher, Mario 2026-12-17: "un
/// lanciatore"): a search over the vault, the main pages a click away, and
/// the notes opened last. What is picked opens in this pane.
struct PaneLauncher: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.paneID) private var pane
    @State private var query = ""
    @State private var results = FoundNotes()
    @State private var highlight = LitRow()
    /// The split is drawn: its two panes in place, this one still empty.
    @State private var opened = false

    /// Also the kinds the tab strip's + offers (NewTabPicker).
    static let picks: [(label: String, icon: String, route: MacRoute)] = [
        ("Today", "Pencil", .today), ("Chat", "Chat", .chat), ("Notes", "Note", .allNotes),
        ("Tasks", "Checklist", .tasks), ("Graph", "Graph", .graph), ("Canvases", "Layers", .canvases),
    ]
    private static let shown = 6

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }
    /// The rows are the ones for the words typed: only then does a key pick one.
    private var answered: Bool { results.words == trimmed }

    var body: some View {
        // The turn that opens a split also wraps the page beside it anew: the
        // pane shows first, what it offers the turn after.
        if opened {
            launcher
        } else {
            Color.clear.onAppear { ActionSignpost.nextTurn { opened = true } }
        }
    }

    private var launcher: some View {
        // The picks sit high in a tall pane; in a short one the gap above gives way first.
        GeometryReader { proxy in
        PageScroll {
            VStack(spacing: MacTokens.space6) {
                field
                if trimmed.isEmpty { picks }
                if !results.notes.isEmpty { list }
            }
            .panelWidth(upTo: 448)
            .padding(.horizontal, MacTokens.space8)
            .padding(.top, max(MacTokens.space12, proxy.size.height * 0.18))
            .padding(.bottom, MacTokens.space8)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
        .task(id: trimmed) { await refresh() }
    }

    private var field: some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: "Search", size: 14).foregroundStyle(MacTokens.textMuted)
            // It comes in a turn after its pane, where `@FocusState` is dropped.
            KeyField(text: $query, placeholder: "Open a note, a page or a chat…", size: MacTokens.textXs, weight: .regular,
                     accessibilityLabel: "Open in this pane",
                     submit: { if answered, let note = results.notes.indices.contains(highlight.index) ? results.notes[highlight.index] : results.notes.first { open(note) } },
                     keys: { step($0 == .down ? 1 : -1) })
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 40)
        .background(Capsule().fill(MacTokens.surfaceHover))
    }

    private var picks: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: MacTokens.space2)], spacing: MacTokens.space2) {
            ForEach(Self.picks, id: \.label) { pick in
                LauncherPick(label: pick.label, icon: pick.icon) { go(pick.route) }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(results.words.isEmpty ? "Recent" : "Notes")
                .font(MacTokens.font(MacTokens.text2xs, .medium))
                .foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space3)
                .padding(.bottom, MacTokens.space1)
            ForEach(Array(results.notes.enumerated()), id: \.element.path) { index, note in
                LauncherRow(note: note, highlighted: answered && !trimmed.isEmpty && index == highlight.index) { open(note) }
                    .onPointerMove { if $0 != nil, let row = highlight.pointed(at: index) { highlight = row } }
            }
        }
    }

    private func step(_ by: Int) {
        guard answered, !results.notes.isEmpty else { return }
        highlight.light(max(0, min(results.notes.count - 1, highlight.index + by)))
    }

    private func refresh() async {
        let q = trimmed
        highlight.light(0)
        if q.isEmpty {
            let recent = await Task.detached(priority: .userInitiated) { [notes = store.notes, opens = store.opens, limit = Self.shown] in
                RecentNotes.top(notes, opens: opens, limit: limit)
            }.value
            if !Task.isCancelled { results = FoundNotes(notes: recent) }
        } else {
            Perf.shared.begin("search_results")
            await store.lookup(q) { found in
                // A second answer (notes were being read) keeps the row picked meanwhile.
                let picked = answered && highlight.index > 0 && results.notes.indices.contains(highlight.index) ? results.notes[highlight.index].path : nil
                results = FoundNotes(words: q, notes: Array(found.prefix(Self.shown)))
                highlight.light(picked.flatMap { path in results.notes.firstIndex { $0.path == path } } ?? 0)
                ActionSignpost.afterCommit { Perf.shared.end("search_results") }
            }
        }
    }

    private func open(_ note: NoteSummary) {
        if let day = MacSession.dayFormatter.date(from: note.title) { go(.day(day)) } else { go(.note(note.path)) }
    }

    private func go(_ route: MacRoute) {
        if let pane { session.go(route, in: pane) } else { session.go(route) }
    }
}

private struct LauncherPick: View {
    let label: String
    let icon: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: MacTokens.space2) {
                KoreIcon(name: icon, size: 16)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(MacTokens.surfaceHover))
                Text(label).font(MacTokens.font(MacTokens.textXs, .medium))
            }
            .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, MacTokens.space3)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}

private struct LauncherRow: View {
    let note: NoteSummary
    let highlighted: Bool
    let action: () -> Void
    @State private var hovering = false

    private var daily: Bool { MacSession.dayFormatter.date(from: note.title) != nil }
    /// Where the note lives, quietly, after its title.
    private var folder: String {
        (note.path as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: " / ")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                KoreIcon(name: daily ? "Calendar" : "Note", size: 14).foregroundStyle(MacTokens.textMuted)
                Text(daily ? DayHeader.label(MacSession.dayFormatter.date(from: note.title) ?? .now) : note.displayTitle)
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                Text(folder)
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(highlighted || hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}
