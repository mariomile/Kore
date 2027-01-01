import AppKit
import SwiftUI

/// The vault window, laid out as Tauri's workspace (workspace-content.tsx):
/// the sidebar sits on the sunken app ground, the page is a rounded card
/// beside it, and the tab strip runs above the page on the title bar's 44 pt
/// line, the traffic lights centred on it. There is no right sidebar (Mario
/// 2026-12-18, "niente sidebar, solo split"): a page's details live in the
/// page, its actions in its pane's ••• menu, and anything beside it in a split.
struct MainWindow: View {
    @Environment(MacSession.self) private var session

    var body: some View { Columns(session: session) }
}

/// The window's columns. The layout below is always the one of the state
/// asked for; what moves from one to the other are layers (ColumnGlide.swift).
private struct Columns: View {
    let session: MacSession
    @AppStorage(MacLook.key) private var look = MacLook.standard

    private var sideWidth: CGFloat { session.sideColumn }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: sideWidth)
            TabPages()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // A tab just closed: Reopen, over the foot of the page it left.
                .overlay(alignment: .bottom) {
                    // The springs belong to the pill alone: on the page they
                    // would animate whatever else the same change moves (a
                    // tab closed sets Reopen and swaps the page in one turn).
                    ZStack {
                        if let closed = session.justClosed {
                            ReopenPill(closed: closed)
                                .padding(.bottom, MacTokens.space5)
                                .id(closed.id)
                        } else if let bar = session.actionBar {
                            bar.view
                                .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
                                .padding(.bottom, MacTokens.space5)
                                .id(bar.id)
                                .transition(MacTokens.reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                        } else if let notice = session.notice, !session.showsSettings {
                            NoticePill(notice: notice)
                                .padding(.bottom, MacTokens.space5)
                                .id(notice.id)
                        }
                    }
                    .animation(MacTokens.snappy, value: session.justClosed)
                    .animation(MacTokens.snappy, value: session.notice)
                    .animation(MacTokens.snappy, value: session.actionBar?.id)
                    // A notice can slide in with no input behind it (a save, a
                    // sync): the pace is held for its spring too.
                    .onChange(of: session.notice) { FrameMeter.shared.hold(for: FrameMeter.afterInput) }
                }
                .modifier(CardLift())
                .padding(.leading, look.gutter)
                .padding(.bottom, look.gutter)
                .frame(minWidth: 360)
                // Tabs in the sidebar leave the title bar's line to the
                // sidebar alone (Tauri #926): the card rises to the gutter
                // (Flat's page, which has none, to the window's top), and
                // holds there with the sidebar closed: the toggle and arrows
                // stay by the lights, on its corner (`clearsWindowControls`).
                .padding(.top, session.tabsInSidebar ? look.gutter : MacTokens.titleBar)
                .animation(MacTokens.reduceMotion ? nil : MacTokens.glide, value: session.tabsInSidebar)
        }
        .overlay {
            if look == .flat { FlatLines(side: sideWidth, open: session.showsSidebar) }
        }
        .overlay(alignment: .leading) { SideColumn().padding(.top, MacTokens.titleBar) }
        .padding(.trailing, look.gutter)
        // The same band owns the controls in both tab placements.
        .overlay(alignment: .top) {
            HStack(spacing: MacTokens.space2) {
                TabStrip()
            }
            .padding(.leading, TabStrip.lead)
            .padding(.trailing, MacTokens.space4)
            .frame(height: MacTokens.titleBar)
            .restsWhileWriting()
        }
        .background {
            if look == .flat { FlatPage(side: sideWidth, open: session.showsSidebar) }
        }
        .background(WindowGround())
        .ignoresSafeArea(.container, edges: .top)
        .background(TrafficLights(lineHeight: MacTokens.titleBar))
        .overlay {
            if session.showsQuickOpen {
                QuickOpen()
                    .transition(.opacity)
            }
        }
        .animation(MacTokens.smooth, value: session.showsQuickOpen)
        .koreDialog(isPresented: Bindable(session).showsWhatsNew) { WhatsNewSheet() }
        .koreDialog(isPresented: Bindable(session).showsShortcuts) { ShortcutsSheet() }
        .koreDialog(item: Bindable(session).editingType) { MacTypeEditor(editing: $0) }
        .koreDialog(item: Bindable(session).showing) { ShowInNoteDialog(shown: $0) }
        .koreDialog(isPresented: Bindable(session).opensFromGitHub) { OpenFromGitHubDialog() }
        .koreDialog(isPresented: Bindable(session).namesCanvas) { NewCanvasDialog() }
        .koreDialog(item: Bindable(session).configuringCollection) { ConfigureCollectionDialog(note: $0) }
        .koreDialog(item: Bindable(session).renamingTag) { TagRenameSheet(tag: $0.tag) }
        .koreDialog(item: Bindable(session).replacing) { VaultReplaceSheet(seed: $0.seed) }
        .koreDialog(item: Bindable(session).approving) { AgentApprovalDialog(link: $0).id($0.id) }
        .modifier(WindowTitle())
    }
}

