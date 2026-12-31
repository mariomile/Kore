import SwiftUI

/// Kore's tab bar. On iPhone four bare icons over the fading page: Daily,
/// Notes, Tasks and Chat, the open one on a pill that slides. Holding one
/// shows its menu (`TabHold`), whose last row makes something new. On iPad a
/// glass rail down the left, with New at its foot.
struct KoreTabBar: View {
    /// What a list leaves free at its end so its last row can scroll above
    /// the floating bar (the bar's inset does not reach the lists inside the
    /// tab stacks).
    static let clearance: CGFloat = 56
    static let chatSource = "chat"

    @Binding var tab: AppTab
    let reselect: (AppTab) -> Void
    /// A second tap on the tab within a moment (Tauri's double tap): Daily
    /// writes at the end of today, Notes searches, Tasks searches.
    let doubleTap: (AppTab) -> Void
    let chat: () -> Void
    /// The rail's New; held, it speaks into today's note, which comes on screen.
    let new: () -> Void
    let showToday: () -> Void
    /// What holding a tab offers, asked when it is held.
    let menu: (TabHold.Slot) -> HoldMenu
    /// What VoiceOver starts from any of the tabs.
    let actions: [HoldMenu.Item]
    /// On iPad (a regular width) the bar stands as a rail on the left.
    let vertical: Bool
    /// Where the chat zooms from: the Chat button.
    let chatZoom: Namespace.ID

    /// Tauri's use-double-tap window: 450 ms.
    @State private var lastTap: (tab: AppTab, at: Date)?

    var body: some View {
        Group {
            if vertical {
                TabRail(tab: tab, new: new, showToday: showToday) { slot($0) }
            } else {
                BareTabs(tab: tab) { slot($0) }
            }
        }
        // One press for the whole bar: a tap, or a hold that slides from tab to tab.
        .gesture(TabHoldPress())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TabHold.shared.bar = $0 }
        .koreFeedback(.selection, trigger: tab)
        // A slide along the bar switches tabs under its own menu: only a
        // switch from elsewhere closes it.
        .onChange(of: tab) { _, _ in if !TabHold.shared.pressing { TabHold.shared.close() } }
        .onAppear {
            TabHold.shared.onTap = press
            TabHold.shared.onTab = show
            TabHold.shared.onChat = chat
            TabHold.shared.menu = menu
        }
    }

    /// What a tab is to a finger and to VoiceOver: a tap opens it, holding it
    /// shows its menu, and the finger slides on to the next one's. The bar's
    /// one recognizer (`TabHoldPress`) reads both.
    private func slot(_ slot: TabHold.Slot) -> TabSlot {
        TabSlot(slot: slot, selected: slot == .tab(tab), actions: actions, chatZoom: chatZoom) { press(slot) }
    }

    private func press(_ slot: TabHold.Slot) {
        switch slot {
        case .tab(let item): select(item)
        case .chat: chat()
        }
    }

    private func show(_ item: AppTab) {
        if tab != item { PerfBench.untilNextFrame("tab_switch") }
        withAnimation(.koreSnappy) { tab = item }
    }

    private func select(_ item: AppTab) {
        let now = Date()
        if let last = lastTap, last.tab == item, tab == item, now.timeIntervalSince(last.at) < 0.45 {
            lastTap = nil
            doubleTap(item)
            return
        }
        lastTap = (item, now)
        if tab == item { reselect(item) }
        show(item)
    }
}

/// How a tab answers and is spoken, whatever it looks like.
private struct TabSlot: ViewModifier {
    let slot: TabHold.Slot
    let selected: Bool
    let actions: [HoldMenu.Item]
    let chatZoom: Namespace.ID
    let press: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(Capsule())
            .modifier(ChatZoomSource(chat: slot == .chat, zoom: chatZoom))
            .accessibilityElement()
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { press() }
            .accessibilityLabel(slot.title)
            .tabHoldSlot(slot, actions: actions)
    }
}

/// Chat grows out of its icon and shrinks back into it.
private struct ChatZoomSource: ViewModifier {
    let chat: Bool
    let zoom: Namespace.ID

    func body(content: Content) -> some View {
        if chat {
            content.matchedTransitionSource(id: KoreTabBar.chatSource, in: zoom) { $0.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)) }
        } else {
            content
        }
    }
}

private extension TabHold.Slot {
    static let bar: [Self] = AppTab.allCases.map(Self.tab) + [.chat]

    var title: String {
        switch self {
        case .tab(let tab): tab.title
        case .chat: "Chat"
        }
    }

    var icon: String {
        switch self {
        case .tab(let tab): tab.icon
        case .chat: "Chat"
        }
    }
}

/// The iPhone's: four icons on the page itself.
private struct BareTabs: View {
    let tab: AppTab
    let slot: (TabHold.Slot) -> TabSlot
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 10) {
            ForEach(TabHold.Slot.bar, id: \.self) { item in
                if item == .tab(.all) {
                    // Sync has something to say: a mark on the notes' own icon.
                    SyncStatusReader { line in
                        icon(item, sync: line?.kind)
                            .modifier(slot(item))
                            .accessibilityValue(line?.label ?? "")
                    }
                } else {
                    icon(item).modifier(slot(item))
                }
            }
        }
    }

    private func icon(_ item: TabHold.Slot, sync: SyncStatusLine.Kind? = nil) -> some View {
        let selected = item == .tab(tab)
        return KoreIcon(name: item.icon, size: 24)
            .foregroundStyle(Color(token: selected ? Tokens.text : Tokens.textSecondary))
            .overlay(alignment: .topTrailing) {
                if let sync { SyncStatusMark(kind: sync).offset(x: 9, y: -6) }
            }
            .frame(width: 68, height: KoreLayout.target)
            .background {
                if selected {
                    Capsule()
                        .fill(Color(token: Tokens.surfaceActive))
                        .matchedGeometryEffect(id: "tab", in: selection)
                }
            }
    }
}

/// The iPad's: a glass capsule with the tabs, and one with Chat and New.
private struct TabRail: View {
    let tab: AppTab
    let new: () -> Void
    let showToday: () -> Void
    let slot: (TabHold.Slot) -> TabSlot
    @Namespace private var selection

    var body: some View {
        GlassEffectContainer(spacing: Tokens.space4) {
            VStack(spacing: Tokens.space3) {
                VStack(spacing: 0) {
                    ForEach(AppTab.allCases, id: \.self) { item in
                        KoreIcon(name: item.icon, size: 26)
                            .foregroundStyle(Color(token: tab == item ? Tokens.text : Tokens.textSecondary))
                            .frame(width: 48, height: 56)
                            .background {
                                if tab == item {
                                    Capsule()
                                        .fill(Color(token: Tokens.surfaceActive))
                                        .matchedGeometryEffect(id: "tab", in: selection)
                                }
                            }
                            .modifier(slot(.tab(item)))
                    }
                }
                .padding(Tokens.space1)
                .glassEffect(.regular.interactive(), in: .capsule)
                Spacer(minLength: 0)
                VStack(spacing: Tokens.space1) {
                    KoreIcon(name: "Chat", size: 26)
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .frame(width: 48, height: 48)
                        .modifier(slot(.chat))
                    SpeakButton(label: "New", tap: new, showToday: showToday) { listening in
                        KoreIcon(name: listening ? "Microphone" : "Plus", size: 26)
                            .foregroundStyle(Color(token: Tokens.surface))
                            .contentTransition(.opacity)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Color(token: Tokens.text)))
                    }
                }
                .padding(Tokens.space1)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .padding(.vertical, Tokens.space4)
        .padding(.leading, Tokens.space3)
    }
}
