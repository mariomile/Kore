import SwiftUI
import UIKit

/// Hold a tab and slide along the bar (UX pass 2026-12-20, from the Claude
/// app): the page switches to the tab under the finger as it goes (Mario
/// 2026-12-21, Tasks too), its recents menu comes up over it, a pill over the
/// bar names it, and letting go on a row opens it. Let go on the bar and the
/// menu stays for a tap; a tap anywhere else closes it. On the iPad's rail
/// the menu stands beside the bar, and its heading names the tab.
@MainActor @Observable
final class TabHold {
    static let shared = TabHold()

    /// What a hold lands on: one of the three tabs, or Chat.
    enum Slot: Hashable {
        case tab(AppTab)
        case chat

        var title: String {
            switch self {
            case .tab(let tab): tab.title
            case .chat: "Chat"
            }
        }

        var heading: String {
            switch self {
            case .tab(let tab): tab.holdTitle
            case .chat: "Recent chats"
            }
        }
    }

    /// The tab whose menu shows, nil when none does.
    private(set) var slot: Slot?
    private(set) var items: [QuickItem] = []
    /// The finger is still down (the pill shows, rows highlight under it).
    private(set) var pressing = false
    /// The row under the finger.
    private(set) var hovered: String?

    /// Where the bar's tabs sit on screen (global), and what each offers.
    @ObservationIgnored var frames: [Slot: CGRect] = [:]
    @ObservationIgnored var menus: [Slot: [QuickItem]] = [:]
    @ObservationIgnored var rowFrames: [String: CGRect] = [:]
    /// The whole bar, both capsules and the gap between them.
    @ObservationIgnored var bar: CGRect = .null
    /// On iPad the bar stands as a rail down the left.
    var rail: Bool { bar.height > bar.width }
    /// Where the finger was when it last landed on a tab.
    @ObservationIgnored private var landed: CGPoint = .zero
    /// Switches the page to a tab the finger slid onto (the bar sets it).
    @ObservationIgnored var onTab: ((AppTab) -> Void)?
    /// A hold just happened: the tab's own tap that may follow is not a tap.
    @ObservationIgnored private(set) var swallowTap = false

    var open: Bool { slot != nil }

    /// The finger, in global coordinates, at each step of the hold.
    func began(at point: CGPoint) {
        guard let slot = slot(at: point, in: Self.reach) else { return }
        swallowTap = true
        pressing = true
        landed = point
        show(slot)
        Haptics.impact(.medium)
    }

    func moved(to point: CGPoint) {
        guard pressing else { return }
        if let slot = slot(at: point, in: Self.lane), slot != self.slot, slides(to: point) {
            landed = point
            show(slot)
            // A tab's own switch ticks (the bar's feedback); Chat only opens its menu.
            if slot == .chat { Haptics.selection() }
        }
        let under = row(at: point)?.id
        if under != hovered {
            hovered = under
            if under != nil { Haptics.selection() }
        }
    }

    func ended(at point: CGPoint) {
        defer {
            DispatchQueue.main.async { self.swallowTap = false }
        }
        guard pressing else { return }
        withAnimation(.koreSnappy) { pressing = false }
        let picked = row(at: point)
        hovered = nil
        if let picked {
            close()
            picked.action()
        } else if let slot, !onBar(point) || !hasMenu(slot) {
            // Off the bar and off the menu, or a tab with nothing to offer:
            // the page it slid to is the pick.
            close()
        }
        // On the bar: the menu stays, for a tap.
    }

    func cancelled() {
        DispatchQueue.main.async { self.swallowTap = false }
        withAnimation(.koreSnappy) { pressing = false }
        hovered = nil
        close()
    }

    /// Whether the slot has a menu: Tasks has no recents, Chat says when it has none.
    func hasMenu(_ slot: Slot) -> Bool { slot == .chat || menus[slot]?.isEmpty == false }

    /// VoiceOver's "Recent items" on a tab: the menu, open for taps.
    func present(_ slot: Slot) {
        guard hasMenu(slot) else { return }
        show(slot)
    }