/// The sidebar and its collapsed strip. Both stay built: opening shows a
/// column that is already there, and closing has something to move. Closed,
/// the sidebar comes out over the page and goes back (`SidebarPeek`) with the
/// page's layout untouched.
private struct SideColumn: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        let isInSight = session.sidebarInSight
        // Where the sidebar's leading edge is: the window's, or its whole width before it.
        let lead = isInSight ? 0 : -session.sidebarWidth
        ZStack(alignment: .leading) {
            // In its place, never moving.
            GlideLayer(lead: 0, open: isInSight, takesPointer: !isInSight, fade: .strip) { SidePart(open: false) { CollapsedRail() } }
                .frame(width: CollapsedRail.width)
            // One piece, its whole width out of the window's edge.
            GlideLayer(lead: lead, open: isInSight, takesPointer: isInSight) { SidePart(open: true) { Sidebar().background { SidebarFloor() } } }
                .frame(width: session.sidebarWidth)
                .offset(x: lead)
            SidebarResizeHandle(edge: isInSight ? session.sidebarWidth : session.sideColumn)
        }
        .onChange(of: Place(session)) { old, new in
            // A tab closed from the sidebar leaves it there for the next one.
            if new.tabs >= old.tabs { session.sidebarPeek.hide() }
        }
        .onChange(of: session.keysAreCovered) { if session.keysAreCovered { session.sidebarPeek.hide() } }
    }

    /// What the window shows.
    private struct Place: Equatable {
        let tab: MacTab.ID, route: MacRoute, tabs: Int

        @MainActor init(_ session: MacSession) {
            tab = session.tabs[session.active].id
            route = session.route
            tabs = session.tabs.count
        }
    }
}

/// The window goes by the page in front, in the Window menu and Mission
/// Control. The pages behind it stay alive, so none of them names the window.
private struct WindowTitle: ViewModifier {
    @Environment(MacSession.self) private var session

    func body(content: Content) -> some View { content.navigationTitle(session.title(of: session.route)) }
}

/// The sidebar or its strip, in a hosting view of its own: VoiceOver passes
/// by the one out of sight.
private struct SidePart<Content: View>: View {
    /// The state of the column this one is for.
    let open: Bool
    @ViewBuilder let content: Content
    @Environment(MacSession.self) private var session

    var body: some View {
        content
            // From the leading edge: anything too wide runs under the page,
            // and never pushes the column out of the window.
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityHidden(session.sidebarInSight != open)
    }
}

extension MacSession {
    /// The room the sidebar column takes in the layout, open or collapsed.
    var sideColumn: CGFloat { showsSidebar ? sidebarWidth : CollapsedRail.width }
}

extension MacRoute {
    /// The width a page centres its text in, for the pages that read as a
    /// document; nil for the ones that fill the card from its leading edge.
    @MainActor var readingColumn: CGFloat? {
        switch self {
        case .note, .today, .day: MacAppearance.fullWidth ? nil : MacTokens.readingWidth + 2 * MacTokens.pageGutter
        case .chat: MacTokens.readingWidth + 2 * MacTokens.pageGutter
        default: nil
        }
    }
}

/// Puts the traffic lights on the title bar's 44 pt line, centred on it and
/// 23 pt apart, the first one flush with the sidebar's icons below it.
/// AppKit lays them out again on every resize, whenever the window's title
/// changes (each note opened) and when the look goes light or dark, so they
/// are moved back each time they move.
struct TrafficLights: NSViewRepresentable {
    let lineHeight: CGFloat

