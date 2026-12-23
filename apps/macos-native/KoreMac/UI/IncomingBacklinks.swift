import SwiftUI

/// The notes that link to this one, each with every line that does. Folded at
/// the start of each session (Tauri #1007, Mario 2026-12-13); once opened it
/// stays open across notes until Kore quits, and so do the folds of its
/// sources.
struct IncomingBacklinks: View {
    /// The note they link to.
    let page: String
    let links: [Backlink]
    /// The sources just linked from this page.
    var fresh: Set<String> = []
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @AppStorage("kore.mac.backlinks.sort") private var sortField = "date"
    @AppStorage("kore.mac.backlinks.ascending") private var ascending = false
    /// How many sources are drawn: the first ones open in the turn of the
    /// click, in one movement; a long list adds the rest a batch a frame, so
    /// no run-loop turn lays out all of them (150 took 255 ms in one turn).
    @State private var drawn = Self.batch
    private static let batch = 12
    /// A page kept out of sight reads the choice it last showed, not the
    /// session's: opening the list on one page does not lay out the lists
    /// of every kept page (6 of them took 220 ms in the bench).
    private var open: Bool { visibility.front ? session.backlinksOpen : held }
    @State private var held = false
    /// The list sorted anew comes in as one, on a short fade.
    @State private var isSorting = false

    /// Bodies evaluated, for the bench.
    @MainActor static var bodies = 0

    /// The sort as the shared rules write it.
    private var sort: String { "\(sortField)-\(ascending ? "asc" : "desc")" }

    var body: some View {
        let _ = Self.bodies += 1
        let folded = session.foldedSources[page] ?? []
        FootSection(title: links.count == 1 ? "Incoming backlink" : "Incoming backlinks", count: links.count,
                    isOpen: open, options: options) {
            session.backlinksOpen.toggle()
        } rows: {
            Group {
                ForEach(BacklinkSort.sorted(links, by: sort).prefix(drawn)) { link in
                    SourceRow(link: link, page: page, isOpen: !folded.contains(link.id), isFresh: fresh.contains(link.id),
                              field: BacklinkSort.parts(sort).field)
                        .equatable()
                        .transition(.foldReveal)
                }
            }
            .opacity(isSorting ? 0 : 1)
        }
        .task(id: open ? links.count : -1) { await drawTheRest() }
    }

    private var options: [MenuAction] {
        let sources = links.map(\.id), active = BacklinkSort.parts(sort)
        return [
            .button("Expand all") { session.fold(sources, on: page, false) },
            .button("Collapse all") { session.fold(sources, on: page, true) },
            .divider,
            .button("Sort by", enabled: false) {},
        ] + BacklinkSort.Field.allCases.map { field in
            .button(field.label + (active.field == field ? (active.ascending ? "  ↑" : "  ↓") : "")) { pick(field) }
        }
    }

    private func pick(_ field: BacklinkSort.Field) {
        let next = BacklinkSort.parts(BacklinkSort.pick(sort, field))
        isSorting = !MacTokens.reduceMotion
        sortField = next.field.rawValue
        ascending = next.ascending
        DispatchQueue.main.async { withAnimation(MacTokens.fade) { isSorting = false } }
    }

    /// The sources past the first batch, one batch a frame while the list is open.
    private func drawTheRest() async {
        if visibility.front { held = session.backlinksOpen }
        guard open else { drawn = Self.batch; return }
        while drawn < links.count {
            try? await Task.sleep(for: .milliseconds(16))
            if Task.isCancelled || !open { return }
            drawn += Self.batch
        }
    }
}

/// One source. Equal to itself while nothing it shows changes: a list that
/// grows a batch at a time, or folds one source, draws the others no more.
private struct SourceRow: View, Equatable {
    let link: Backlink
    let page: String
    let isOpen: Bool
    let isFresh: Bool
    let field: BacklinkSort.Field
    @Environment(MacSession.self) private var session

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.link == b.link && a.isOpen == b.isOpen && a.isFresh == b.isFresh && a.field == b.field
    }

    var body: some View {
        let look = session.look(of: link.note)
        let detail = link.detail(sortedBy: field, isDaily: look.day != nil)
        let shown = (field == .mentions ? [detail] : [look.kind, detail]).compactMap(\.self).joined(separator: " · ")
        FootRow(item: FootItem(note: link.note, look: look, detail: shown, quotes: link.quotes), isOpen: isOpen, isFresh: isFresh) {
            session.fold([link.id], on: page, isOpen)
        } open: { quote in
            session.show(link.note.path, at: quote?.offset)
        }
    }
}
