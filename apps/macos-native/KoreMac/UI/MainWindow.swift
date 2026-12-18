import AppKit
import SwiftUI

/// The vault window, laid out as Tauri's workspace (workspace-content.tsx):
/// the sidebar and the context rail sit on the sunken app ground, the page
/// is a rounded card between them, and the tab strip runs above the page on
/// the title bar's 44 pt line, the traffic lights centred on it.
struct MainWindow: View {
    @Environment(MacSession.self) private var session

    var body: some View { Columns(session: session) }
}

/// The window's three columns. The layout below is always the one of the
/// state asked for; `sideOpen` and `railOpen` follow it on a spring and
/// everything that moves is drawn from them (ColumnGlide.swift).
private struct Columns: View {
    let session: MacSession
    @Environment(VaultStore.self) private var store
    @State private var sideOpen: CGFloat
    @State private var railOpen: CGFloat
    /// The rail stays built while it travels out.
    @State private var railBuilt: Bool

    init(session: MacSession) {
        self.session = session
        _sideOpen = State(initialValue: session.showsSidebar ? 1 : 0)
        _railOpen = State(initialValue: session.railShown ? 1 : 0)
        _railBuilt = State(initialValue: session.railShown)
    }

    private var sideWidth: CGFloat { session.sideColumn }
    private var railRoom: CGFloat { session.railRoom }
    private var fullRailRoom: CGFloat { session.railWidth + MacTokens.space2 }
    /// How far the tab strip starts into the page column: past the traffic
    /// lights while the sidebar is closed (Tauri's pl-10).
    private static func stripInset(open: Bool) -> CGFloat {
        open || WindowChrome.shared.fullScreen ? MacTokens.space2 : MacTokens.trafficLightClearance - CollapsedRail.width
    }
    /// The tab strip rides the card's leading edge, its inset easing between the two.
    private var stripShift: (CGFloat) -> CGFloat {
        let closed = CollapsedRail.width + Self.stripInset(open: false)
        let open = session.sidebarWidth + Self.stripInset(open: true)
        let layout = sideWidth + Self.stripInset(open: session.showsSidebar)
        return { closed + (open - closed) * $0 - layout }
    }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: sideWidth)
            VStack(spacing: 0) {
                if session.tabsInSidebar {
                    // No tab bar: the page takes its height back.
                    Color.clear.frame(height: MacTokens.space2)
                } else {
                    TabStrip()
                        .frame(height: MacTokens.titleBar)
                        .modifier(GlideShift(progress: sideOpen, offset: stripShift))
                }
                TabPages()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // No tab strip: the closed rail's opener sits in the page card's
                    // corner (Tauri's pane-corner-controls, top-3.5 right-3).
                    .overlay(alignment: .topTrailing) {
                        if session.tabsInSidebar, !session.railShown {
                            RailToggle(shown: false).padding(.top, 14).padding(.trailing, 12)
                                // On the card's trailing edge while the rail travels out.
                                .modifier(GlideShift(progress: railOpen, offset: { [fullRailRoom] in -fullRailRoom * $0 }))
                        }
                    }
                    .modifier(CardLift())
                    .padding(.leading, MacTokens.space2)
                    .padding(.bottom, MacTokens.space2)
            }
            .frame(minWidth: 360)
            Color.clear.frame(width: railRoom)
        }
        // The sidebar and its collapsed strip both stay built: opening shows
        // a column that is already there, and closing has something to move.
        .overlay(alignment: .leading) {
            ZStack(alignment: .leading) {
                CollapsedRail()
                    // Gone by a third of the way, before the sidebar shows over it.
                    .modifier(GlideShift(progress: sideOpen, offset: { MacTokens.space2 * min(1, max(0, $0)) }, opacity: { 1 - $0 / 0.3 }))
                    .allowsHitTesting(!session.showsSidebar)
                    .accessibilityHidden(session.showsSidebar)
                Sidebar()
                    .environment(\.sidebarOpen, session.showsSidebar)
                    .frame(width: session.sidebarWidth)
                    .overlay(alignment: .trailing) {
                        ResizeHandle(width: Bindable(session).sidebarWidth, range: 200...800, fallback: MacTokens.sidebarWidth,
                                     grows: 1, other: session.railShown ? session.railWidth : 0)
                            .offset(x: MacTokens.space1)
                    }
                    // Out of the window's edge, showing once the strip has gone.
                    .modifier(GlideShift(progress: sideOpen, offset: { ($0 - 1) * MacTokens.space10 }, opacity: { ($0 - 0.3) / 0.5 }))
                    .allowsHitTesting(session.showsSidebar)
                    .accessibilityHidden(!session.showsSidebar)
            }
        }
        // The rail is a card that travels in from the window's trailing edge.
        .overlay(alignment: .trailing) {
            if railBuilt {
                railCard
                    .modifier(GlideShift(progress: railOpen, offset: { [fullRailRoom] in (1 - $0) * (fullRailRoom + MacTokens.space2) }, opacity: { $0 * 3 }))
            }
        }
        .padding(.trailing, MacTokens.space2)
        .onChange(of: session.showsSidebar) { _, shown in
            withAnimation(shown ? MacTokens.arrive : MacTokens.leave) { sideOpen = shown ? 1 : 0 }
        }
        .onChange(of: session.railShown) { _, shown in
            if shown { railBuilt = true }
            withAnimation(shown ? MacTokens.arrive : MacTokens.leave) { railOpen = shown ? 1 : 0 } completion: {
                // Off the edge: the rail stops being built until it is asked for again.
                if !session.railShown { railBuilt = false }
            }
        }
        // With the tab strip, the context panel's toggle bookends it in the
        // window's top-right corner, as Tauri's.
        .overlay(alignment: .topTrailing) {
            if !session.tabsInSidebar {
                RailToggle(shown: session.railShown)
                    .frame(height: MacTokens.titleBar)
                    .padding(.trailing, MacTokens.space2)
            }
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
        .koreDialog(item: Bindable(session).renamingTag) { TagRenameSheet(tag: $0.tag) }
        .navigationTitle(session.vaultName)
    }

    private var railCard: some View {
        ContextRail(route: session.route)
            .frame(width: session.railWidth)
            .background(MacTokens.surface)
            .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
            .modifier(CardLift())
            .overlay(alignment: .leading) {
                ResizeHandle(width: Bindable(session).railWidth, range: 240...800, fallback: MacTokens.railWidth,
                             grows: -1, other: session.showsSidebar ? session.sidebarWidth : 0)
                    .offset(x: -MacTokens.space1 - 4)
            }
            // No tab strip: the rail keeps its toggle in its own card's
            // corner (Tauri's ContextCornerToggle, top-3 right-3).
            .overlay(alignment: .topTrailing) {
                if session.tabsInSidebar { RailToggle(shown: true).padding(12) }
            }
            .padding(.top, session.tabsInSidebar ? MacTokens.space2 : MacTokens.titleBar)
            .padding(.bottom, MacTokens.space2)
    }
}

