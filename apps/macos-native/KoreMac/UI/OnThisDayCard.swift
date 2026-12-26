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

    var body: some View {
        VStack(spacing: 0) {
            if !found.isEmpty {
                let items = found.items(on: day, in: store), page = store.daily.path(for: day), folded = session.foldedSources[page] ?? []
                FootSection(title: "On this day", count: items.count, isOpen: session.onThisDayOpen, id: "onThisDay.toggle") {
                    session.onThisDayOpen.toggle()
                } rows: {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            FootRow(item: item, isOpen: !folded.contains(item.id), id: "onThisDay") {
                                session.fold([item.id], on: page, !folded.contains(item.id))
                            } open: { _ in
                                // A tab of its own: today's stays (Mario 2026-12-20).
                                session.newTab(store.daily.date(of: item.id).map { .day($0) } ?? .note(item.id))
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
}