    func makeNSView(context: Context) -> NSView { Placer(lineHeight: lineHeight) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Placer: NSView {
        let lineHeight: CGFloat
        private var observers: [NSObjectProtocol] = []
        /// `place` is moving them: its own moves are not AppKit's.
        private var placing = false
        /// On its way into full screen or there: macOS lays the title bar out
        /// itself then, in a window of its own, and moving it back starts a
        /// fight neither side ends.
        private var fullScreen = false

        init(lineHeight: CGFloat) {
            self.lineHeight = lineHeight
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            fullScreen = window.styleMask.contains(.fullScreen)
            for (name, value) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.didExitFullScreenNotification, false)] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.fullScreen = value
                        self?.place()
                    }
                })
            }
            for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                })
            }
            // The button, and the bar it sits in: a change between light and
            // dark puts back the bar alone, the buttons along with it.
            if let close = window.standardWindowButton(.closeButton) {
                for view in [close, close.superview?.superview].compactMap({ $0 }) {
                    view.postsFrameChangedNotifications = true
                    observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: nil) { [weak self] _ in
                        MainActor.assumeIsolated {
                            guard let self, !self.placing else { return }
                            // At once, so the wrong place is never drawn, and once
                            // more when AppKit has finished with the other two.
                            self.place()
                            DispatchQueue.main.async { [weak self] in self?.place() }
                        }
                    })
                }
            }
            DispatchQueue.main.async { self.place() }
        }

        func place() {
            guard !fullScreen else { return }
            placing = true
            defer { placing = false }
            guard let window, let close = window.standardWindowButton(.closeButton),
                  let bar = close.superview?.superview else { return }
            var frame = bar.frame
            frame.size.height = lineHeight
            frame.origin.y = window.frame.height - lineHeight
            bar.frame = frame
            for (i, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.setFrameOrigin(NSPoint(x: MacTokens.space4 + CGFloat(i) * 23 - (button.frame.width - 14) / 2,
                                              y: (lineHeight - button.frame.height) / 2))
            }
        }
    }
}

/// The page for a route.
/// The pages of the last few tabs stay built, only the front one shown: a
/// tab switch flips which one is visible instead of building its page
/// again (Tauri keeps its recent tabs mounted the same way). The pages a tab
/// just left stay built too, so Back, Forward and a return to Daily or All
/// notes show a page that is already there, scrolled where it was.
private struct TabPages: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    /// Most recent first; the tabs whose pages are kept.
    @State private var kept: [MacTab.ID] = []
    @AppStorage(MacLook.key) private var look = MacLook.standard
    private static let keep = 4

    var body: some View {
        let tab = session.tabs[session.active]
        let pages = session.tabs
            .filter { $0.id == tab.id || kept.contains($0.id) }
            .flatMap(\.shownPages)
        KeptPages(pages: pages, front: tab.shownPages, tree: tab.tiles,
                  focus: tab.focus, isSplit: tab.isSplit, lead: session.sideColumn, sideOpen: session.showsSidebar,
                  column: tab.isSplit ? nil : session.route.readingColumn, look: look, departures: session.departures, session: session, store: store)
            .onChange(of: tab.id, initial: true) { old, id in
                kept = Array(([id] + kept.filter { $0 != id && session.tabs.map(\.id).contains($0) }).prefix(Self.keep))
            }
            .onChange(of: session.route) { session.agents.routeChanged() }
            .background { ChatOpenNotes() }
    }
}

extension MacTab {
    /// The page each pane on screen shows.
    var shownPages: [KeptPage] {
        shown.compactMap { id in pane(id).map { KeptPage(tab: self.id, pane: id, route: $0.route) } }
    }
}

extension MacRoute {
    /// A page whose first build is long enough to hold the frame it is asked
    /// for in: the sidebar and the tabs answer at once, the page comes the turn after.
    var buildsNextTurn: Bool {
        switch self {
        case .allNotes, .tag, .folder, .graph: true
        default: false
        }
    }
}

/// A page: one route in one pane of one tab.
struct KeptPage: Hashable {
    let tab: MacTab.ID
    let pane: MacPane.ID
    let route: MacRoute

    /// Every part of the vault's map is one page, which goes from one to the
    /// next by itself (`GraphPage`).
    init(tab: MacTab.ID, pane: MacPane.ID, route: MacRoute) {
        self.tab = tab
        self.pane = pane
        self.route = if case .graphPart = route { .graph } else { route }
    }

    /// Where its pane is: the page, or the part of the map the page has open.
    @MainActor func place(in session: MacSession) -> MacRoute {
        guard route == .graph, case .graphPart(let part) = session.route(in: pane) else { return route }
        return .graphPart(part)
    }
}

