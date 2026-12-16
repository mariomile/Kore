import AppKit
import SwiftUI

/// The vault window, laid out as Tauri's workspace (workspace-content.tsx):
/// the sidebar and the context rail sit on the sunken app ground, the page
/// is a rounded card between them, and the tab strip runs above the page on
/// the title bar's 44 pt line, the traffic lights centred on it.
struct MainWindow: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            // The column takes its width at once and only its content moves
            // (Tauri's kore-rail-in): a width animation would relay the page
            // out on every frame, which is what read as choppy.
            if session.showsSidebar {
                Sidebar()
                    .railIn(from: -MacTokens.space2)
                    .frame(width: session.sidebarWidth)
                    .overlay(alignment: .trailing) {
                        ResizeHandle(width: Bindable(session).sidebarWidth, range: 200...800, fallback: MacTokens.sidebarWidth,
                                     grows: 1, other: session.railShown ? session.railWidth : 0)
                            .offset(x: MacTokens.space1)
                    }
                    .transition(.identity)
            } else {
                CollapsedRail()
                    .railIn(from: -MacTokens.space2)
                    .transition(.identity)
            }
            VStack(spacing: 0) {
                if session.tabsInSidebar {
                    // No tab bar: the page takes its height back.
                    Color.clear.frame(height: MacTokens.space2)
                } else {
                    TabStrip()
                        .frame(height: MacTokens.titleBar)
                }
                TabPages { PageView(route: $0) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(MacTokens.surface)
                    .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                    .modifier(CardLift())
                    .padding(.leading, MacTokens.space2)
                    .padding(.bottom, MacTokens.space2)
            }
            .frame(minWidth: 360)
            if session.railShown {
                TabPages(buildsLate: true) { ContextRail(route: $0) }
                    .frame(width: session.railWidth)
                    .background(MacTokens.surface)
                    .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                    .modifier(CardLift())
                    .overlay(alignment: .leading) {
                        ResizeHandle(width: Bindable(session).railWidth, range: 240...800, fallback: MacTokens.railWidth,
                                     grows: -1, other: session.showsSidebar ? session.sidebarWidth : 0)
                            .offset(x: -MacTokens.space1 - 4)
                    }
                    .padding(.leading, MacTokens.space2)
                    .padding(.top, MacTokens.titleBar)
                    .padding(.bottom, MacTokens.space2)
                    .railIn(from: MacTokens.space2)
                    .transition(.identity)
            }
        }
        .padding(.trailing, MacTokens.space2)
        // Under Settings and dialogs the window blurs a little (Tauri's backdrop-blur-sm), still readable.
        .blur(radius: session.showsSettings || session.dialog != nil ? 4 : 0)
        // The context panel's toggle: the window's top-right corner, as Tauri.
        .overlay(alignment: .topTrailing) {
            StripButton(icon: "PanelLeft", mirrored: true, help: "Toggle context panel  ⇧⌘\\") { session.toggleRail() }
                .frame(height: MacTokens.titleBar)
                .padding(.trailing, MacTokens.space2)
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
        .overlay {
            if let dialog = session.dialog {
                KoreDialogLayer(item: dialog).id(dialog.id).transition(.opacity)
            }
        }
        .animation(MacTokens.smooth, value: session.dialog?.id)
        .koreDialog(isPresented: Bindable(session).showsWhatsNew) { WhatsNewSheet() }
        .koreDialog(isPresented: Bindable(session).showsShortcuts) { ShortcutsSheet() }
        .koreDialog(item: Bindable(session).editingType) { MacTypeEditor(editing: $0) }
        .koreDialog(item: Bindable(session).renamingTag) { TagRenameSheet(tag: $0.tag) }
        .navigationTitle(session.vaultName)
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

/// The pages of the tabs, each tab's current page kept for the last few
/// tabs: a tab switch shows a page that is already built (Tauri keeps its
/// recent tabs mounted the same way). The pages a tab just left stay built
/// too, so Back, Forward and a return to Daily or All notes show a page
/// that is already there, scrolled where it was. The right rail keeps its
/// content per page the same way.
struct TabPages<Content: View>: View {
    /// A page not built yet comes a frame after the page change (the rail:
    /// the page draws first, the rail's rebuild never holds that frame
    /// back); a kept one always shows at once.
    var buildsLate = false
    @ViewBuilder let content: (MacRoute) -> Content
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    /// Most recent first; the tabs whose pages are kept.
    @State private var kept: [MacTab.ID] = []
    private static var keep: Int { 4 }

    var body: some View {
        let tab = session.tabs[session.active]
        let pages = session.tabs
            .filter { $0.id == tab.id || kept.contains($0.id) }
            .map { KeptPages.Key(tab: $0.id, route: $0.route) }
        KeptPages(pages: pages, front: KeptPages.Key(tab: tab.id, route: tab.route), tabs: Set(session.tabs.map(\.id)),
                  buildsLate: buildsLate, make: root)
            .onChange(of: tab.id, initial: true) { _, id in
                kept = Array(([id] + kept.filter { $0 != id && session.tabs.map(\.id).contains($0) }).prefix(Self.keep))
            }
    }

    private func root(_ route: MacRoute, _ visibility: PageVisibility) -> AnyView {
        AnyView(content(route)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.pageVisibility, visibility)
            .environment(session)
            .environment(store))
    }
}

