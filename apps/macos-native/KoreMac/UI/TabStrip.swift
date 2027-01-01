import SwiftUI

/// The strip on the title bar's line above the page (workspace-tabs-strip):
/// sidebar toggle, back and forward, the tabs and a new tab.
struct TabStrip: View {
    @Environment(MacSession.self) private var session
    /// The front tab's pill glides to the tab brought forward.
    @Namespace private var front

    /// Where it starts: after the traffic lights, which full screen hides.
    static var lead: CGFloat { WindowChrome.shared.fullScreen ? SidebarAxis.titleBarLead : MacTokens.trafficLightClearance }
    /// The room its toggle and arrows take.
    static let controls: CGFloat = 3 * 28 + 2 * MacTokens.space1

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            controls
                // On the page's corner, what scrolls under them stays under.
                .background { Capsule().fill(MacTokens.surface.opacity(0.9)).opacity(session.controlsLieOnPage ? 1 : 0) }
            // Tabs in the sidebar: the line keeps only the toggle and the
            // arrows, as Tauri's (note-tabs-strip.tsx); the tab names the
            // page in the sidebar, the page its own title.
            if !session.tabsInSidebar {
                ScrollView(.horizontal) {
                    // One container for the strip's glass: the front tab's pill
                    // is the same glass from tab to tab, so it glides as the
                    // solid pill does.
                    GlassEffectContainer(spacing: MacTokens.space1) {
                        HStack(spacing: MacTokens.space1) {
                            ForEach(Array(session.tabs.enumerated()), id: \.element.id) { index, tab in
                                TabPill(tab: tab, index: index, active: tab.id == session.tabs[session.active].id, front: front)
                                    .transition(.opacity)
                            }
                            NewTabButton()
                        }
                    }
                    .padding(.horizontal, MacTokens.space1)
                    .animation(MacTokens.snappy, value: session.active)
                    .animation(MacTokens.snappy, value: session.tabs.map(\.id))
                }
                .scrollIndicators(.never)
                // Agents' capsules take their room first, down to one tab's.
                .frame(minWidth: 132)
            }
            Spacer(minLength: 0)
            if !session.tabsInSidebar { AgentCapsules().layoutPriority(1) }
        }
    }

    private var controls: some View {
        HStack(spacing: MacTokens.space1) {
            StripButton(icon: "PanelLeft", size: 14, help: "Toggle sidebar  ⌘\\") { session.showsSidebar.toggle() }
            StripButton(icon: "ChevronLeft", help: "Back  ⌘[") { session.goBack() }
                .disabled(!session.canGoBack)
                .modifier(HistoryMenu(pages: session.tabs[session.active].back) { session.goBack($0) })
            StripButton(icon: "ChevronRight", help: "Forward  ⌘]") { session.goForward() }
                .disabled(!session.canGoForward)
                .modifier(HistoryMenu(pages: session.tabs[session.active].forward) { session.goForward($0) })
        }
    }
}

/// Tauri's app-icon-button: a plain 28 pt icon, no fill until hovered
/// (surface-hover), the same on the strip, the sidebar's top row and page
/// headers. The panel toggles draw 14 pt, the rest 16.
/// The strip's +: a picker of what the new tab opens (Mario 2026-12-20,
/// "quando faccio new tab devo scegliere il tipo"). ⌥⌘T still opens Today.
struct NewTabButton: View {
    @State private var picking = false

    var body: some View {
        StripButton(icon: "Plus", help: "New tab  ⌥⌘T", active: picking) { picking = true }
            .accessibilityIdentifier("tabs.new")
            .popover(isPresented: $picking, arrowEdge: .bottom) { NewTabPicker { picking = false } }
    }
}

