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

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle(BaseFile.displayName(path))
            .navigationBarBackButtonHidden(true)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
                ToolbarItem(placement: .principal) {
                    Text(BaseFile.displayName(path))
                        .font(.inter(16, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                }
            }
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
            Text("Couldn’t open this base.").font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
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
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                viewBar(view: view, shown: shown, filters: database.view.filters.count + database.view.advanced.count)
                    .padding(.horizontal, Tokens.space4)
                    .padding(.top, Tokens.space2)
                    .padding(.bottom, Tokens.space2)
                switch shown {
                case .table:
                    TypeTable(type: type, lens: view, hidden: Set(state.hidden), frozen: state.frozen, source: source, open: open)
                default:
                    TypeArranged(type: type, layout: shown, lens: view, hidden: Set(state.hidden), source: source, open: open)
                }
            }
        }
        .accessibilityIdentifier("base-page")
        .sheet(item: $sheet) { which in
            switch which {
            case .views:
                TypeViewsSheet(state: state, available: available(type), failed: writeFailed)
            case .options:
                TypeViewOptionsSheet(type: type, state: state, layout: shown, failed: writeFailed, members: source.notes)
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

    private func viewBar(view: SavedView, shown: SavedView.Layout, filters: Int) -> some View {
        HStack(spacing: Tokens.space2) {
            Button {
                Haptics.selection()
                sheet = .views
            } label: {
                HStack(spacing: 6) {
                    KoreIcon(name: shown.icon, size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    Text(view.name)
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                }
                .padding(.leading, Tokens.space3)
                .padding(.trailing, 10)
                .frame(height: 36)
                .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("View: \(view.name)")
            .accessibilityIdentifier("base-views")
            Spacer(minLength: 0)
            Button {
                Haptics.selection()
                sheet = .options
            } label: {
                let lit = view.narrowed || filters > 0
                HStack(spacing: 4) {
                    KoreIcon(name: "Sliders", size: 18)
                    if filters > 0 {
                        Text("\(filters)").font(.inter(13, .semibold)).monospacedDigit()
                    }
                }
                .foregroundStyle(Color(token: lit ? Tokens.accentSoftText : Tokens.textMuted))
                .padding(.horizontal, filters == 0 ? 0 : 10)
                .frame(minWidth: 36, minHeight: 36)
                .background(Capsule().fill(Color(token: lit ? Tokens.accentSoft : Tokens.surfaceActive)))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(filters == 0 ? "View options" : "View options, \(filters) \(filters == 1 ? "filter" : "filters")")
            .accessibilityIdentifier("base-options")
        }
    }
}