/// Whether a kept page is the one on screen. Pages read it to hold work
/// that only matters while they are seen (the graph's layout), and pick it
/// up again when they come back to the front.
@Observable final class PageVisibility {
    var front: Bool
    /// The one in use: alone on screen, or in the split's focused pane.
    var inUse: Bool
    /// Its tab is split: the pane carries a close button and a menu with more.
    var split = false
    /// Its pane has the focus among the split's.
    var focused = false
    init(front: Bool) {
        self.front = front
        inUse = front
    }
}

extension EnvironmentValues {
    @Entry var pageVisibility = PageVisibility(front: true)
}

/// The kept pages, each in its own hosting view, only the front tab's in the
/// window: a page out of the window takes no part in SwiftUI's updates
/// (an accent change or a vault edit re-renders the pages on screen, not all
/// the kept ones) nor in AppKit's layout and display, and a page change to a
/// kept page puts its view back with its graph already built. The swap runs
/// with layer actions off, so it is never animated. The one exception is a
/// live page left moments ago (`PaneBox.staysInWindow`). A split tab's panes are
/// tiled by `PaneArea`, each in a card of its own (`PaneBox.Shape`).
private struct KeptPages: NSViewRepresentable {
    /// The current page of each pane of each kept tab, which always stay built.
    let pages: [KeptPage]
    /// The front tab's pages on screen.
    let front: [KeptPage]
    /// How they tile; nil for one page filling the card.
    let tree: PaneTree?
    let focus: MacPane.ID
    /// A zoomed pane still needs its split menu even when it fills the window.
    let isSplit: Bool
    /// The room the sidebar column takes before the card, and the front page's reading column (`PageCard`).
    let lead: CGFloat
    let sideOpen: Bool
    let column: CGFloat?
    let look: MacLook
    /// `MacSession.departures`.
    let departures: [Departure]
    let session: MacSession
    let store: VaultStore
    /// Pages a pane has left that stay built, most recent first.
    private static let left = 6

    @MainActor final class Coordinator {
        final class Host {
            let box: PaneBox
            let visibility: PageVisibility
            init(box: PaneBox, visibility: PageVisibility) {
                self.box = box
                self.visibility = visibility
            }
        }
        var hosts: [KeptPage: Host] = [:]
        /// The pages panes have left, most recent first.
        var recent: [KeptPage] = []
        var front: [KeptPage] = []
        /// Lends the focused page and the one Back or Forward leads to to a swipe.
        let stage = SwipeStage()
        /// Puts the pages asked for last on screen; nil once done.
        var swap: (() -> Void)?
        /// `swap` waits for the turn after this one.
        private var waiting = false

        /// The page on screen stays until the frame that asked for the next
        /// one is drawn, then the next one is built and takes its place: two
        /// short turns for one long one, with no empty card in between.
        func swapNextTurn() {
            guard !waiting else { return }
            waiting = true
            ActionSignpost.pageComing = true
            ActionSignpost.nextTurn { [weak self] in
                ActionSignpost.pageComing = false
                self?.swapNow()
            }
        }

        func swapNow() {
            waiting = false
            defer { swap = nil }
            swap?()
        }

        /// Builds a page's view (the representable's `root`, as last updated).
        var make: ((KeptPage, PageVisibility) -> AnyView)?

        /// How many of `MacSession.departures` have had their pages thrown away.
        private var cleared = 0

        /// A page of a note that left its path is never shown again: its editor
        /// no longer saves there, and the next note of that name needs one that
        /// does. Returns the hosts that go.
        func clear(_ departures: [Departure]) -> [Host] {
            var gone: [Host] = []
            for path in departures.dropFirst(cleared).map(\.path) {
                let stale = { (key: KeptPage) in key.route.isAbout(path) }
                gone += hosts.keys.filter(stale).compactMap { hosts.removeValue(forKey: $0) }
                recent.removeAll(where: stale)
                front.removeAll(where: stale)
            }
            cleared = departures.count
            return gone
        }

