import AppKit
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
        case (.allNotes, .note), (.canvases, .canvas), (.graph, .graphPart): true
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
/// order; the right click moves or hides one. The ones a narrow column has
/// no room for are in the ••• at its end (`NavFit`).
struct NavRow: View {
    @Environment(MacSession.self) private var session
    @State private var reorder = Reorder<SidebarPage>(.horizontal, space: "sidebar.nav")
    /// The selected button's disc glides to the one chosen.
    @Namespace private var selection

    var body: some View {
        SidebarPages { pages in
            let room = NavFit.shown(of: pages.count, in: session.sidebarWidth - 2 * SidebarAxis.inset)
            let shown = Array(pages.prefix(room))
            HStack(spacing: NavFit.gap) {
                ForEach(shown, id: \.self) { page in
                    button(page, among: pages, shown: shown)
                        .reorderSlot(page, in: reorder)
                        .transition(.opacity)
                }
                if shown.count < pages.count {
                    // At the column's end, as a toolbar's own overflow, over the controls below it.
                    more(Array(pages.dropFirst(room)))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SidebarAxis.inset)
            .coordinateSpace(.named(reorder.space))
            .animation(MacTokens.snappy, value: room)
        }
        .animation(MacTokens.snappy, value: session.route)
    }

    private func button(_ page: SidebarPage, among pages: [SidebarPage], shown: [SidebarPage]) -> some View {
        let active = page.holds(session.route)
        return Button { session.open(page.route) } label: {
            face(page.icon, active: active)
        }
        .buttonStyle(.korePlain)
        .iconHelp(page.help)
        .reorderHandle(page, in: reorder, among: shown) { target in
            SidebarArrangement.shared.change { $0.move(page, onto: target) }
        }
        .contextMenu { MenuItems(items: actions(page, among: pages)) }
        .accessibilityIdentifier("sidebar.nav.\(page.icon)")
    }

    private func actions(_ page: SidebarPage, among pages: [SidebarPage]) -> [MenuAction] {
        let arrangement = SidebarArrangement.shared
        var arrange: [MenuAction] = []
        if page != pages.first { arrange.append(.button("Move left", icon: "ArrowLeft") { arrangement.change { $0.step(page, by: -1, among: pages) } }) }
        if page != pages.last { arrange.append(.button("Move right", icon: "ArrowRight") { arrangement.change { $0.step(page, by: 1, among: pages) } }) }
        arrange.append(.button("Hide \(page.title)", icon: "EyeClosed") { arrangement.change { $0.hide(.page(page)) } })
        return MenuAction.groups(MenuAction.open(page.route, in: session), arrange)
    }

    /// The pages past the row's end. It wears the selection while one of them is in front.
    private func more(_ pages: [SidebarPage]) -> some View {
        Menu {
            ForEach(pages, id: \.self) { page in
                Toggle(isOn: Binding(get: { page.holds(session.route) }, set: { _ in session.open(page.route) })) {
                    Label { Text(page.title) } icon: {
                        if let icon = NSImage.kore(page.icon, size: MacTokens.sidebarIcon, color: .labelColor) { Image(nsImage: icon) }
                    }.menuIcon()
                }
            }
        } label: {
            face("MoreHorizontal", active: pages.contains { $0.holds(session.route) })
        }
        .menuStyle(.button)
        .buttonStyle(.korePlain)
        .menuIndicator(.hidden)
        .fixedSize()
        .iconHelp("More pages")
        .accessibilityIdentifier("sidebar.nav.more")
    }

    private func face(_ icon: String, active: Bool) -> some View {
        KoreIcon(name: icon)
            .foregroundStyle(active ? MacTokens.accent : MacTokens.textSecondary)
            .frame(width: NavFit.button, height: NavFit.button)
            .background {
                if active { Circle().fill(MacTokens.surfaceActive).matchedGeometryEffect(id: "selection", in: selection) }
            }
            .contentShape(Circle())
    }
}
