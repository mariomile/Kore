import SwiftUI

/// "On this day" under a daily note, drawn as the backlinks are under a note:
/// each earlier year's day with its words, the notes made that day in other
/// years and those made today. Folded it is its header line alone (Mario
/// 2026-12-20). Nothing when the vault has nothing for the day.
struct OnThisDayCard: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var found = OnThisDay()

    /// A row of the list, and the tab it opens.
    private struct Row: Identifiable {
        let id: String
        let item: FootItem
        let route: MacRoute
    }

    var body: some View {
        VStack(spacing: 0) {
            if !found.isEmpty {
                let rows = rows, page = store.daily.path(for: day), folded = session.foldedSources[page] ?? []
                FootSection(title: "On this day", count: rows.count, isOpen: session.onThisDayOpen, id: "onThisDay.toggle") {
                    session.onThisDayOpen.toggle()
                } rows: {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            FootRow(item: row.item, isOpen: !folded.contains(row.id), id: "onThisDay") {
                                session.fold([row.id], on: page, !folded.contains(row.id))
                            } open: { _ in
                                // A tab of its own: today's stays (Mario 2026-12-20).
                                session.newTab(row.route)
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("onThisDay.content")
                }
                .padding(.top, FootMetrics.top)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(day.timeIntervalSince1970)-\(store.revision)") { found = await store.onThisDay(day) }
    }

    private var rows: [Row] {
        found.years.flatMap { entry in
            let ago = Self.yearsAgo(Calendar.current.component(.year, from: day) - entry.year)
            return [earlier(entry, ago)].compactMap(\.self) + entry.made.map { made($0, "Created \(ago)") }
        } + found.made.map { made($0, "Created this day") }
    }

    /// An earlier year's day, its words under it as a reader sees them:
    /// `[label](url)` by its label, no marks.
    private func earlier(_ entry: OnThisDay.Year, _ ago: String) -> Row? {
        guard let daily = entry.daily, let then = store.daily.date(of: daily.path) else { return nil }
        let words = LatestDecision.plainInline(entry.excerpt.isEmpty ? daily.preview : entry.excerpt)
        let look = SourceLook(title: DatePrefs.weekdayYearDate(then), day: Calendar.current.component(.day, from: then))
        return Row(id: daily.path, item: FootItem(look: look, detail: ago, quotes: words.isEmpty ? [] : [.words(words)]), route: .day(then))
    }

    private func made(_ note: NoteSummary, _ detail: String) -> Row {
        Row(id: note.path, item: FootItem(look: store.look(of: note), detail: detail), route: .note(note.path))
    }

    static func yearsAgo(_ years: Int) -> String { years == 1 ? "1 year ago" : "\(years) years ago" }
}