/// The kinds a tab opens on (PaneLauncher's picks), then any note by name.
struct NewTabPicker: View {
    let close: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        ChoicePicker(prompt: "Open in a new tab…", empty: "No page or note with that name.", rows: rows, close: close, width: 280)
    }

    private func rows(_ query: String) -> [PickerChoice] {
        let pages = PaneLauncher.picks.filter { query.isEmpty || $0.label.localizedStandardContains(query) }.map { pick in
            PickerChoice(id: "page:" + pick.label, section: query.isEmpty ? nil : "Pages", title: pick.label, face: .icon(pick.icon)) { session.newTab(pick.route) }
        }
        guard !query.isEmpty else { return pages }
        let notes = store.notes.filter { $0.matches(query) }.sorted { $0.modified > $1.modified }.prefix(6).map { note in
            PickerChoice(id: "note:" + note.path, section: "Notes", title: note.displayTitle, face: .icon("Note"),
                         trailing: note.folder.isEmpty ? nil : note.folder) { session.newTab(.note(note.path)) }
        }
        return pages + notes
    }
}

struct StripButton: View {
    let icon: String
    var size: CGFloat = 16
    /// The history arrows rest in the muted ink (Tauri's text-text-muted).
    var muted = false
    let help: String
    /// The page it opens is the one showing: accent ink on surface-active.
    var active = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            KoreIcon(name: icon, size: size)
                .foregroundStyle(!enabled ? MacTokens.textMuted.opacity(0.5) : active ? MacTokens.accent : hovering ? MacTokens.text : muted ? MacTokens.textMuted : MacTokens.textSecondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(active ? MacTokens.surfaceActive : hovering && enabled ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .iconHelp(help)
    }
}

extension String {
    /// A tooltip's name without its shortcut ("Settings  ⌘," reads
    /// "Settings"): what VoiceOver calls an icon-only button, whose icon is
    /// hidden from it.
    var spokenName: String {
        components(separatedBy: "  ").first ?? self
    }
}

extension View {
    /// The tooltip of an icon-only control, which is also its VoiceOver
    /// name (without the shortcut): one call so the two never drift apart.
    func iconHelp(_ text: String) -> some View {
        help(text).accessibilityLabel(text.spokenName)
    }
}

/// One tab: the page's title, its close button while it is in front or hovered.
private struct TabPill: View {
    let tab: MacTab
    let index: Int
    let active: Bool
    let front: Namespace.ID
    @Environment(MacSession.self) private var session
    @State private var hovering = false
    @AppStorage(MacLook.key) private var look = MacLook.standard

    /// A pill on Flat, Kore's rounded tab otherwise.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: look == .flat ? Self.height / 2 : MacTokens.radiusLg, style: .continuous)
    }
    private static let height: CGFloat = 28

    private var title: String {
        tab.tree.leaves.compactMap { tab.pane($0) }.map { session.title(of: $0.route) }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            // The page's mark (a split's own), or its number while ⌥⌘ is held; then
            // every pane's page in reading order.
            TabMark(tab: tab, index: index, active: active)
            // A pinned tab is its icon alone.
            if !tab.isPinned {
                Text(title)
                    .font(MacTokens.row)
                    .foregroundStyle(active ? MacTokens.text : MacTokens.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Button { session.close(tab.id) } label: {
                    KoreIcon(name: "Close", size: 12)
                        .foregroundStyle(MacTokens.textMuted)
                        .frame(width: 16, height: 16)
                        .contentShape(Circle())
                }
                .buttonStyle(.korePlain)
                .opacity(active || hovering ? 1 : 0)
                .help("Close tab  ⌘W")
                .accessibilityLabel("Close tab")
            }
        }
        .padding(.leading, tab.isPinned ? 0 : MacTokens.space3)
        .padding(.trailing, tab.isPinned ? 0 : MacTokens.space2)
        .frame(width: tab.isPinned ? 32 : tab.isSplit ? 200 : 128, height: Self.height)
        .help(tab.isPinned ? title : "")
        .background {
            if look.isGlass {
                Color.clear
            } else if active {
                shape.fill(MacTokens.surface)
                    .shadow(color: .black.opacity(look == .flat ? 0.05 : 0), radius: 1, y: 1)
                    .matchedGeometryEffect(id: "front", in: front)
            } else {
                shape.fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering)
            }
        }
        // On Flat the strip lies on the page's own surface: a hairline is
        // what makes a tab of it, the front one's the stronger (tab-pill.ts).
        .overlay {
            if look == .flat { shape.strokeBorder(MacTokens.border.opacity(active ? 1 : 0.6)).allowsHitTesting(false) }
        }
        .modifier(TabGlass(active: active, front: front))
        // One element per tab named by its pages, its close button inside
        // (VoiceOver read none of the strip's titles).
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("tab.item")
        .accessibilityAddTraits(active ? .isSelected : [])
        .contentShape(shape)
        .onTapGesture { session.select(tab.id) }
        .modifier(TabClicks(tab: tab.id))
        .onHover { hovering = $0 }
        // Dragged along the strip it takes another tab's place; onto a pane,
        // it opens there or beside (PaneArea).
        .draggable(TabDrag(tab: tab.id)) {
            Text(title)
                .font(MacTokens.font(MacTokens.textXs, .medium))
                .lineLimit(1)
                .padding(.horizontal, MacTokens.space3)
                .frame(height: Self.height)
                .background(shape.fill(MacTokens.surface))
        }
        .dropDestination(for: TabDrag.self) { drags, _ in
            guard let id = drags.first?.tab else { return false }
            withAnimation(MacTokens.snappy) { session.moveTab(id, to: tab.id) }
            return true
        }
        .contextMenu { MenuItems(items: MenuAction.tab(tab, in: session)) }
    }
}

