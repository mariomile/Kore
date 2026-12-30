import SwiftUI

/// The notes that link to this one, each with every line that does. Folded at
/// the start of each session, its header line alone (Mario 2026-12-23); once
/// opened it stays open across notes until Kore quits, and so do the folds of
/// its sources.
struct BacklinksFooter: View {
    let model: NoteChromeModel
    private let folds = SessionFolds.shared
    @AppStorage("kore.backlinks.sort") private var sort = BacklinkSort.initial
    /// A long list shows its first sources, then all of them.
    @State private var showsAll = false
    /// The list sorted anew comes in as one, on a short fade.
    @State private var isSorting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let few = 5
    /// Up to this many, all of them show: "Show 1 more" takes a source's room.
    private static let most = 7

    var body: some View {
        if let unsorted = model.backlinks, !unsorted.isEmpty {
            let links = BacklinkSort.sorted(unsorted, by: sort), folded = folds.sources[model.path] ?? []
            let shown = showsAll || links.count <= Self.most ? links : Array(links.prefix(Self.few)), field = BacklinkSort.parts(sort).field
            FootSection(title: links.count == 1 ? "Incoming backlink" : "Incoming backlinks", count: links.count, isOpen: folds.backlinks) {
                model.folds(.foot) { folds.backlinks.toggle() }
            } options: {
                BacklinksOptions(sort: sort, pick: pick) { fold(links.map(\.id), !$0) }
            } rows: {
                VStack(alignment: .leading, spacing: 0) {
                    BatchedRows(items: shown, lines: { folded.contains($0.id) ? 0 : FootRow.shown(of: $0.quotes.count) }) { link in
                        SourceRow(link: link, model: model, isOpen: !folded.contains(link.id), field: field) {
                            fold([link.id], !folded.contains(link.id))
                        }
                        .equatable()
                    }
                    if shown.count < links.count {
                        FootMore(count: links.count - shown.count) { model.folds(.row) { showsAll = true } }
                    }
                }
                .opacity(isSorting ? 0 : 1)
            }
        }
    }

    private func fold(_ sources: [String], _ isFolded: Bool) {
        model.folds(.row) { folds.fold(sources, on: model.path, isFolded) }
    }

    private func pick(_ field: BacklinkSort.Field) {
        isSorting = !reduceMotion
        sort = BacklinkSort.pick(sort, field)
        DispatchQueue.main.async { withAnimation(.koreFade) { isSorting = false } }
    }
}

/// The ⋯ at the header's end: every source open or folded, then the sorts.
/// The active one shows its direction, and picking it again flips it.
private struct BacklinksOptions: View {
    let sort: String
    let pick: (BacklinkSort.Field) -> Void
    let setAll: (_ isOpen: Bool) -> Void

    var body: some View {
        let active = BacklinkSort.parts(sort)
        Menu {
            Button("Expand all") { setAll(true) }
            Button("Collapse all") { setAll(false) }
            Section("Sort by") {
                ForEach(BacklinkSort.Field.allCases, id: \.self) { field in
                    Button { pick(field) } label: {
                        if active.field == field {
                            Label(field.label, image: active.ascending ? "ArrowUp" : "ArrowDown")
                        } else {
                            Text(field.label)
                        }
                    }
                }
            }
        } label: {
            KoreIcon(name: "MoreHorizontal", size: 20)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(width: KoreLayout.target, height: KoreLayout.target)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Backlinks options")
        // The dots end where the text's column does.
        .padding(.trailing, (20 - KoreLayout.target) / 2)
    }
}

/// One source. Equal to itself while nothing it shows changes: a list that
/// grows a batch at a time, or folds one source, draws the others no more.
private struct SourceRow: View, Equatable {
    let link: Backlink
    let model: NoteChromeModel
    let isOpen: Bool
    let field: BacklinkSort.Field
    let toggle: () -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.link == b.link && a.isOpen == b.isOpen && a.field == b.field
    }

    var body: some View {
        let look = model.store?.look(of: link.note) ?? SourceLook(title: link.note.sourceTitle)
        let detail = link.detail(sortedBy: field, isDaily: look.day != nil) ?? ""
        FootRow(item: FootItem(note: link.note, look: look, detail: detail, quotes: link.quotes), isOpen: isOpen, toggle: toggle) { quote in
            model.openSource(link.note, quote?.offset)
        } grow: { change in
            model.folds(.row, change)
        }
    }
}

/// What is folded at the foot of the pages, for this session: closed at
/// launch, and one toggle moves every open page, as Kore on the Mac.
@Observable
final class SessionFolds {
    static let shared = SessionFolds()
    var backlinks = false
    var onThisDay = false
    /// The sources folded on each page: they start open.
    private(set) var sources: [String: Set<String>] = [:]

    func fold(_ sources: [String], on page: String, _ isFolded: Bool) {
        if isFolded { self.sources[page, default: []].formUnion(sources) } else { self.sources[page]?.subtract(sources) }
    }
}

/// Reads the notes that link to `path` when its page opens, and again a
/// moment after the vault changed: a link written in another note shows here
/// without closing this one. Only another path empties the list meanwhile.
struct BacklinksLoader: ViewModifier {
    let path: String
    @Binding var backlinks: [Backlink]?
    @Environment(VaultStore.self) private var store
    @State private var shownPath: String?

    func body(content: Content) -> some View {
        content.task(id: "\(path)|\(store.revision)") {
            // Every save counts as a change: one reading for a run of them.
            if shownPath == path { try? await Task.sleep(for: .seconds(1)) } else { backlinks = nil }
            guard !Task.isCancelled else { return }
            // Only its path is asked for: a day may have no file yet.
            let note = NoteSummary(path: path, title: NoteNaming.stem(path), preview: "", modified: .distantPast, folder: Vault.folder(of: path))
            await store.backlinks(to: note) { found in
                shownPath = path
                guard found != backlinks else { return }
                withAnimation(.koreSnappy) { backlinks = found }
            }
        }
    }
}
