import SwiftUI

/// An Obsidian base (`.base`) as a database page (Tauri's
/// MobileBaseDatabasePage): the base's name, its view row, then the view as
/// a table, a board or a gallery. Views, filters, sorts, grouping and shown
/// columns are written back into the `.base` file; cells edit the notes'
/// frontmatter; formula columns are read-only.
struct BaseScreen: View {
    let path: String
    /// The view a `[[X.base#View]]` link named.
    let view: String?
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @Environment(\.writeFailed) private var writeFailed
    @State private var page: BasePage?
    @State private var sheet: TypeCollection.Sheet?
    @State private var flight = TitleFlight()

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(token: Tokens.surfaceApp))
            .koreCollectionTitle(BaseFile.displayName(path), withBack: true)
            .task(id: path) {
                let page = BasePage(path: path, store: store)
                page.onFailure = writeFailed
                self.page = page
                await page.load(view: view)
            }
            .onChange(of: store.revision) { Task { await page?.load(view: nil) } }
            .onChange(of: page?.state?.current.id) { page?.run() }
    }

    @ViewBuilder private var content: some View {
        if let page, let database = page.database, let state = page.state, let type = page.type {
            ready(page, database, state, type)
        } else if page?.failed == true {
            Text("Couldn’t open this base.").font(.kore(.control)).foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.top, 80)
                .accessibilityIdentifier("base-error")
        } else {
            Color.clear
        }
    }

    private func ready(_ page: BasePage, _ database: BaseDatabase, _ state: TypeViewState, _ type: NoteType) -> some View {
        let view = state.current
        let shown = database.view.layout
        let source = page.source(database)
        let commands = TypeViewCommands(state, filter: { sheet = .options(.field($0.key)) }, failed: writeFailed)
        return PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                TypeViewBar(
                    view: view, layout: shown, properties: type.properties,
                    filters: database.view.filters.count + database.view.advanced.count,
                    viewsID: "base-views", optionsID: "base-options", commands: commands, sheet: $sheet)
                    .padding(.horizontal, Tokens.space4)
                    .padding(.top, Tokens.space2)
                    .padding(.bottom, Tokens.space2)
                Group {
                    switch shown {
                    case .table, .list:
                        TypeTable(type: type, layout: shown, lens: view, hidden: Set(state.hidden), frozen: state.frozen, source: source, commands: commands, open: open)
                    default:
                        TypeArranged(type: type, layout: shown, lens: view, hidden: Set(state.hidden), source: source, setZoom: { zoom in commands.change { $0.zoom = zoom } }, open: open)
                    }
                }
                .fliesTitles(flight, ink: Color(token: Tokens.text))
            }
        }
        .accessibilityIdentifier("base-page")
        .sheet(item: $sheet) { which in
            switch which {
            case .views:
                TypeViewsSheet(type: type, state: state, available: available(type), failed: writeFailed, show: { id in flight.change { state.show(id) } })
            case .options(let start):
                TypeViewOptionsSheet(type: type, state: state, drawn: shown, failed: writeFailed, members: source.notes, start: start)
            }
        }
    }

    /// Table, board (with a field to lane by) and gallery: what a base can hold.
    private func available(_ type: NoteType) -> [SavedView.Layout] {
        BaseDatabases.addableLayouts.filter { $0 != .board || !TypeBoardLayout.groupable(type.properties).isEmpty }
    }

    private func open(_ note: NoteSummary) {
        openNote(link: note.path, in: store)
    }
}
