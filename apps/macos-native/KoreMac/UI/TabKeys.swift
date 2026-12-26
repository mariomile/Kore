import AppKit
import SwiftUI

/// ⌥⌘ held on their own for a moment: the tabs show the key that jumps to
/// each (⌥⌘1…⌥⌘9) in place of their icon, and go back to the icon on release
/// (Rex's tab numbers; ⌘ digits are the editor's headings). A shortcut typed
/// quickly never shows them.
@MainActor
@Observable
final class CommandKeyWatch {
    static let shared = CommandKeyWatch()

    /// The keys show on the tabs.
    private(set) var showsKeys = false
    private var monitor: Any?
    private var pending: DispatchWorkItem?

    /// How long ⌥⌘ are held alone before the keys show.
    static let delay: TimeInterval = 0.45

    /// Installed once, by the first tab drawn.
    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown]) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    /// The keys shown as if ⌥⌘ were held: the snapshot harness's shot.
    func hold(_ held: Bool) { showsKeys = held }

    private func handle(_ event: NSEvent) {
        let alone = event.type == .flagsChanged
            && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command, .option]
        pending?.cancel()
        pending = nil
        guard alone else {
            if showsKeys { withAnimation(MacTokens.snappy) { showsKeys = false } }
            return
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(MacTokens.snappy) { self?.showsKeys = true }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: work)
    }
}

/// A tab's mark: the page's icon, or while ⌥⌘ are held the key that jumps
/// to it. One look in the strip and in the sidebar's Tabs.
struct TabMark: View {
    let tab: MacTab
    let index: Int
    let active: Bool
    var size: CGFloat = 12
    /// The icon's ink when the tab is not in front.
    var rest: Color = MacTokens.textMuted
    @Environment(MacSession.self) private var session
    @State private var keys = CommandKeyWatch.shared

    var body: some View {
        ZStack {
            if keys.showsKeys, let number = session.tabNumber(at: index) {
                // The digit alone in a keycap: ⌥⌘ are the keys already held.
                Text("\(number)")
                    .font(MacTokens.font(MacTokens.text2xs, .medium))
                    .monospacedDigit()
                    .foregroundStyle(active ? MacTokens.text : MacTokens.textSecondary)
                    .fixedSize()
                    .frame(minWidth: size + 2, minHeight: size + 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(MacTokens.border))
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else {
                KoreIcon(name: tab.isSplit ? "SplitRight" : tab.route.tabIcon, size: size)
                    .foregroundStyle(active ? MacTokens.accent : rest)
                    .transition(.opacity)
            }
        }
        .onAppear { keys.start() }
        .accessibilityHidden(true)
    }
}

/// "Closed Project Atlas · Reopen ⇧⌘T": a pill over the foot of the page for
/// four seconds after a tab closes, so a close is never a loss (Rex's undo
/// close). The first key typed sends it away, so it never sits over the
/// words being written. ⇧⌘T keeps working after it goes, on the last ten closed.
struct ReopenPill: View {
    let closed: MacSession.ClosedTab
    @Environment(MacSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let shown: Duration = .seconds(4)
    @State private var keys: Any?

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            Text("Closed \(session.title(of: closed.tab.route))")
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            PillButton(title: "Reopen", key: "⇧⌘T") { withAnimation(MacTokens.snappy) { session.reopenClosedTab() } }
            .accessibilityLabel("Reopen tab")
            .accessibilityIdentifier("tabs.reopen")
        }
        .padding(.leading, MacTokens.space4)
        .padding(.trailing, MacTokens.space1 + 2)
        .frame(height: 34)
        // Solid, one step up the ramp, with a hairline: it floats over the
        // page's own text, which glass would let read through it. The ramp's
        // steps are tints, so they sit on the opaque page surface.
        .modifier(FloatingPillSurface())
        .panelWidth(upTo: 420)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.96, anchor: .bottom)))
        .task(id: closed.id) {
            try? await Task.sleep(for: Self.shown)
            dismiss()
        }
        .onAppear {
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                // ⇧⌘T is the pill's own key: the reopen handles it.
                if !Self.isReopen(event) { dismiss() }
                return event
            }
        }
        .onDisappear {
            if let keys { NSEvent.removeMonitor(keys) }
            keys = nil
        }
    }

    private func dismiss() {
        withAnimation(MacTokens.snappy) { session.forgetJustClosed(closed.id) }
    }

    static func isReopen(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.command, .shift]
            && event.charactersIgnoringModifiers?.lowercased() == "t"
    }
}

/// The action at the end of a floating pill, with the key that does it too.
private struct PillButton: View {
    let title: String
    var key: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space1) {
                Text(title).font(MacTokens.font(MacTokens.textSm, .medium))
                if let key { Text(key).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textMuted) }
            }
            .foregroundStyle(MacTokens.text)
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 26)
            .background(Capsule().fill(MacTokens.surfaceActive))
            .contentShape(Capsule())
        }
        .buttonStyle(KorePress())
    }
}

/// A session notice, in the Reopen pill's shape: a check or an alert, then
/// the words, and Undo when it can be taken back or Try again when it failed. It reads the same over every page and stays out of the way.
struct NoticePill: View {
    let notice: MacSession.Notice
    @Environment(MacSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: notice.failed ? "AlertTriangle" : "Check", size: 14)
                    .foregroundStyle(notice.failed ? MacTokens.destructive : MacTokens.accent)
                Text(notice.text)
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(MacTokens.textSecondary)
                    // Room for a reason ("… was left as it is: you added to it since").
                    .lineLimit(2)
                    .padding(.vertical, MacTokens.space2)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            if notice.undo != nil {
                PillButton(title: "Undo", key: "⌘Z") { withAnimation(MacTokens.snappy) { session.undoNotice() } }
                    .accessibilityLabel("Undo")
                    .accessibilityIdentifier("notice.undo")
            } else if let again = notice.again {
                PillButton(title: "Try again") {
                    withAnimation(MacTokens.snappy) { session.forgetNotice(notice.id) }
                    again()
                }
            }
        }
        .padding(.leading, MacTokens.space4)
        .padding(.trailing, notice.undo == nil && notice.again == nil ? MacTokens.space4 : MacTokens.space1 + 2)
        .frame(minHeight: 34)
        .modifier(FloatingPillSurface())
        .panelWidth(upTo: 420)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.96, anchor: .bottom)))
    }
}

/// The solid floating pill under Reopen and the notices: one step up the
/// ramp on the opaque page surface, a hairline, and a shadow cast by the
/// capsule's shape rather than by the pill's pixels, so its slide in and out
/// redraws no blur from the content on every frame.
private struct FloatingPillSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Capsule().fill(MacTokens.surface)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
                .decoration(Capsule().fill(MacTokens.surfaceHover)))
            .overlay(Capsule().strokeBorder(MacTokens.border, lineWidth: 1).allowsHitTesting(false))
    }
}