/// The clicks a tab takes besides the plain one, in the strip and in the
/// sidebar: a double click pins it, the middle button closes it.
struct TabClicks: ViewModifier {
    let tab: MacTab.ID
    @Environment(MacSession.self) private var session

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(TapGesture(count: 2).onEnded { withAnimation(MacTokens.snappy) { session.togglePin(tab) } })
            .background(MiddleClick(covered: { session.keysAreCovered }) { session.close(tab) })
    }
}

/// Hears the middle button over the tab it stands behind. It listens to the
/// window's events and lies over nothing: a view over the tab, even one that
/// lets every click through, takes the tab's place for VoiceOver.
struct MiddleClick: NSViewRepresentable {
    /// Whether a dialog or a card stands over the window.
    let covered: () -> Bool
    let action: () -> Void

    func makeNSView(context: Context) -> Listener { Listener() }
    func updateNSView(_ view: Listener, context: Context) {
        view.covered = covered
        view.action = action
    }

    final class Listener: NSView {
        var covered: () -> Bool = { false }
        var action: () -> Void = {}
        private var pressed = false
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func accessibilityHitTest(_ point: NSPoint) -> Any? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            pressed = false
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) { [weak self] event in
                guard let self, event.buttonNumber == 2 else { return event }
                let lands = event.window === self.window && self.holds(self.convert(event.locationInWindow, from: nil))
                return self.takes(down: event.type == .otherMouseDown, here: lands) ? nil : event
            }
        }

        /// Inside its own edges, and scrolled into sight.
        private func holds(_ point: NSPoint) -> Bool {
            !isHiddenOrHasHiddenAncestor && bounds.contains(point) && visibleRect.contains(point)
        }

        /// One click is a press and a release on the same tab. Answers whether it is this one's.
        func takes(down: Bool, here: Bool) -> Bool {
            let mine = here && !covered()
            if down {
                pressed = mine
                return mine
            }
            defer { pressed = false }
            guard mine, pressed else { return false }
            action()
            return true
        }
    }
}

/// With glass on, the front tab is a glass pill tinted with the page's
/// surface; the others stay bare text on the glass ground.
private struct TabGlass: ViewModifier {
    let active: Bool
    let front: Namespace.ID
    @AppStorage(MacLook.key) private var look = MacLook.standard

    func body(content: Content) -> some View {
        if look.isGlass && active {
            content.koreGlass(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous), tint: MacTokens.surface.opacity(0.6))
                .glassEffectID("front", in: front)
        } else {
            content
        }
    }
}