extension MacSession {
    /// The room the sidebar column takes in the layout, open or collapsed.
    var sideColumn: CGFloat { showsSidebar ? sidebarWidth : CollapsedRail.width }
    /// The room the rail takes from the page: its card and the gap before it.
    var railRoom: CGFloat { railShown ? railWidth + MacTokens.space2 : 0 }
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

/// The context panel's show/hide toggle (Tauri's PanelToggle side right):
/// a plain round icon button, muted while the panel is hidden.
private struct RailToggle: View {
    let shown: Bool
    @Environment(MacSession.self) private var session

    var body: some View {
        StripButton(icon: "PanelLeft", mirrored: true, size: 14, muted: !shown, help: "Toggle context panel  ⇧⌘\\") { session.toggleRail() }
    }
}

/// Puts the traffic lights on the title bar's 44 pt line, as Tauri's
/// `trafficLightPosition` { x: 15, y: 22 } does: centred on it, 23 pt apart.
/// AppKit lays them out again on every resize, so they are moved back each time.
struct TrafficLights: NSViewRepresentable {
    let lineHeight: CGFloat

    func makeNSView(context: Context) -> NSView { Placer(lineHeight: lineHeight) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Placer: NSView {
        let lineHeight: CGFloat
        private var observers: [NSObjectProtocol] = []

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
            for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                })
            }
            DispatchQueue.main.async { self.place() }
        }

        func place() {
            guard let window, let close = window.standardWindowButton(.closeButton),
                  let bar = close.superview?.superview else { return }
            var frame = bar.frame
            frame.size.height = lineHeight
            frame.origin.y = window.frame.height - lineHeight
            bar.frame = frame
            for (i, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.setFrameOrigin(NSPoint(x: 15 + CGFloat(i) * 23 - (button.frame.width - 14) / 2,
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
    private static let keep = 4

    var body: some View {
        let tab = session.tabs[session.active]
        let pages = session.tabs
            .filter { $0.id == tab.id || kept.contains($0.id) }
            .flatMap(\.shownPages)
        KeptPages(pages: pages, front: tab.shownPages, tree: tab.zoomed == nil && tab.isSplit ? tab.tree : nil,
                  focus: tab.focus, corner: tab.cornerPane,
                  columns: PageCard.Columns(lead: session.sideColumn, trail: session.railRoom),
                  column: tab.isSplit ? nil : session.route.readingColumn, session: session, store: store)
            .onChange(of: tab.id, initial: true) { old, id in
                kept = Array(([id] + kept.filter { $0 != id && session.tabs.map(\.id).contains($0) }).prefix(Self.keep))
            }
    }
}

extension MacTab {
    /// The page each pane on screen shows.
    var shownPages: [KeptPage] {
        shown.compactMap { id in pane(id).map { KeptPage(tab: self.id, pane: id, route: $0.route) } }
    }
}

/// A page: one route in one pane of one tab.
struct KeptPage: Hashable {
    let tab: MacTab.ID
    let pane: MacPane.ID
    let route: MacRoute
}

/// Whether a kept page is the one on screen. Pages read it to hold work
/// that only matters while they are seen (the graph's layout), and pick it
/// up again when they come back to the front.
@Observable final class PageVisibility {
    var front: Bool
    /// Its tab is split: the pane carries a close button and a menu with more.
    var split = false
    /// The pane in the split's top-right corner, where the rail's opener sits.
    var corner = true
    init(front: Bool) { self.front = front }
}

extension EnvironmentValues {
    @Entry var pageVisibility = PageVisibility(front: true)
}

/// The kept pages, each in its own hosting view, only the front tab's in the
/// window: a page out of the window takes no part in SwiftUI's updates
/// (an accent change or a vault edit re-renders the pages on screen, not all
/// the kept ones) nor in AppKit's layout and display, and a page change to a
/// kept page puts its view back with its graph already built. The swap runs
/// with layer actions off, so it is never animated. A split tab's panes are
/// tiled by `PaneArea`, each in a card of its own.
private struct KeptPages: NSViewRepresentable {
    /// The current page of each pane of each kept tab, which always stay built.
    let pages: [KeptPage]
    /// The front tab's pages on screen.
    let front: [KeptPage]
    /// How they tile; nil for one page filling the card.
    let tree: PaneTree?
    let focus: MacPane.ID
    let corner: MacPane.ID
    /// The columns either side of the card, and the front page's reading column (`PageCard`).
    let columns: PageCard.Columns
    let column: CGFloat?
    let session: MacSession
    let store: VaultStore
    /// Pages a pane has left that stay built, most recent first.
    private static let left = 6

    final class Coordinator {
        final class Host {
            let box: PaneBox
            let visibility: PageVisibility
            /// What had the keys when the page went out of sight.
            weak var focus: NSView?
            init(box: PaneBox, visibility: PageVisibility) {
                self.box = box
                self.visibility = visibility
            }
        }
        var hosts: [KeptPage: Host] = [:]
        /// The pages panes have left, most recent first.
        var recent: [KeptPage] = []
        var front: [KeptPage] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PaneArea {
        let area = PaneArea()
        area.onResize = { [session] split, sizes in session.resizeSplit(split, to: sizes) }
        area.onEqualize = { [session] in session.equalizePanes() }
        area.onFocus = { [session] in session.focusPane($0) }
        area.onMove = { [session] in session.movePane($0, to: $1, side: $2) }
        area.onDropTab = { [session] in session.drop(tab: $0, on: $1, zone: $2) }
        return area
    }

    func updateNSView(_ container: PaneArea, context: Context) {
        container.column = column
        container.follow(columns)
        let hosts = context.coordinator
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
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
        for key in pages where hosts.hosts[key] == nil {
            let visibility = PageVisibility(front: false)
            let view = NSHostingView(rootView: root(key, visibility))
            view.sizingOptions = []
            view.safeAreaRegions = []
            let box = PaneBox(content: view, pane: key.pane)
            hosts.hosts[key] = Coordinator.Host(box: box, visibility: visibility)
        }
        let shown = Set(front)
        let window = container.window
        // Keys never go on into a page that is out of sight; the page keeps
        // what had them for when it comes back.
        for (key, host) in hosts.hosts where !shown.contains(key) && host.box.superview != nil {
            if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: host.box) {
                host.focus = responder
                window?.makeFirstResponder(nil)
            }
            host.box.removeFromSuperview()
            host.visibility.front = false
        }
        let split = tree != nil
        var boxes: [MacPane.ID: PaneBox] = [:]
        for key in front {
            guard let host = hosts.hosts[key] else { continue }
            boxes[key.pane] = host.box
            host.box.carded = split
            host.box.dimmed = split && key.pane != focus
            if host.visibility.split != split { host.visibility.split = split }
            if host.visibility.corner != (key.pane == corner) { host.visibility.corner = key.pane == corner }
            if host.box.superview !== container {
                container.addSubview(host.box)
                host.visibility.front = true
            }
        }
        container.place(boxes, tree: tree, focus: focus)
        let arrived = hosts.front != front
        hosts.front = front
        if arrived, let key = front.first(where: { $0.pane == focus }), let host = hosts.hosts[key],
           let saved = host.focus, saved.isDescendant(of: host.box) {
            window?.makeFirstResponder(saved)
            host.focus = nil
        }
    }

    private func root(_ page: KeptPage, _ visibility: PageVisibility) -> AnyView {
        AnyView(PaneRoot(page: page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    var body: some View {
        switch route {
        case .today: DailyView(day: Date())
        case .day(let day): DailyView(day: day)
        case .allNotes: NotesPage(scope: .all)
        case .tasks: TasksPage()
        case .graph: GraphPage()
        case .chat: ChatPage()
        case .note(let path): NotePage(path: path).id(path)
        case .folder(let folder): FolderPage(folder: folder)
        case .type(let key): TypePage(key: key)
        case .tag(let tag): NotesPage(scope: .tag(tag))
        case .canvases: CanvasesPage()
        case .canvas(let path): CanvasPage(path: path).id(path)
        case .memory: MemoryPage()
        case .insights: InsightsPage()
        case .activity: ActivityPage()
        case .trash: TrashPage()
        case .base(let path, let view): BaseDatabasePage(path: path, view: view).id(path)
        case .file(let path): FilePage(path: path).id(path)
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
        if let type = store.type(key) { CollectionPage(type: type).id(key) } else { NotesPage(scope: .type(key)) }
    }
}

/// A folder a type keeps its notes in shows that type's collection, as in Kore.
private struct FolderPage: View {
    let folder: String
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let type = store.type(homedIn: folder) { CollectionPage(type: type).id(type.key) } else { NotesPage(scope: .folder(folder)) }
    }
}

/// The edge between a side panel and the page: drag to resize, double-click
/// for the default width. The page always keeps 360 pt (EDITOR_MIN_WIDTH_PX).
/// `grows` is +1 when dragging right widens the panel (the sidebar), -1 for
/// the rail on the right.
private struct ResizeHandle: View {
    @Binding var width: CGFloat
    let range: ClosedRange<CGFloat>
    let fallback: CGFloat
    let grows: CGFloat
    let other: CGFloat
    @State private var start: CGFloat?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 8)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let base = start ?? width
                        start = base
                        width = clamp(base + grows * drag.translation.width)
                    }
                    .onEnded { _ in start = nil }
            )
            .onTapGesture(count: 2) { MacAppearance.knock(.alignment); withAnimation(MacTokens.smooth) { width = fallback } }
            .accessibilityLabel("Resize")
    }

    private func clamp(_ value: CGFloat) -> CGFloat {
        let window = NSApp.keyWindow?.frame.width ?? 1280
        let cap = max(range.lowerBound, min(range.upperBound, window - 360 - other - 2 * MacTokens.space2))
        return min(cap, max(range.lowerBound, value.rounded()))
    }
}
