import SwiftUI
import UniformTypeIdentifiers

extension MacRoute {
    /// The mark a tab carries (Tauri's open-tab-icon.tsx): the same glyph as
    /// the page's row in the sidebar.
    @MainActor var tabIcon: String {
        switch self {
        case .today, .day: "Pencil"
        case .allNotes, .note: "Note"
        case .tasks: "Checklist"
        case .graph, .graphPart, .localGraph: "Graph"
        case .similar: "Notes"
        case .chat: "Chat"
        case .folder: "Folder"
        case .type: "Layers"
        case .tag: "Hash"
        case .canvases, .canvas: "Layers"
        case .livePages: "Sym-pulse"
        case .memory: "Notebook"
        case .insights: "Sym-chart"
        case .activity: "History"
        case .trash: "Trash"
        case .base: "LayoutGrid"
        case .file(let path): MacSession.current?.store?.pages.entry(path)?.symbol ?? (path.lowercased().hasSuffix(".html") ? "Globe" : "Note")
        case .outside(let path): OutsideFile.kind(of: (path as NSString).pathExtension)?.icon ?? "Note"
        case .library: "Book"
        case .browser: "Globe"
        case .launcher: "SplitRight"
        }
    }
}

/// The open tabs as a sidebar shelf (Tauri's sidebar-tabs.tsx), when
/// Settings > Appearance > Tabs in sidebar takes them out of the strip: the
/// tabs in strip order, a click opens, the × closes (the one in front keeps
/// it, the others show it on hover), a drag reorders, the right click is the
/// strip's own tab menu; "New tab" at the foot.
struct SidebarTabs: View {
    @Environment(MacSession.self) private var session
    @State private var newTabOpen = false

    var body: some View {
        Shelf(title: "Tabs") {
            // Tauri's list sits 8 pt under its title (mt-2).
            Color.clear.frame(height: 7)
            ForEach(Array(session.tabs.enumerated()), id: \.element.id) { index, tab in
                SidebarTabRow(tab: tab, index: index, active: tab.id == session.tabs[session.active].id)
                    .transition(.opacity)
            }
            SidebarRow(icon: "Plus", label: "New tab", active: newTabOpen) { newTabOpen = true }
                .foregroundStyle(MacTokens.textMuted)
                .help("New tab  ⌥⌘T")
                .accessibilityIdentifier("tabs.new")
                .popover(isPresented: $newTabOpen, arrowEdge: .trailing) { NewTabPicker { newTabOpen = false } }
        }
        .animation(MacTokens.snappy, value: session.tabs.map(\.id))
    }
}

private struct SidebarTabRow: View {
    let tab: MacTab
    let index: Int
    let active: Bool
    @Environment(MacSession.self) private var session
    @State private var hovering = false
    @State private var targeted = false

    /// The other panes of a split, in reading order.
    private var beside: String? {
        guard tab.isSplit else { return nil }
        return tab.tree.leaves.filter { $0 != tab.focus }.compactMap { tab.pane($0) }
            .map { session.title(of: $0.route) }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            TabMark(tab: tab, index: index, active: active, size: MacTokens.sidebarIcon, rest: MacTokens.textSecondary)
                .frame(width: MacTokens.sidebarIcon, height: MacTokens.sidebarIcon)
            // A split names its focused page, and the pages beside it under it.
            VStack(alignment: .leading, spacing: 0) {
                Text(session.title(of: tab.route))
                    .font(MacTokens.row)
                    .foregroundStyle(active ? MacTokens.text : MacTokens.text.opacity(0.85))
                    .accessibilityIdentifier("tabs.row.title")
                if let beside {
                    Text(beside)
                        .font(MacTokens.font(MacTokens.text2xs))
                        .foregroundStyle(MacTokens.textMuted)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 0)
            // A pinned tab has no ×.
            if !tab.isPinned {
                Button { session.close(tab.id) } label: {
                    KoreIcon(name: "Close", size: 12)
                        .foregroundStyle(MacTokens.textMuted)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(hovering ? MacTokens.surfaceHover : .clear))
                        .contentShape(Circle())
                }
                .buttonStyle(.korePlain)
                .opacity(active || hovering ? 1 : 0)
                .help("Close tab  ⌘W")
                .accessibilityLabel("Close tab")
                .accessibilityIdentifier(active ? "tabs.close.front" : "tabs.close")
            }
        }
        .padding(.leading, MacTokens.space2)
        .padding(.trailing, SidebarAxis.glyphPad(20))
        .frame(height: beside == nil ? MacTokens.sidebarRow : MacTokens.sidebarRow + 12)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
            .fill(active ? MacTokens.surfaceActive : hovering || targeted ? MacTokens.surfaceHover : .clear)
            .toneFade(hovering).animation(MacTokens.snappy, value: active))
        .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        .onTapGesture { session.select(tab.id) }
        .modifier(TabClicks(tab: tab.id))
        .onHover { hovering = $0 }
        .help(session.title(of: tab.route))
        .draggable(TabDrag(tab: tab.id)) {
            Text(session.title(of: tab.route))
                .font(MacTokens.row)
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.sidebarRow)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surface))
        }
        .dropDestination(for: TabDrag.self) { drags, _ in
            guard let id = drags.first?.tab else { return false }
            withAnimation(MacTokens.snappy) { session.moveTab(id, to: tab.id) }
            return true
        } isTargeted: { targeted = $0 }
        .contextMenu { MenuItems(items: MenuAction.tab(tab, in: session)) }
    }
}