    func close() {
        guard slot != nil else { return }
        withAnimation(.koreSnappy) {
            slot = nil
            items = []
        }
        rowFrames = [:]
    }

    private func show(_ slot: Slot) {
        if pressing, case .tab(let tab) = slot { onTab?(tab) }
        let items = menus[slot] ?? []
        withAnimation(.koreSnappy) {
            self.slot = slot
            self.items = items
        }
        rowFrames = [:]
        hovered = nil
    }

    private func row(at point: CGPoint) -> QuickItem? {
        items.first { !$0.disabled && rowFrames[$0.id]?.contains(point) == true }
    }

    /// The whole height of the bar counts, and a little above it: a finger
    /// sliding along rarely stays on the glass.
    private static func reach(_ frame: CGRect) -> CGRect {
        frame.insetBy(dx: -Tokens.space1, dy: -Tokens.space3)
    }

    /// What a sliding finger switches on: the tab itself and the edge of the
    /// screen under it, not the air above, where it heads for a menu's row.
    private static func lane(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height + Tokens.space3)
    }

    /// The finger goes along the bar, not away from it towards a menu's row
    /// (which may take it over the next tab's corner).
    private func slides(to point: CGPoint) -> Bool {
        let (dx, dy) = (abs(point.x - landed.x), abs(point.y - landed.y))
        return rail ? dy > 1.5 * dx : dx > 1.5 * dy
    }

    /// Across the bar or down the iPad's rail alike.
    private static func distance(_ frame: CGRect, _ point: CGPoint) -> CGFloat {
        hypot(frame.midX - point.x, frame.midY - point.y)
    }

    private func onBar(_ point: CGPoint) -> Bool {
        !bar.isNull && Self.reach(bar).contains(point)
    }

    /// The tab under the finger: where two reaches overlap, the nearer one.
    private func slot(at point: CGPoint, in zone: (CGRect) -> CGRect) -> Slot? {
        frames.filter { zone($0.value).contains(point) }
            .min { Self.distance($0.value, point) < Self.distance($1.value, point) }?
            .key
    }
}

/// The press that drives `TabHold`: a UIKit long press on the whole bar, so
/// it follows the finger across both capsules and cancels the tab's tap.
struct TabHoldPress: UIGestureRecognizerRepresentable {
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// The tabs' own taps run beside it until the hold claims the touch.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.35
        press.allowableMovement = .greatestFiniteMagnitude
        press.delegate = context.coordinator
        return press
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        // Window points are SwiftUI's global ones: the window fills the screen.
        let point = recognizer.location(in: nil)
        let hold = TabHold.shared
        switch recognizer.state {
        case .began: hold.began(at: point)
        case .changed: hold.moved(to: point)
        case .ended: hold.ended(at: point)
        case .cancelled, .failed: hold.cancelled()
        default: break
        }
    }
}

extension View {
    /// Tells `TabHold` where this tab sits and what its menu offers.
    func tabHoldSlot(_ slot: TabHold.Slot, items: [QuickItem]) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { TabHold.shared.frames[slot] = $0 }
            .onAppear { TabHold.shared.menus[slot] = items }
            .onChange(of: items.map { [$0.id, $0.title] }) { _, _ in TabHold.shared.menus[slot] = items }
            .accessibilityActions {
                if slot == .chat || !items.isEmpty {
                    Button("Recent items") { TabHold.shared.present(slot) }
                }
            }
    }
}

