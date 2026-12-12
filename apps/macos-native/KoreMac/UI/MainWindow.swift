import SwiftUI

/// The vault window: sidebar, page, inspector. The sidebar and inspector are
/// the system's own split panes (Liquid Glass on macOS 27), the page sits on
/// Kore's surface.
struct MainWindow: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var session = session
        NavigationSplitView(columnVisibility: $session.sidebarVisibility) {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 248, max: 360)
        } detail: {
            PageView(route: session.route)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(MacTokens.surface)
                .inspector(isPresented: Binding(get: { session.showsInspector && session.route.hasDetails },
                                                 set: { if session.route.hasDetails { session.showsInspector = $0 } })) {
                    Inspector(route: session.route)
                        .inspectorColumnWidth(min: 240, ideal: 288, max: 380)
                }
                .toolbar { PageToolbar() }
        }
        .sheet(isPresented: $session.showsQuickOpen) {
            QuickOpen()
                .environment(store)
                .environment(session)
        }
        .navigationTitle(session.vaultName)
    }
}

/// Back, forward, search and new note: the Tauri title bar's controls.
struct PageToolbar: ToolbarContent {
    @Environment(MacSession.self) private var session

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { session.goBack() } label: { KoreIcon(name: "ChevronLeft") }
                .help("Back  ⌘[")
                .disabled(!session.canGoBack)
            Button { session.goForward() } label: { KoreIcon(name: "ChevronRight") }
                .help("Forward  ⌘]")
                .disabled(!session.canGoForward)
        }
        ToolbarItem(placement: .principal) {
            SearchPill { session.showsQuickOpen = true }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { session.newNote() } label: { KoreIcon(name: "NotePlus") }
                .help("New note  ⌘N")
            Button { withAnimation(MacTokens.swift) { session.showsInspector.toggle() } } label: { KoreIcon(name: "PanelLeft").scaleEffect(x: -1) }
                .help("Details  ⌥⌘I")
                .disabled(!session.route.hasDetails)
        }
    }
}

/// The Mac search pill (`ui/search-pill.tsx`): a round field that opens the
/// quick switcher, its shortcut shown on the right.
struct SearchPill: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Search", size: 14)
                Text("Search notes")
                    .font(MacTokens.font(MacTokens.textSm))
                Spacer(minLength: MacTokens.space4)
                Text("⌘K")
                    .font(MacTokens.font(MacTokens.text2xs, .medium))
                    .foregroundStyle(MacTokens.textMuted)
            }
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
            .frame(width: 320, height: 30)
            .background(Capsule().fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Search  ⌘K")
    }
}

/// The page for a route.
struct PageView: View {
    let route: MacRoute

    var body: some View {
        switch route {
        case .today: DailyPage(day: Date())
        case .day(let day): DailyPage(day: day)
        case .allNotes: NotesPage(scope: .all)
        case .tasks: TasksPage()
        case .note(let path): NotePage(path: path).id(path)
        case .folder(let folder): NotesPage(scope: .folder(folder))
        case .type(let key): NotesPage(scope: .type(key))
        case .tag(let tag): NotesPage(scope: .tag(tag))
        }
    }
}
