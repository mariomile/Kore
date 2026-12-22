import SwiftUI

/// What a page's button shows and opens, the same in the open sidebar and in
/// the collapsed strip (Tauri's navRowSpec).
@MainActor extension SidebarPage {
    var icon: String {
        switch self {
        case .daily: "Pencil"
        case .allNotes: "Note"
        case .tasks: "Checklist"
        case .chat: "Chat"
        case .graph: "Graph"
        // Canvases in the row too (Mario 2026-12-20: "dovremmo aggiungere la pagina canvas").
        case .canvases: "Layers"
        case .memory: "Notebook"
        }
    }

    /// The tooltip: its name and its shortcut.
    var help: String {
        switch self {
        case .daily: "\(title)  ⌘D"
        case .allNotes: "\(title)  ⌘⇧A"
        case .tasks: "\(title)  ⌘T"
        case .chat: "\(title)  ⌘J"
        case .graph, .canvases, .memory: title
        }
    }

    var route: MacRoute {
        switch self {
        case .daily: .today
        case .allNotes: .allNotes
        case .tasks: .tasks
        case .chat: .chat
        case .graph: .graph
        case .canvases: .canvases
        case .memory: .memory
        }
    }

    /// The page in front is this one, or lives in it: a note in All notes, a
    /// day in Daily notes, a canvas in Canvases.
    func holds(_ front: MacRoute) -> Bool {
        switch (self, front) {
        case (.daily, _): front.isDaily
        case (.allNotes, .note), (.canvases, .canvas): true
        default: front == route
        }
    }
}

/// The pages on screen, in the person's order. Memory shows only in a vault
/// with a memory kit (Tauri's useVisibleSidebarNav).
struct SidebarPages<Content: View>: View {
    @ViewBuilder let content: ([SidebarPage]) -> Content
    @Environment(VaultStore.self) private var store
    @State private var memoryKit = false

    var body: some View {
        content(SidebarArrangement.shared.layout.shownPages.filter { $0 != .memory || memoryKit })
            .task(id: store.vault.root) {
                let root = store.vault.root
                memoryKit = await Task.detached { MemoryWriter.load(root: root) != nil }.value
            }
    }
}

/// The sidebar's top row (sidebar-nav.tsx): Tauri's 32 pt round buttons, the
/// chosen one on surface-active in the accent. A drag puts them in any
/// order; the right click moves or hides one.
struct NavRow: View {
    @Environment(MacSession.self) private var session
    @State private var reorder = Reorder<SidebarPage>(.horizontal, space: "sidebar.nav")
    /// The selected button's disc glides to the one chosen.
    @Namespace private var selection

    var body: some View {
        SidebarPages { pages in
            HStack(spacing: MacTokens.space1) {
                ForEach(pages, id: \.self) { page in
                    button(page, among: pages)
                        .reorderSlot(page, in: reorder)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .coordinateSpace(.named(reorder.space))
        }
        .animation(MacTokens.snappy, value: session.route)
    }

    private func button(_ page: SidebarPage, among pages: [SidebarPage]) -> some View {
        let active = page.holds(session.route)
        return Button { session.open(page.route) } label: {
            KoreIcon(name: page.icon)
                .foregroundStyle(active ? MacTokens.accent : MacTokens.textSecondary)
                .frame(width: 32, height: 32)
                .background {
                    if active { Circle().fill(MacTokens.surfaceActive).matchedGeometryEffect(id: "selection", in: selection) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .iconHelp(page.help)
        .reorderHandle(page, in: reorder, among: pages) { target in
            SidebarArrangement.shared.change { $0.move(page, onto: target) }
        }
        .contextMenu {
            RouteOpenItems(route: page.route)
            Divider()
            if page != pages.first { Button("Move Left") { SidebarArrangement.shared.change { $0.step(page, by: -1, among: pages) } } }
            if page != pages.last { Button("Move Right") { SidebarArrangement.shared.change { $0.step(page, by: 1, among: pages) } } }
            Button("Hide \(page.title)") { SidebarArrangement.shared.change { $0.hide(.page(page)) } }
        }
        .accessibilityIdentifier("sidebar.nav.\(page.icon)")
    }
}