/// The held tab's menu and the pill naming the tab, drawn over the whole
/// screen (the app's root) so a tap off the menu closes it.
struct TabHoldOverlay: View {
    @State private var hold = TabHold.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let width: CGFloat = 248
    /// While the finger is down the menu sits this much higher, over the pill.
    static let pillGap: CGFloat = 40

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            if let slot = hold.slot, let tab = hold.frames[slot] {
                let rail = hold.rail
                let place = Self.place(tab: tab.offsetBy(dx: -origin.x, dy: -origin.y), rail: rail, in: proxy.size)
                let menuShows = hold.hasMenu(slot)
                ZStack {
                    if !hold.pressing {
                        // Off the menu, a tap closes it (no dim: the page stays as it is).
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { hold.close() }
                            .accessibilityLabel("Close menu")
                            .accessibilityAddTraits(.isButton)
                    }
                    // Tasks has no recents: the pill alone names it.
                    if menuShows {
                        menu(slot)
                            .padding(place.menu)
                            .padding(.bottom, hold.pressing && !rail ? Self.pillGap : 0)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place.menuAlignment)
                            .id(slot)
                            .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.94, anchor: rail ? .leading : .bottom)))
                    }
                    if hold.pressing, !(rail && menuShows) {
                        // Centred on its point by a frame of no width (over
                        // the bar) or no height (beside the rail).
                        pill(slot)
                            .fixedSize()
                            .frame(width: rail ? nil : 0, height: rail ? 0 : nil)
                            .padding(place.pill)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place.pillAlignment)
                            .transition(.opacity)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .animation(.koreSnappy.reduced(reduceMotion), value: hold.slot)
        .animation(.koreSnappy.reduced(reduceMotion), value: hold.pressing)
    }

    /// Where the held tab's menu and pill sit, as padding in a layer that
    /// fills the screen (so the dismiss layer always covers it all): over the
    /// tab on the bar; beside it on the iPad's rail, growing down from a tab
    /// in the upper half and up from one in the lower half.
    static func place(tab: CGRect, rail: Bool, in size: CGSize) -> Place {
        if rail {
            let beside = tab.maxX + Tokens.space3
            let down = tab.midY < size.height / 2
            return Place(menu: EdgeInsets(top: down ? tab.minY : 0, leading: beside, bottom: down ? 0 : size.height - tab.maxY, trailing: 0),
                         menuAlignment: down ? .topLeading : .bottomLeading,
                         pill: EdgeInsets(top: tab.midY, leading: beside, bottom: 0, trailing: 0),
                         pillAlignment: .topLeading)
        }
        let above = size.height - tab.minY + Tokens.space2
        let x = min(max(tab.midX - width / 2, Tokens.screenMargin), size.width - Tokens.screenMargin - width)
        return Place(menu: EdgeInsets(top: 0, leading: x, bottom: above, trailing: 0), menuAlignment: .bottomLeading,
                     pill: EdgeInsets(top: 0, leading: tab.midX, bottom: above, trailing: 0), pillAlignment: .bottomLeading)
    }

    /// The menu's and the pill's padding, and the corner each hangs from.
    struct Place {
        let menu: EdgeInsets
        let menuAlignment: Alignment
        let pill: EdgeInsets
        let pillAlignment: Alignment
    }

    private func menu(_ slot: TabHold.Slot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(slot.heading)
                .font(.kore(.meta))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.horizontal, Tokens.space3)
                .padding(.vertical, Tokens.space2)
            if hold.items.isEmpty {
                Text("No past chats")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: KoreLayout.target)
            }
            ForEach(hold.items) { item in
                Button {
                    hold.close()
                    item.action()
                } label: {
                    FloatingMenuRow(title: item.title, icon: item.icon, iconSize: 16, dimmed: item.disabled, lit: hold.hovered == item.id)
                }
                .buttonStyle(.plain)
                .disabled(item.disabled)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { hold.rowFrames[item.id] = $0 }
                .accessibilityIdentifier("tab-hold-\(item.title)")
            }
        }
        .floatingMenuCard(width: Self.width)
        .accessibilityIdentifier("tab-hold-menu")
    }

    private func pill(_ slot: TabHold.Slot) -> some View {
        Text(slot.title)
            .font(.kore(.meta, .semibold))
            .foregroundStyle(Color(token: Tokens.textOnInverse))
            .padding(.horizontal, Tokens.space3)
            .padding(.vertical, Tokens.space1)
            .background(Capsule().fill(Color(token: Tokens.surfaceInverse)))
            .contentTransition(.interpolate)
            .accessibilityHidden(true)
    }
}
