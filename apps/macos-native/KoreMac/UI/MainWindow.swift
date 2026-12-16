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
                TabPages()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(MacTokens.surface)
                    .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                    .modifier(CardLift())
                    .padding(.leading, MacTokens.space2)
                    .padding(.bottom, MacTokens.space2)
            }
            .frame(minWidth: 360)
            if session.railShown {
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

/// The page for a route.
/// The pages of the last few tabs stay built, only the front one shown: a
/// tab switch flips which one is visible instead of building its page
/// again (Tauri keeps its recent tabs mounted the same way).
private struct TabPages: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    /// Most recent first; the tabs whose pages are kept.
    @State private var kept: [MacTab.ID] = []
    private static let keep = 4

    var body: some View {
        let front = session.tabs[session.active].id
        let pages = session.tabs
            .filter { $0.id == front || kept.contains($0.id) }
            .map { KeptPages.Page(id: $0.id, route: $0.route) }
        KeptPages(pages: pages, front: front, session: session, store: store)
            .onChange(of: front, initial: true) { old, id in
                kept = Array(([id] + kept.filter { $0 != id && session.tabs.map(\.id).contains($0) }).prefix(Self.keep))
            }
    }
}

/// The kept tab pages, each in its own hosting view, the hidden ones
/// `isHidden` rather than transparent: a hidden view leaves AppKit's layout
/// and display passes, so a tab switch is two flags and one frame, with no
/// SwiftUI diff over the other pages (an `.opacity(0)` page still lays out
/// and draws). The swap runs with layer actions off, so it is never animated.
private struct KeptPages: NSViewRepresentable {
    struct Page: Equatable {
        let id: MacTab.ID
        let route: MacRoute
    }

    let pages: [Page]
    let front: MacTab.ID
    let session: MacSession
    let store: VaultStore

    final class Coordinator {
        var hosts: [MacTab.ID: (route: MacRoute, view: NSHostingView<AnyView>)] = [:]
        var front: MacTab.ID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ container: NSView, context: Context) {
        let hosts = context.coordinator
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let ids = Set(pages.map(\.id))
        for (id, host) in hosts.hosts where !ids.contains(id) {
            host.view.removeFromSuperview()
            hosts.hosts[id] = nil
        }
        for page in pages {
            if let host = hosts.hosts[page.id] {
                if host.route != page.route {
                    host.view.rootView = root(page.route)
                    hosts.hosts[page.id] = (page.route, host.view)
                }
            } else {
                let view = NSHostingView(rootView: root(page.route))
                view.sizingOptions = []
                view.safeAreaRegions = []
                view.frame = container.bounds
                view.autoresizingMask = [.width, .height]
                container.addSubview(view)
                hosts.hosts[page.id] = (page.route, view)
            }
        }
        if hosts.front != front, let window = container.window,
           let responder = window.firstResponder as? NSView,
           responder.isDescendant(of: container) {
            // Keys never go on into a tab that is out of sight.
            window.makeFirstResponder(nil)
        }
        hosts.front = front
        for (id, host) in hosts.hosts { host.view.isHidden = id != front }
    }

    private func root(_ route: MacRoute) -> AnyView {
        AnyView(PageView(route: route)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
