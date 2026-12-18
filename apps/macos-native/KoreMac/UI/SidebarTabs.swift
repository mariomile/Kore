import SwiftUI
import UniformTypeIdentifiers

extension MacRoute {
    /// The mark a tab carries (Tauri's open-tab-icon.tsx): the same glyph as
    /// the page's row in the sidebar.
    var tabIcon: String {
        switch self {
        case .today, .day: "Pencil"
        case .allNotes, .note: "Note"
        case .tasks: "Checklist"
        case .graph: "Graph"
        case .chat: "Chat"
        case .folder: "Folder"
        case .type: "Layers"
        case .tag: "Hash"
        case .canvases, .canvas: "Layers"
        case .memory: "Notebook"
        case .insights: "Sym-chart"
        case .activity: "History"
        case .trash: "Trash"
        case .base: "LayoutGrid"
        case .file(let path): path.lowercased().hasSuffix(".html") ? "Globe" : "Note"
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

    var body: some View {
        Shelf(title: "Tabs") {
            // Tauri's list sits 8 pt under its title (mt-2).
            Color.clear.frame(height: 7)
            ForEach(session.tabs) { tab in
                SidebarTabRow(tab: tab, active: tab.id == session.tabs[session.active].id)
                    .transition(.opacity)
            }
            SidebarRow(icon: "Plus", label: "New tab", active: false) { session.newTab() }
                .foregroundStyle(MacTokens.textMuted)
                .help("New tab  ⇧⌘T")
        }
        .animation(MacTokens.snappy, value: session.tabs.map(\.id))
    }
}

private struct SidebarTabRow: View {
    let tab: MacTab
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
            KoreIcon(name: tab.isSplit ? "SplitRight" : tab.route.tabIcon)
                .foregroundStyle(active ? MacTokens.accent : MacTokens.textSecondary)
                .frame(width: MacTokens.sidebarIcon, height: MacTokens.sidebarIcon)
            // A split names its focused page, and the pages beside it under it.
            VStack(alignment: .leading, spacing: 0) {
                Text(session.title(of: tab.route))
                    .font(MacTokens.row)
                    .foregroundStyle(active ? MacTokens.text : MacTokens.text.opacity(0.85))
                if let beside {
                    Text(beside)
                        .font(MacTokens.font(MacTokens.text2xs))
                        .foregroundStyle(MacTokens.textMuted)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 0)
            Button { session.close(tab.id) } label: {
                KoreIcon(name: "Close", size: 12)
                    .foregroundStyle(MacTokens.textMuted)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(hovering ? MacTokens.surfaceHover : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(KorePress())
            .opacity(active || hovering ? 1 : 0)
            .help("Close tab  ⌘W")
            .accessibilityLabel("Close tab")
        }
        .padding(.leading, MacTokens.space2)
        .padding(.trailing, MacTokens.space1)
        .frame(height: beside == nil ? MacTokens.sidebarRow : MacTokens.sidebarRow + 12)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
            .fill(active ? MacTokens.surfaceActive : hovering || targeted ? MacTokens.surfaceHover : .clear)
            .toneFade(hovering).animation(MacTokens.snappy, value: active))
        .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        .onTapGesture { session.select(tab.id) }
        .onHover { hovering = $0 }
        .help(session.title(of: tab.route))
        .draggable(tab.id.uuidString) {
            Text(session.title(of: tab.route))
                .font(MacTokens.row)
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.sidebarRow)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surface))
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)) else { return false }
            withAnimation(MacTokens.snappy) { session.moveTab(id, to: tab.id) }
            return true
        } isTargeted: { targeted = $0 }
        .contextMenu {
            Button("Close Tab") { session.close(tab.id) }
            Button("Close Other Tabs") { session.closeOthers(tab.id) }
                .disabled(session.tabs.count < 2)
            Button("Duplicate Tab") { session.newTab(tab.route) }
            Divider()
            Button("New Tab") { session.newTab() }
            RouteFileItems(route: tab.route)
        }
    }
}

/// The sidebar's top row while the tabs live in it: the strip's own controls
/// (hide the sidebar, back and forward) join the traffic lights, and the
/// search takes a row of its own below.
struct SidebarStripControls: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            StripButton(icon: "PanelLeft", size: 14, help: "Toggle sidebar  ⌘\\") { session.showsSidebar.toggle() }
            StripButton(icon: "ChevronLeft", muted: true, help: "Back  ⌘[") { session.goBack() }
                .disabled(!session.canGoBack)
            StripButton(icon: "ChevronRight", muted: true, help: "Forward  ⌘]") { session.goForward() }
                .disabled(!session.canGoForward)
        }
    }
}

/// The collapsed sidebar (Tauri's sidebar-collapsed-rail.tsx): a 44 pt strip
/// under the traffic lights with search, the audio memo, the primary
/// destinations in the open sidebar's order, then the vault's swatch (which
/// opens the sidebar again) and Settings, all on one axis.
struct CollapsedRail: View {
    static let width: CGFloat = 44
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(spacing: MacTokens.space1) {
            Color.clear.frame(height: MacTokens.titleBar)
            RailButton(icon: "Search", help: "Search  ⌘K") { session.showsQuickOpen = true }
            AudioMemoButton()
                .frame(width: 32, height: 32)
            VStack(spacing: MacTokens.space1) {
                RailButton(icon: "Pencil", help: "Daily notes  ⌘D", active: session.route.isDaily) { session.go(.today) }
                RailButton(icon: "Note", help: "All notes  ⌘⇧A", active: session.route == .allNotes) { session.go(.allNotes) }
                RailButton(icon: "Checklist", help: "Tasks  ⌘T", active: session.route == .tasks) { session.go(.tasks) }
                RailButton(icon: "Chat", help: "Chat  ⌘J", active: session.route == .chat) { session.go(.chat) }
                RailButton(icon: "Graph", help: "Graph", active: session.route == .graph) { session.go(.graph) }
            }
            .padding(.top, MacTokens.space3)
            Spacer(minLength: 0)
            Button { session.showsSidebar = true } label: {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(MacTokens.accentFill)
                    .frame(width: 14, height: 14)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(KorePress())
            .help("\(session.vaultName)  ⌘\\")
            .accessibilityLabel("Show sidebar")
            RailButton(icon: "Settings", help: "Settings  ⌘,", active: session.showsSettings) { session.showsSettings = true }
                .settingsOrigin(sidebarOpen: false)
            .padding(.bottom, MacTokens.space3)
        }
        .padding(.leading, MacTokens.space2)
        .frame(width: Self.width)
    }
}

/// A round 32 pt rail button: the selected one a step in the surface ramp,
/// its icon in the accent (as the open sidebar's nav row).
private struct RailButton: View {
    let icon: String
    let help: String
    var active = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            KoreIcon(name: icon)
                .foregroundStyle(active ? MacTokens.accent : hovering ? MacTokens.text : MacTokens.textSecondary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(active ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                .contentShape(Circle())
        }
        .buttonStyle(KorePress())
        .onHover { hovering = $0 }
        .iconHelp(help)
    }
}
