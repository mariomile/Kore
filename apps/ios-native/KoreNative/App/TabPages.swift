import SwiftUI

/// The three tabs' stacks, all kept alive, one on screen. Once all
/// are built its body reads neither the tab nor what is open in one, so no
/// change of those reaches the pages: `TabShown` and each stack read their own.
struct TabPages: View, Equatable {
    let tabs: OpenTabs
    let keyboard: KeyboardWatch
    /// The tabs not on screen are built once the notes are loaded, so the
    /// first frame draws only the one you see.
    let othersBuilt: Bool
    let search: OpenSearchAction

    /// `search` opens the same sheet whichever redraw of the App made it.
    static func == (old: Self, new: Self) -> Bool {
        old.tabs === new.tabs && old.keyboard === new.keyboard && old.othersBuilt == new.othersBuilt
    }

    var body: some View {
        ZStack {
            stack(.daily) { _ in TodayScreen(toToday: tabs.toToday, jump: tabs.dayJump) }
            if othersBuilt || tabs.tab == .all { stack(.all) { NoteListScreen(path: $0) } }
            if othersBuilt || tabs.tab == .tasks { stack(.tasks) { _ in TasksScreen().equatable() } }
        }
        .modifier(TabChanges(tabs: tabs))
    }

    private func stack(_ item: AppTab, @ViewBuilder root: @escaping (Binding<NavigationPath>) -> some View) -> some View {
        TabStack(item: item, tabs: tabs, root: root)
            .modifier(PulledSearch(keyboard: keyboard, search: search))
            .environment(\.tabFront, tabs.fronts[item])
            .modifier(TabShown(item: item, tabs: tabs))
    }
}

/// One tab's navigation stack. The binding to its path is made here: making
/// one reads the path, and in `TabPages` a note opened would redraw every tab.
private struct TabStack<Root: View>: View {
    let item: AppTab
    @Bindable var tabs: OpenTabs
    @ViewBuilder let root: (Binding<NavigationPath>) -> Root

    var body: some View {
        let path = $tabs[item]
        NavigationStack(path: path) {
            root(path).background(SwipeBack().frame(width: 0, height: 0))
                .pageSurface()
                .navigationDestination(for: FileRoute.self) { $0.screen.pageSurface() }
        }
        .environment(\.openNote, OpenNoteAction(push: { path.wrappedValue.append($0) }, route: { path.wrappedValue.append($0) }, stack: "\(item)"))
    }
}

/// Search pulled down from a page, off while its keyboard is up.
private struct PulledSearch: ViewModifier {
    let keyboard: KeyboardWatch
    let search: OpenSearchAction

    func body(content: Content) -> some View {
        content.environment(\.openSearch, keyboard.visible ? nil : search)
    }
}

/// A tab's pages are on screen only while it is the one picked.
private struct TabShown: ViewModifier {
    let item: AppTab
    let tabs: OpenTabs

    func body(content: Content) -> some View {
        let shown = tabs.tab == item
        content
            .opacity(shown ? 1 : 0)
            .transaction(value: shown) { if TouchProbe.still { $0.animation = nil } }
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }
}

/// What follows a change of tab or of screen.
private struct TabChanges: ViewModifier {
    let tabs: OpenTabs
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase == .background ? nil : tabs.tab, initial: true) { _, shown in
                for (item, front) in tabs.fronts { front.isFront = item == shown }
            }
            .onChange(of: tabs.tab) { _, shown in
                TouchProbe.note("tab \(shown)")
                screenChanged()
            }
            .onChange(of: AppTab.allCases.map { tabs[$0].count }) { _, counts in
                TouchProbe.note("open \(counts)")
                screenChanged()
            }
            .onAppear { TouchProbe.start() }
    }

    /// A new screen or tab always starts with the bar in place, and the blocks
    /// selected on the one left are let go: Done and their bar are for what is
    /// on screen.
    private func screenChanged() {
        BarVisibility.shared.show()
        BlockSelectionModel.shared.owner?.clear()
    }
}
