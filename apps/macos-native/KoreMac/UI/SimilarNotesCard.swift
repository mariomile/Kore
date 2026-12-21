import SwiftUI

/// "Similar notes" for the day (similar-notes-section.tsx), at the foot of
/// the daily under On this day and drawn like it (Native Mac has no right
/// sidebar): one muted header line with the fold chevron, then the notes
/// closest in meaning to what the day says, each in the link colour with its
/// folder muted beside it. Search by meaning is Apple's own model on this
/// Mac. Nothing shows while the day is empty, search by meaning is off or
/// nothing is close: an empty box would only advertise a missing feature.
/// Neighbours are found once per day page, as Tauri finds them once per
/// session, and looked for again after a save while none were found.
struct SimilarNotesCard: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("kore.mac.similarOpen") private var open = true
    @State private var found: [NoteSummary] = []
    static let limit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            if !found.isEmpty {
                head
                if open {
                    VStack(alignment: .leading, spacing: MacTokens.space1) {
                        ForEach(found) { row($0) }
                    }
                    .padding(.leading, MacTokens.space5)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("similar.content")
                }
            }
        }
        .padding(.top, found.isEmpty ? 0 : MacTokens.space8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: found.isEmpty ? "\(day.timeIntervalSince1970)-\(store.revision)" : "\(day.timeIntervalSince1970)") { await load() }
    }

    private var head: some View {
        Button { open.toggle() } label: {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "ChevronDown", size: 12)
                    .rotationEffect(.degrees(open ? 0 : -90))
                    .animation(reduceMotion ? nil : MacTokens.snappy, value: open)
                Text("Similar notes (\(found.count))")
                    .font(MacTokens.font(MacTokens.textSm))
            }
            .foregroundStyle(MacTokens.textMuted)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .accessibilityLabel("Similar notes")
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("similar.toggle")
    }

    private func row(_ note: NoteSummary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
            Button(note.displayTitle) { session.go(.note(note.path)) }
                .buttonStyle(.korePlain)
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.accent)
                .lineLimit(1)
            if !note.folder.isEmpty {
                Text(NotePlace.crumbs(note.path).joined(separator: " › "))
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(MacTokens.textMuted)
                    .lineLimit(1)
            }
        }
        .accessibilityIdentifier("similar.row")
    }

    /// The day's words as the query, its own note left out of the answer.
    private func load() async {
        guard SemanticPrefs.enabled else { found = []; return }
        let path = store.daily.path(for: day), vault = store.vault
        let words = await Task.detached(priority: .utility) { () -> String in
            guard let text = try? vault.read(path) else { return "" }
            return String(LatestDecision.plainInline(String(NoteText.splitFrontmatter(text).1)).prefix(600))
        }.value
        guard !Task.isCancelled else { return }
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { found = []; return }
        let paths = await SemanticIndex.shared.search(words, limit: Self.limit + 1)
        guard !Task.isCancelled else { return }
        found = paths.filter { $0 != path }.prefix(Self.limit).compactMap { store.note(at: $0) }
    }
}
