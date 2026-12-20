import SwiftUI
import UIKit

/// Hold a tab and slide along the bar (UX pass 2026-12-20, from the Claude
/// app): the tab's recents menu comes up over it and follows the finger from
/// tab to tab, a pill over the bar names the tab under it, and letting go on
/// a row opens it. Let go on the bar and the menu stays for a tap; a tap
/// anywhere else closes it.
@MainActor @Observable
final class TabHold {
    static let shared = TabHold()

    /// A tab in the bar that holds a menu: one of the three tabs, or Chat.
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
    private(set) var hovered: UUID?

    /// Where the bar's tabs sit on screen (global), and what each offers.
    @ObservationIgnored var frames: [Slot: CGRect] = [:]
    @ObservationIgnored var menus: [Slot: [QuickItem]] = [:]
    @ObservationIgnored var rowFrames: [UUID: CGRect] = [:]
    /// A hold just happened: the tab's own tap that may follow is not a tap.
    @ObservationIgnored private(set) var swallowTap = false

    var open: Bool { slot != nil }

    /// The finger, in global coordinates, at each step of the hold.
    func began(at point: CGPoint) {
        swallowTap = true
        guard let slot = slot(at: point) else { return }
        pressing = true
        show(slot)
        Haptics.impact(.medium)
    }

    func moved(to point: CGPoint) {
        guard pressing else { return }
        if let slot = slot(at: point), slot != self.slot {
            show(slot)
            Haptics.selection()
        }
        let row = items.first { !$0.disabled && rowFrames[$0.id]?.contains(point) == true }?.id
        if row != hovered {
            hovered = row
            if row != nil { Haptics.selection() }
        }
    }

    func ended(at point: CGPoint) {
        defer {
            DispatchQueue.main.async { self.swallowTap = false }
        }
        guard pressing else { return }
        withAnimation(.koreSnappy) { pressing = false }
        let row = items.first { !$0.disabled && rowFrames[$0.id]?.contains(point) == true }
        hovered = nil
        if let row {
            close()
            row.action()
        } else if slot(at: point) == nil {
            // Off the bar and off the menu: nothing picked.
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

    /// VoiceOver's "Recent items" on a tab: the menu, open for taps.
    func present(_ slot: Slot) {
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
        let items = menus[slot] ?? []
        withAnimation(.koreSnappy) {
            self.slot = slot
            self.items = items
        }
        rowFrames = [:]
        hovered = nil
    }

    private func slot(at point: CGPoint) -> Slot? {
        // The whole height of the bar counts, and a little above it: a
        // finger sliding along rarely stays on the glass.
        frames.first { _, frame in
            frame.insetBy(dx: -Tokens.space1, dy: -Tokens.space3).contains(point)
        }?.key
    }
}

/// The press that drives `TabHold`: a UIKit long press on the whole bar, so
/// it follows the finger across both capsules and cancels the tab's tap.
struct TabHoldPress: UIGestureRecognizerRepresentable {
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.35
        press.allowableMovement = .greatestFiniteMagnitude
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
            .onChange(of: items.map(\.title)) { _, _ in TabHold.shared.menus[slot] = items }
            .onDisappear { TabHold.shared.frames[slot] = nil }
            .accessibilityAction(named: "Recent items") { TabHold.shared.present(slot) }
    }
}

/// A tab with shortcuts takes part in the hold; one without (Tasks) does not.
struct TabHoldSlotIf: ViewModifier {
    let slot: TabHold.Slot
    let items: [QuickItem]

    func body(content: Content) -> some View {
        if items.isEmpty {
            content.onAppear { TabHold.shared.frames[slot] = nil }
        } else {
            content.tabHoldSlot(slot, items: items)
        }
    }
}

/// The held tab's menu and the pill naming the tab, drawn over the whole
/// screen (the app's root) so a tap off the menu closes it.
struct TabHoldOverlay: View {
    @State private var hold = TabHold.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let width: CGFloat = 248

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            if let slot = hold.slot, let tab = hold.frames[slot] {
                ZStack(alignment: .topLeading) {
                    if !hold.pressing {
                        // Off the menu, a tap closes it (no dim: the page stays as it is).
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { hold.close() }
                            .accessibilityLabel("Close menu")
                            .accessibilityAddTraits(.isButton)
                    }
                    let local = tab.offsetBy(dx: -origin.x, dy: -origin.y)
                    let x = min(max(local.midX - Self.width / 2, Tokens.screenMargin), proxy.size.width - Tokens.screenMargin - Self.width)
                    let pillGap: CGFloat = hold.pressing ? 40 : 0
                    menu(slot)
                        .alignmentGuide(.top) { $0.height - local.minY + Tokens.space2 + pillGap }
                        .alignmentGuide(.leading) { _ in -x }
                        .id(slot)
                        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.94, anchor: .bottom)))
                    if hold.pressing {
                        pill(slot)
                            .alignmentGuide(.top) { $0.height - local.minY + Tokens.space2 }
                            .alignmentGuide(.leading) { $0.width / 2 - local.midX }
                            .transition(.opacity)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
        }
        .ignoresSafeArea()
        .animation(.koreSnappy.reduced(reduceMotion), value: hold.slot)
        .animation(.koreSnappy.reduced(reduceMotion), value: hold.pressing)
    }

    private func menu(_ slot: TabHold.Slot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(slot.heading)
                .font(.kore(.meta))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.horizontal, Tokens.space3)
                .padding(.vertical, Tokens.space2)
            if hold.items.isEmpty {
                Text(slot == .chat ? "No past chats" : "Nothing yet")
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
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: item.icon, size: 16)
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                        Text(item.title)
                            .font(.kore(.control))
                            .foregroundStyle(Color(token: item.disabled ? Tokens.textMuted : Tokens.text))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: KoreLayout.target)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(token: hold.hovered == item.id ? Tokens.surfaceHover : .clear)))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(item.disabled)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { hold.rowFrames[item.id] = $0 }
                .accessibilityIdentifier("tab-hold-\(item.title)")
            }
        }
        .padding(Tokens.space1 + 2)
        .frame(width: Self.width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(token: Tokens.surface)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(token: Tokens.border), lineWidth: 1))
        .shadow(color: Color(token: Tokens.scrim).opacity(0.2), radius: 20, y: 12)
        .accessibilityElement(children: .contain)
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