/// The collapsed sidebar (Tauri's sidebar-collapsed-rail.tsx): a 48 pt strip
/// under the traffic lights with search, the audio memo, the primary
/// destinations in the open sidebar's order, then the vault's swatch (which
/// opens the sidebar again) and Settings, all on one axis.
struct CollapsedRail: View {
    /// The strip shows 48 pt up to the page in every look, 8 on each side of
    /// its buttons; the page's own gutter is part of them.
    static var width: CGFloat { 48 - MacLook.current.gutter }
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var room = NavFit.room(inStrip: .infinity)

    var body: some View {
        VStack(spacing: MacTokens.space1) {
            RailButton(icon: "Search", help: "Search  ⌘K") { session.showsQuickOpen = true }
            AudioMemoButton()
            SidebarPages(room: room) { row in
                VStack(spacing: MacTokens.space1) {
                    ForEach(row.shown, id: \.self) { page in
                        RailButton(icon: page.icon, help: page.help, active: page.holds(session.route)) { session.go(page.route) }
                    }
                    MorePages(row: row) { active in RailFace(icon: "MoreHorizontal", active: active) }
                        .accessibilityIdentifier("rail.more")
                }
            }
            .padding(.top, MacTokens.space3)
            SidebarEdge().frame(maxHeight: .infinity)
            // The strip over the page names the agents at work; with the tabs
            // in the sidebar that is where their sentences are.
            if session.tabsInSidebar {
                ForEach(session.agents.picture) { agent in
                    Button { session.sidebarPeek.show() } label: {
                        AgentAvatar(agent: agent.agent, working: agent.isWorking).frame(width: 32, height: 32).contentShape(Circle())
                    }
                    .buttonStyle(.korePlain)
                    .iconHelp("\(agent.agent) \(agent.line(daily: store.daily))")
                    .transition(.opacity)
                }
            }
            Button { session.showsSidebar = true } label: {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(MacTokens.accentFill)
                    .frame(width: 14, height: 14)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.korePlain)
            .help("\(session.vaultName)  ⌘\\")
            .accessibilityLabel("Show sidebar")
            RailButton(icon: "Settings", help: "Settings  ⌘,", active: session.showsSettings) { session.showsSettings = true }
            .padding(.bottom, MacTokens.space3)
        }
        .padding(.top, MacTokens.space1)
        .padding(.leading, SidebarAxis.inset)
        .frame(width: Self.width, alignment: .leading)
        .overlay(alignment: .leading) { SidebarEdge().frame(width: SidebarAxis.inset) }
        // The height it is given, not the one its buttons would like.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: Int.self) { NavFit.room(inStrip: $0.size.height) } action: { room = $0 }
    }
}

/// A round 32 pt rail button: the selected one a step in the surface ramp,
/// its icon in the accent (as the open sidebar's nav row).
private struct RailButton: View {
    let icon: String
    let help: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { RailFace(icon: icon, active: active) }
            .buttonStyle(.korePlain)
            .iconHelp(help)
    }
}

/// What a strip's button shows, a menu's too.
private struct RailFace: View {
    let icon: String
    var active = false
    @State private var hovering = false

    var body: some View {
        KoreIcon(name: icon)
            .foregroundStyle(active ? MacTokens.accent : hovering ? MacTokens.text : MacTokens.textSecondary)
            .frame(width: 32, height: 32)
            .background(Circle().fill(active ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}