/// Whether a kept page is the one on screen. Pages read it to hold work
/// that only matters while they are seen (the graph's layout), and pick it
/// up again when they come back to the front.
@Observable final class PageVisibility {
    var front: Bool
    init(front: Bool) { self.front = front }
}

extension EnvironmentValues {
    @Entry var pageVisibility = PageVisibility(front: true)
}

/// The kept pages, each in its own hosting view, only the front one in the
/// window: a page out of the window takes no part in SwiftUI's updates
/// (an accent change or a vault edit re-renders the page on screen, not all
/// the kept ones) nor in AppKit's layout and display, and a page change to a
/// kept page puts its view back with its graph already built. A page is
/// built the first time it comes to the front. The swap runs with layer
/// actions off, so it is never animated.
private struct KeptPages: NSViewRepresentable {
    /// A page: one route in one tab.
    struct Key: Hashable {
        let tab: MacTab.ID
        let route: MacRoute
    }

    /// The current page of each kept tab, which stay built once built.
    let pages: [Key]
    let front: Key
    let tabs: Set<MacTab.ID>
    let buildsLate: Bool
    let make: (MacRoute, PageVisibility) -> AnyView
    /// Pages a tab has left that stay built, most recent first.
    private static var left: Int { 6 }

    @MainActor final class Coordinator {
        final class Host {
            let view: NSHostingView<AnyView>
            let visibility: PageVisibility
            /// What had the keys when the page went out of sight.
            weak var focus: NSView?
            init(view: NSHostingView<AnyView>, visibility: PageVisibility) {
                self.view = view
                self.visibility = visibility
            }
        }
        var hosts: [Key: Host] = [:]
        /// The pages tabs have left, most recent first.
        var recent: [Key] = []
        var front: Key?
        /// The page change waiting a frame for its page to be built.
        var late: Key?

        func show(_ page: KeptPages, in container: NSView) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let current = Set(page.pages)
            if let old = front, old != page.front, !current.contains(old) { recent.insert(old, at: 0) }
            recent = Array(recent.filter { !current.contains($0) && page.tabs.contains($0.tab) }
                .reduce(into: [Key]()) { if !$0.contains($1) { $0.append($1) } }
                .prefix(KeptPages.left))
            let keep = current.union(recent)
            for (key, host) in hosts where !keep.contains(key) {
                host.view.removeFromSuperview()
                hosts[key] = nil
            }
            if hosts[page.front] == nil {
                if page.buildsLate, let shown = front, hosts[shown] != nil {
                    guard late != page.front else { return }
                    late = page.front
                    // After the page's frame is committed: a main-queue block
                    // run at once would land before Core Animation's commit
                    // and lay the rail out in the page's own frame.
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10)) { [weak self, weak container] in
                        guard let self, let container, self.late == page.front else { return }
                        self.late = nil
                        self.build(page)
                        self.show(page, in: container)
                    }
                    return
                }
                build(page)
            }
            late = nil
            let window = container.window
            if front != page.front, let window, let responder = window.firstResponder as? NSView,
               responder.isDescendant(of: container) {
                // Keys never go on into a page that is out of sight; the
                // page keeps what had them for when it comes back.
                if let old = front, let host = hosts[old], responder.isDescendant(of: host.view) { host.focus = responder }
                window.makeFirstResponder(nil)
            }
            let changed = front != page.front
            front = page.front
            for (key, host) in hosts where key != page.front && host.view.superview != nil {
                host.view.removeFromSuperview()
                host.visibility.front = false
            }
            guard let host = hosts[page.front] else { return }
            if host.view.superview !== container {
                host.view.frame = container.bounds
                container.addSubview(host.view)
                if !host.visibility.front { host.visibility.front = true }
            }
            if changed, let focus = host.focus, focus.isDescendant(of: host.view) {
                window?.makeFirstResponder(focus)
                host.focus = nil
            }
        }

        private func build(_ page: KeptPages) {
            // Built only as it comes to the front.
            let visibility = PageVisibility(front: true)
            let view = NSHostingView(rootView: page.make(page.front.route, visibility))
            view.sizingOptions = []
            view.safeAreaRegions = []
            view.autoresizingMask = [.width, .height]
            hosts[page.front] = Host(view: view, visibility: visibility)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ container: NSView, context: Context) {
        context.coordinator.show(self, in: container)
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

/// The page for a route.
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
