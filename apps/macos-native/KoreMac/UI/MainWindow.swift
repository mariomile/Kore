import AppKit
import SwiftUI

/// The vault window, laid out as Tauri's workspace (workspace-content.tsx):
/// the sidebar and the context rail sit on the sunken app ground, the page
/// is a rounded card between them, and the tab strip runs above the page on
/// the title bar's 44 pt line, the traffic lights centred on it.
struct MainWindow: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 0) {
            // CI screenshots open Settings through here (Snapshot.swift).
            Color.clear.frame(width: 0, height: 0)
                .onReceive(NotificationCenter.default.publisher(for: .koreSnapshotSettings)) { _ in openSettings() }
            if session.showsSidebar {
                Sidebar()
                    .frame(width: MacTokens.sidebarWidth)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            VStack(spacing: 0) {
                TabStrip()
                    .frame(height: MacTokens.titleBar)
                TabPages()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(MacTokens.surface)
                    .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                    .modifier(CardLift())
                    .padding(.leading, MacTokens.space2)
                    .padding(.bottom, MacTokens.space2)
            }
            .frame(minWidth: 360)
            if session.showsInspector {
                ContextRail(route: session.route)
                    .frame(width: MacTokens.railWidth)
                    .background(MacTokens.surface)
                    .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
                    .modifier(CardLift())
                    .padding(.leading, MacTokens.space2)
                    .padding(.top, MacTokens.titleBar)
                    .padding(.bottom, MacTokens.space2)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.trailing, MacTokens.space2)
        .background(WindowGround())
        .ignoresSafeArea(.container, edges: .top)
        .background(TrafficLights(lineHeight: MacTokens.titleBar))
        .overlay {
            if session.showsQuickOpen {
                QuickOpen()
                    .transition(.opacity)
            }
        }
        .animation(MacTokens.swift, value: session.showsSidebar)
        .animation(MacTokens.swift, value: session.showsInspector)
        .animation(MacTokens.swift, value: session.showsQuickOpen)
        .sheet(isPresented: Bindable(session).showsWhatsNew) { WhatsNewSheet() }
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
    /// Most recent first; the tabs whose pages are kept.
    @State private var kept: [MacTab.ID] = []
    private static let keep = 4

    var body: some View {
        let front = session.tabs[session.active].id
        ZStack {
            ForEach(session.tabs) { tab in
                if tab.id == front || kept.contains(tab.id) {
                    let shown = tab.id == front
                    PageView(route: tab.route)
                        .opacity(shown ? 1 : 0)
                        .allowsHitTesting(shown)
                        .accessibilityHidden(!shown)
                        .zIndex(shown ? 1 : 0)
                }
            }
        }
        .onChange(of: front, initial: true) { old, id in
            // Keys never go on into a tab that is out of sight.
            if old != id { NSApp.keyWindow?.makeFirstResponder(nil) }
            kept = Array(([id] + kept.filter { $0 != id && session.tabs.map(\.id).contains($0) }).prefix(Self.keep))
        }
    }
}

struct PageView: View {
    let route: MacRoute

    var body: some View {
        switch route {
        case .today: DailyPage(day: Date())
        case .day(let day): DailyPage(day: day)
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
