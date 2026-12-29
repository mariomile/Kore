import AppKit
import SwiftUI

/// What a page's button shows and opens, the same in the open sidebar and in
/// the collapsed strip (Tauri's navRowSpec).
@MainActor extension SidebarPage {
    var icon: String { route.tabIcon }

    /// The tooltip: its name and its shortcut.
    var help: String {
        switch self {
        case .daily: "\(title)  ⌘D"
        case .allNotes: "\(title)  ⌘⇧A"
        case .tasks: "\(title)  ⌘T"
        case .chat: "\(title)  ⌘J"
        case .graph, .canvases, .memory, .livePages, .bases, .insights, .activity, .browser: title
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
        case .livePages: .livePages
        case .bases: .base("", nil)
        case .insights: .insights
        case .activity: .activity
        case .browser: .browser
        }
    }

    /// The page in front is this one, or lives in it: a note in All notes, a
    /// day in Daily notes, a canvas in Canvases.
    func holds(_ front: MacRoute) -> Bool {
        switch (self, front) {
        case (.daily, _): front.isDaily
        case (.allNotes, .note), (.canvases, .canvas), (.bases, .base), (.graph, .graphPart): true
        default: front == route
        }
    }
}

/// A vault's pages as a row, or the closed sidebar's strip, with buttons for
/// `room` of them shows them.
struct PageRow {
    /// Every page this vault has, in the person's order.
    let available: [SidebarPage]
    /// The ones the person keeps in the row, whether or not they all fit.
    let kept: [SidebarPage]
    let room: Int

    /// The ones with a button.
    var shown: [SidebarPage] { Array(kept.prefix(room)) }
    /// The others, in the •••: no page is ever out of reach.
    var more: [SidebarPage] {
        let shown = shown
        return available.filter { !shown.contains($0) }
    }
}

/// The vault's pages, split between buttons and •••. Memory is one of them
/// only in a vault with a memory kit (Tauri's useVisibleSidebarNav).
struct SidebarPages<Content: View>: View {
    let room: Int
    @ViewBuilder let content: (PageRow) -> Content
    @Environment(VaultStore.self) private var store
    @State private var memoryKit = false

    var body: some View {
        let layout = SidebarArrangement.shared.layout
        content(PageRow(available: layout.pages.filter(isHere), kept: layout.shownPages.filter(isHere), room: room))
            .task(id: store.vault.root) {
                memoryKit = await MemoryStore.isSetUp(root: store.vault.root)
            }
    }

    private func isHere(_ page: SidebarPage) -> Bool { page != .memory || memoryKit }
}

/// The sidebar's top row (sidebar-nav.tsx): round buttons, the chosen one on
/// surface-active in the accent. A drag puts them in any order; the right
/// click moves one, or takes it out of the row. Every other page is in the
/// ••• at its end (`NavFit`).
struct NavRow: View {
    @Environment(MacSession.self) private var session
    @State private var reorder = Reorder<SidebarPage>(.horizontal, space: "sidebar.nav")
    /// The selected button's disc glides to the one chosen.
    @Namespace private var selection

    var body: some View {
        SidebarPages(room: NavFit.room(in: session.sidebarWidth)) { row in
            HStack(spacing: NavFit.gap) {
                ForEach(row.shown, id: \.self) { page in
                    button(page, in: row)
                        .reorderSlot(page, in: reorder)
                        .transition(.opacity)
                }
                // At the column's end, as a toolbar's own overflow, over the controls below it.
                MorePages(row: row) { active in face("MoreHorizontal", active: active) }
                    .accessibilityIdentifier("sidebar.nav.more")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NavFit.inset)
            .coordinateSpace(.named(reorder.space))
            .animation(MacTokens.snappy, value: row.room)
        }
        .animation(MacTokens.snappy, value: session.route)
    }

    private func button(_ page: SidebarPage, in row: PageRow) -> some View {
        let active = page.holds(session.route)
        return Button { session.open(page.route) } label: {
            face(page.icon, active: active)
        }
        .buttonStyle(.korePlain)
        .iconHelp(page.help)
        .reorderHandle(page, in: reorder, among: row.shown) { target in
            SidebarArrangement.shared.change { $0.move(page, onto: target) }
        }
        .contextMenu { MenuItems(items: actions(page, among: row.kept)) }
        .accessibilityIdentifier("sidebar.nav.\(page.icon)")
    }

    private func actions(_ page: SidebarPage, among pages: [SidebarPage]) -> [MenuAction] {
        let arrangement = SidebarArrangement.shared
        var arrange: [MenuAction] = []
        if page != pages.first { arrange.append(.button("Move left", icon: "ArrowLeft") { arrangement.change { $0.step(page, by: -1, among: pages) } }) }
        if page != pages.last { arrange.append(.button("Move right", icon: "ArrowRight") { arrangement.change { $0.step(page, by: 1, among: pages) } }) }
        arrange.append(.button("Move to More pages", icon: "MoreHorizontal") { arrangement.change { $0.hide(page) } })
        return MenuAction.groups(MenuAction.open(page.route, in: session), arrange)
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

/// The ••• that ends the row and the strip: every page without a button
/// there, and the way to give it one. It wears the selection while one of
/// them is in front.
struct MorePages<Face: View>: View {
    let row: PageRow
    @ViewBuilder let face: (_ active: Bool) -> Face
    @Environment(MacSession.self) private var session

    var body: some View {
        let more = row.more
        Menu {
            ForEach(more, id: \.self) { page in
                Toggle(isOn: Binding(get: { page.holds(session.route) }, set: { _ in session.open(page.route) })) { label(page.title, page.icon) }
            }
            Divider()
            Menu {
                ForEach(more, id: \.self) { page in
                    Button { keep(page) } label: { label(page.title, page.icon) }
                }
            } label: { label("Show in sidebar", "Plus") }
        } label: {
            face(more.contains { $0.holds(session.route) })
        }
        .menuStyle(.button)
        .buttonStyle(.korePlain)
        .menuIndicator(.hidden)
        .fixedSize()
        .iconHelp("More pages")
    }

    private func label(_ title: String, _ icon: String) -> some View {
        Label { Text(title) } icon: {
            if let icon = NSImage.kore(icon, size: MacTokens.sidebarIcon, color: .labelColor) { Image(nsImage: icon) }
        }.menuIcon()
    }

    /// Gives `page` a button. In a full row one page makes way for it, and a notice says which.
    private func keep(_ page: SidebarPage) {
        let arrangement = SidebarArrangement.shared, before = arrangement.layout
        var pushed: SidebarPage?
        arrangement.change { pushed = $0.show(page, room: row.room, available: row.available) }
        guard let pushed else { return }
        session.notify("\(pushed.title) moved to More pages") { arrangement.change { $0 = before } }
    }
}
