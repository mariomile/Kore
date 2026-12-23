import SwiftUI

/// The three tabs' stacks, all kept alive, one on screen. Its body reads
/// nothing that changes with the tab or with what is open in one, so neither
/// reaches the pages: `TabShown` and each stack read their own.
struct TabPages: View, Equatable {
    let tabs: OpenTabs
    let keyboard: KeyboardWatch
    /// The tabs not on screen are built once the notes are loaded, so the
    /// first frame draws only the one you see.
    let othersBuilt: Bool
    let search: OpenSearchAction
    @State private var fronts = Dictionary(uniqueKeysWithValues: AppTab.allCases.map { ($0, TabFront()) })

    /// `search` opens the same sheet whichever redraw of the App made it.
    static func == (a: Self, b: Self) -> Bool {
        a.tabs === b.tabs && a.keyboard === b.keyboard && a.othersBuilt == b.othersBuilt
    }

    var body: some View {
        @Bindable var tabs = tabs
        ZStack {
            stack(.daily, path: $tabs.daily) { TodayScreen(toToday: tabs.toToday, jump: tabs.dayJump) }
            if othersBuilt || tabs.tab == .all { stack(.all, path: $tabs.all) { NoteListScreen(path: $tabs.all) } }
            if othersBuilt || tabs.tab == .tasks { stack(.tasks, path: $tabs.tasks) { TasksScreen().equatable() } }
        }
        .modifier(TabChanges(tabs: tabs, fronts: fronts))
    }

    private func stack(_ item: AppTab, path: Binding<NavigationPath>, @ViewBuilder root: @escaping () -> some View) -> some View {
        TabStack(item: item, path: path, keyboard: keyboard, search: search, root: root)
            .environment(\.tabFront, fronts[item])
            .modifier(TabShown(item: item, tabs: tabs))
    }
}

/// One tab's navigation stack.
private struct TabStack<Root: View>: View {
    let item: AppTab
    let path: Binding<NavigationPath>
    let keyboard: KeyboardWatch
    let search: OpenSearchAction
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: path) {
            root().background(SwipeBack().frame(width: 0, height: 0))
                .pageSurface()
                .navigationDestination(for: FileRoute.self) { $0.screen.pageSurface() }
        }
        .environment(\.openNote, OpenNoteAction(push: { path.wrappedValue.append($0) }, route: { path.wrappedValue.append($0) }, stack: "\(item)"))
        .environment(\.openSearch, keyboard.visible ? nil : search)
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
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }
}

/// What follows a change of tab or of screen.
private struct TabChanges: ViewModifier {
    let tabs: OpenTabs
    let fronts: [AppTab: TabFront]
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase == .background ? nil : tabs.tab, initial: true) { _, shown in
                for (item, front) in fronts { front.isFront = item == shown }
            }
            // A new screen or tab always starts with the bar in place.
            .onChange(of: tabs.tab) { BarVisibility.shared.show() }
            .onChange(of: tabs.all.count) { BarVisibility.shared.show() }
            .onChange(of: tabs.daily.count) { BarVisibility.shared.show() }
            .onChange(of: tabs.tasks.count) { BarVisibility.shared.show() }
    }
}