        /// The kept host of `key`, built now when there is none.
        func host(_ key: KeptPage) -> Host? {
            if let host = hosts[key] { return host }
            guard let make else { return nil }
            let visibility = PageVisibility(front: false)
            let view = NSHostingView(rootView: make(key, visibility))
            view.sizingOptions = []
            view.safeAreaRegions = []
            let host = Host(box: PaneBox(content: view, pane: key.pane), visibility: visibility)
            hosts[key] = host
            return host
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PaneArea {
        let area = PaneArea()
        area.onResize = { [session] split, sizes in session.resizeSplit(split, to: sizes) }
        area.onEqualize = { [session] in session.equalizePanes() }
        area.onFocus = { [session] in session.focusPane($0) }
        area.onMove = { [session] in session.movePane($0, to: $1, side: $2) }
        area.dropTree = { [session] in session.tabs[session.active].tree }
        area.onDropTab = { [session] in session.drop(tab: $0, on: $1, zone: $2) }
        let hosts = context.coordinator
        hosts.stage.area = area
        hosts.stage.pages = { [weak hosts, session] back in
            guard let hosts else { return nil }
            let tab = session.tabs[session.active]
            guard let pane = tab.pane(tab.focus), let peer = back ? pane.back.last : pane.forward.last,
                  let shown = hosts.front.first(where: { $0.pane == pane.id }), let current = hosts.hosts[shown] else { return nil }
            let key = KeptPage(tab: tab.id, pane: pane.id, route: peer)
            guard key != shown else { return nil }
            // A page no pane kept is built now and joins the recent ones, so it outlives the swipe.
            if hosts.hosts[key] == nil { hosts.recent.insert(key, at: 0) }
            guard let next = hosts.host(key) else { return nil }
            // It comes in under the pane's own header, as the page it takes over from.
            next.visibility.split = tab.isSplit
            next.visibility.focused = true
            return SwipeStage.Pages(current: current.box, peer: next.box, peerVisibility: next.visibility,
                                    peerWasOut: next.box.isOutOfSight)
        }
        SwipeStage.shared = hosts.stage
        return area
    }

    /// The pages fill the card (`MacEditor.sizeThatFits` says what it saves).
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PaneArea, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    func updateNSView(_ container: PaneArea, context: Context) {
        let hosts = context.coordinator
        let later = waits(for: hosts, in: container)
        if !later { container.column = column }
        container.look = look
        container.follow(lead: lead, open: sideOpen)
        hosts.make = { [self] in root($0, $1) }
        hosts.swap = { [self, weak container, weak hosts] in
            if let container, let hosts { exchange(in: container, hosts) }
        }
        if later { hosts.swapNextTurn() } else { hosts.swapNow() }
    }

    /// One page takes the place of another and was never built.
    private func waits(for hosts: Coordinator, in container: PaneArea) -> Bool {
        guard container.window != nil, tree == nil, !hosts.front.isEmpty, let key = front.first else { return false }
        return key.route.buildsNextTurn && hosts.hosts[key] == nil
    }

    private func exchange(in container: PaneArea, _ hosts: Coordinator) {
        container.column = column
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A landed swipe's boxes go back to their places once swapped below.
        defer { hosts.stage.settle(); CATransaction.commit() }
        let gone = hosts.clear(departures)
        for host in gone {
            takeOut(host)
            host.box.removeFromSuperview()
        }
        let current = Set(pages)
        let tabs = Set(session.tabs.map(\.id))
        hosts.recent.insert(contentsOf: hosts.front.filter { !current.contains($0) }, at: 0)
        hosts.recent = Array(hosts.recent.filter { !current.contains($0) && tabs.contains($0.tab) }
            .reduce(into: [KeptPage]()) { if !$0.contains($1) { $0.append($1) } }
            .prefix(Self.left))
        let keep = current.union(hosts.recent)
        for (key, host) in hosts.hosts where !keep.contains(key) {
            host.box.removeFromSuperview()
            hosts.hosts[key] = nil
        }
        for key in pages where hosts.hosts[key] == nil { _ = hosts.host(key) }
        let shown = Set(front)
        for (key, host) in hosts.hosts where !shown.contains(key) && !host.box.isOutOfSight && !hosts.stage.holds(host.box) {
            takeOut(host)
        }
        let split = tree != nil
        let tile: PaneBox.Shape = look == .flat ? .tile : .card
        let shape = split ? tile : .page
        var boxes: [MacPane.ID: PaneBox] = [:]
        for (key, host) in hosts.hosts {
            let inUse = shown.contains(key) && key.pane == focus
            if host.visibility.inUse != inUse { host.visibility.inUse = inUse }
        }
        for key in front {
            guard let host = hosts.hosts[key] else { continue }
            boxes[key.pane] = host.box
            host.box.shape = shape
            host.box.dimmed = split && key.pane != focus
            if host.visibility.split != isSplit { host.visibility.split = isSplit }
            if host.visibility.focused != (key.pane == focus) { host.visibility.focused = key.pane == focus }
            if host.box.isOutOfSight {
                host.box.isHidden = false
                if host.box.superview !== container { container.addSubview(host.box) }
                host.visibility.front = true
            }
        }
        container.place(boxes, tree: tree, focus: focus)
        let before = hosts.front
        hosts.front = front
        guard before != front, let key = front.first(where: { $0.pane == focus }) else { return }
        hosts.hosts[key]?.box.returnKeys()
        // Not the app's first page, nor one that only follows its note to a
        // new path: nobody went there.
        if !before.isEmpty, gone.isEmpty, !before.contains(key) { container.pageArrived(in: focus) }
    }

    /// A page on screen leaves it. Keys never go on into a page that is out of
    /// sight; the page keeps what had them for when it comes back.
    private func takeOut(_ host: Coordinator.Host) {
        let window = host.box.window
        if host.box.keepKeys() { window?.makeFirstResponder(nil) }
        host.box.leaveSight()
        host.visibility.front = false
        // Find ends with the page it is on; not during this view update.
        if let find = session.noteFind, find.session?.page === host.visibility {
            DispatchQueue.main.async { find.close(returnKeys: false) }
        }
    }

    private func root(_ page: KeptPage, _ visibility: PageVisibility) -> AnyView {
        AnyView(PaneRoot(page: page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(PageUnderCover())
            .environment(\.pageVisibility, visibility)
            .environment(session)
            .environment(store))
    }
}

/// The daily route, as Settings > Writing > Daily layout asks.
struct DailyView: View {
    let day: Date
    @AppStorage(DailyLayoutPref.key) private var layout = DailyLayoutPref.page.rawValue

    var body: some View {
        if layout == DailyLayoutPref.stream.rawValue { DailyStream(day: day) } else { DailyPage(day: day) }
    }
}

struct PageView: View {
    let route: MacRoute
    @Environment(MacSession.self) private var session

    var body: some View {
        switch route {
        case .today: DailyView(day: session.clock.today)
        case .day(let day): DailyView(day: day)
        case .allNotes: NotesPage(scope: .all)
        case .tasks: TasksPage()
        case .graph, .graphPart: GraphPage()
        case .localGraph(let path): NearGraphPage(path: path).id(path)
        case .similar(let path): SimilarNotesPage(path: path).id(path)
        case .chat: ChatPage()
        case .note(let path): NotePage(path: path).id(path)
        case .folder(let folder): FolderPage(folder: folder)
        case .type(let key): TypePage(key: key)
        case .tag(let tag): NotesPage(scope: .tag(tag))
        case .canvases: CanvasesPage()
        case .canvas(let path): CanvasPage(path: path).id(path)
        case .livePages: LivePagesPage()
        case .memory: MemoryPage()
        case .insights: InsightsPage()
        case .activity: ActivityPage()
        case .trash: TrashPage()
        case .base(let path, let view):
            if path.isEmpty { BasesPage() } else { BaseDatabasePage(path: path, view: view).id(path) }
        case .file(let path): VaultFilePage(path: path).id(path)
        case .outside(let path): OutsidePage(path: path).id(path)
        case .library(let root, let path): LibraryFilePage(root: root, path: path).id(root + ":" + path)
        case .browser: BrowserPage()
        case .launcher: PaneLauncher()
        }
    }
}

/// A type's collection, or its notes while the types are still loading.
private struct TypePage: View {
    let key: String
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let type = store.type(key) { CollectionPage(type: type, route: .type(key)).id(key) } else { NotesPage(scope: .tag(key)) }
    }
}

/// A folder a type keeps its notes in shows that type's collection, as in
/// Kore, with the folder's files under it: no view of the type holds them.
private struct FolderPage: View {
    let folder: String
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let type = store.type(homedIn: folder) {
            VStack(spacing: 0) {
                CollectionPage(type: type, route: .folder(folder)).id(type.key)
                FolderFilesBar(folder: folder)
            }
        } else { NotesPage(scope: .folder(folder)) }
    }
}

/// A page under a dialog or the Settings card takes no pointer: each kept
/// page is a hosting view of its own, so the card drawn over the window
/// never stopped its hovers (rows lit up under the type editor, Mario
/// 2026-12-20). AppKit pieces inside a page ask `pointerLandsHere`.
private struct PageUnderCover: ViewModifier {
    @Environment(MacSession.self) private var session

    func body(content: Content) -> some View {
        content.allowsHitTesting(!session.isCovered)
    }
}
