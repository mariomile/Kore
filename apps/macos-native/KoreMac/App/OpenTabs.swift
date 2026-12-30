import Foundation
import Observation

/// The window's open tabs, each a page or a split with its own back and
/// forward (Tauri's tab strip), and the rules they open, close, move, come
/// back and are kept by.
@MainActor
@Observable
final class OpenTabs {
    /// Never empty: the last tab to close gives way to Today.
    private(set) var all = [MacTab(route: .today)] { didSet { save() } }
    /// The place of the tab in front.
    private(set) var active = 0 { didSet { save() } }

    /// The tab in front: its panes are focused, moved and closed through it.
    var front: MacTab {
        get { all[active] }
        set { all[active] = newValue }
    }

    // MARK: Pages of the focused pane

    /// The focused pane goes to `next`.
    func visit(_ next: MacRoute) {
        guard next != front.route else { return }
        ActionSignpost.begin(next.signpost)
        shownViews[front.focus]?[next] = nil
        front.visit(next)
    }

    var canGoBack: Bool { !front.back.isEmpty }
    var canGoForward: Bool { !front.forward.isEmpty }

    func goBack(_ steps: Int = 1) {
        guard steps > 0, let previous = front.back.dropLast(steps - 1).last else { return }
        ActionSignpost.begin(previous.signpost)
        front.goBack(steps)
    }

    func goForward(_ steps: Int = 1) {
        guard steps > 0, let next = front.forward.dropLast(steps - 1).last else { return }
        ActionSignpost.begin(next.signpost)
        front.goForward(steps)
    }

    /// The view each pane shows of a type, until the type is opened again.
    private var shownViews: [MacPane.ID: [MacRoute: String]] = [:]

    func shownView(on page: MacRoute, in pane: MacPane.ID?) -> String? { shownViews[pane ?? front.focus]?[page] }

    func showView(_ view: String, on page: MacRoute, in pane: MacPane.ID?) {
        shownViews[pane ?? front.focus, default: [:]][page] = view
    }

    // MARK: Opening and choosing

    /// A new tab on `route`, after the one in front.
    func open(_ route: MacRoute) {
        ActionSignpost.begin("tabNew")
        insertAfterFront(MacTab(route: route))
    }

    private func insertAfterFront(_ tab: MacTab) {
        all.insert(tab, at: active + 1)
        active += 1
        gatherPinned()
    }

    /// ⌃Tab / ⌃⇧Tab: the next or previous tab, wrapping round.
    func step(_ by: Int) { select(all[(active + by + all.count) % all.count].id) }

    func select(_ tab: MacTab.ID) {
        if let i = place(of: tab), i != active { ActionSignpost.begin("tabSwitch"); active = i }
    }

    /// ⌥⌘1–⌥⌘8: the tab in that place; ⌥⌘9: the last one, as in Safari.
    func select(number: Int) {
        let i = number == 9 ? all.count - 1 : number - 1
        if all.indices.contains(i) { select(all[i].id) }
    }

    /// The number ⌥⌘ jumps to the tab at `index` with, nil past the eighth
    /// unless it is the last (⌘9).
    func number(at index: Int) -> Int? {
        if index < 8 { return index + 1 }
        return index == all.count - 1 ? 9 : nil
    }

    private func place(of tab: MacTab.ID) -> Int? { all.firstIndex { $0.id == tab } }

    // MARK: Order

    /// A tab dragged onto another in the sidebar's Tabs shelf takes its place;
    /// the tab in front stays in front.
    func move(_ tab: MacTab.ID, to target: MacTab.ID) {
        guard tab != target, let from = place(of: tab), let to = place(of: target) else { return }
        let front = front.id
        all.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        active = place(of: front) ?? 0
        gatherPinned()
    }

    /// Pins the tab, or lets it go; pinned tabs lead the strip.
    func togglePin(_ tab: MacTab.ID) {
        guard let i = place(of: tab) else { return }
        all[i].isPinned.toggle()
        gatherPinned()
    }

    /// Pinned tabs first, each group in its own order; the tab in front stays in front.
    private func gatherPinned() {
        let ordered = all.filter(\.isPinned) + all.filter { !$0.isPinned }
        guard ordered.map(\.id) != all.map(\.id) else { return }
        let front = front.id
        all = ordered
        active = place(of: front) ?? 0
    }

    // MARK: Tabs and splits

    /// A tab of one page joins the split in front, on `side` of `target` (a
    /// pane, or the split's root for its whole edge), with its history.
    func join(_ tab: MacTab.ID, at target: UUID, side: PaneTree.Side) {
        guard tab != front.id, let from = place(of: tab), !all[from].isSplit else { return }
        let page = all[from].panes[0]
        if let holder = front.pane(showing: page.route) {
            // One page shows in one place: its pane takes the focus instead.
            front.focus(holder)
            return
        }
        ActionSignpost.begin("paneSplit")
        front.adopt(page, at: target, side: side)
        let shown = front.id
        all.remove(at: from)
        active = place(of: shown) ?? 0
    }

    /// A pane leaves its split for a tab of its own, right after the split.
    func moveToTab(_ pane: MacPane.ID) {
        guard let moved = front.pane(pane), front.remove(pane) else { return }
        insertAfterFront(MacTab(pane: moved))
    }

    // MARK: Closing

    /// The last tab never closes, it goes back to Today.
    func close(_ tab: MacTab.ID) {
        guard let i = place(of: tab) else { return }
        // Closing the lone, untouched Today changes nothing: nothing to reopen.
        if all.count == 1, all[0].isUntouchedToday { return }
        remember(all[i], at: i)
        guard all.count > 1 else { all[0] = MacTab(route: .today); return }
        all.remove(at: i)
        if active >= all.count || i < active { active = max(0, active - 1) }
    }

    /// ⌘W: the focused pane of a split, else the tab.
    func closeFront() {
        if front.isSplit { front.remove(front.focus) } else { close(front.id) }
    }

    /// The tabs "Close other tabs", "Close to the right" and "Close all" take: never a pinned one.
    func closable(besides tab: MacTab.ID) -> [MacTab] { all.filter { $0.id != tab && !$0.isPinned } }
    func closable(rightOf tab: MacTab.ID) -> [MacTab] {
        guard let i = place(of: tab) else { return [] }
        return all[(i + 1)...].filter { !$0.isPinned }
    }
    var closable: [MacTab] { all.filter { !$0.isPinned } }

    /// Closes several tabs at once. `next` comes to the front when the one in
    /// front goes; with no tab left the window goes back to Today.
    func close(_ closing: [MacTab], then next: MacTab.ID? = nil) {
        let gone = Set(closing.map(\.id))
        guard !gone.isEmpty else { return }
        let front = gone.contains(front.id) ? next : front.id
        // Each comes back with ⇧⌘T, in its old place, left to right.
        for (i, closed) in all.enumerated().reversed() where gone.contains(closed.id) { remember(closed, at: i) }
        let kept = all.filter { !gone.contains($0.id) }
        all = kept.isEmpty ? [MacTab(route: .today)] : kept
        active = all.firstIndex { $0.id == front } ?? 0
    }

    // MARK: Reopening closed tabs

    /// A tab that was closed, where it stood: ⇧⌘T puts it back.
    struct ClosedTab: Identifiable, Equatable {
        let tab: MacTab
        let index: Int
        var id: MacTab.ID { tab.id }
    }

    /// The last tabs closed, newest last; ten are kept (Rex: a close can be undone).
    private(set) var closed: [ClosedTab] = []
    /// The one just closed, named in the "Reopen" pill for a few seconds.
    private(set) var justClosed: ClosedTab?

    private func remember(_ tab: MacTab, at index: Int) {
        let last = ClosedTab(tab: tab, index: index)
        closed.append(last)
        if closed.count > 10 { closed.removeFirst(closed.count - 10) }
        justClosed = last
    }

    /// The pill's time is up, or it was dismissed.
    func forgetJustClosed(_ id: MacTab.ID) {
        if justClosed?.id == id { justClosed = nil }
    }

    /// ⇧⌘T: the last tab closed comes back to its place, with its pages and
    /// history; the note keeps where it was read, as every note does.
    func reopen() {
        guard let last = closed.popLast() else { return }
        ActionSignpost.begin("tabReopen")
        justClosed = nil
        // The lone Today tab a last close left behind gives way to it.
        if all.count == 1, all[0].isUntouchedToday {
            all[0] = last.tab
            active = 0
            return
        }
        let at = min(last.index, all.count)
        all.insert(last.tab, at: at)
        active = at
        gatherPinned()
    }

    // MARK: Pages of what moved or was deleted

    /// Every page, on screen, behind, ahead and in the tabs ⇧⌘T brings back,
    /// becomes what `next` makes of it; nil for one that goes.
    func turn(_ next: (MacRoute) -> MacRoute?) {
        show(snapshot.turned(next))
        let turned = { (closed: ClosedTab) in closed.tab.turned(next).map { ClosedTab(tab: $0, index: closed.index) } }
        closed = closed.compactMap(turned)
        justClosed = justClosed.flatMap(turned)
    }

    /// Every tab on `old` is on `next`, going back and forward too.
    func replace(_ old: MacRoute, with next: MacRoute) {
        show(snapshot.turned { $0 == old ? next : $0 })
    }

    /// The tabs and the one in front, as they stand at one moment.
    struct Snapshot: Equatable, Codable {
        var tabs: [MacTab]
        var active: Int

        /// With every page turned into what `next` makes of it, nil for one that
        /// goes. When the tab in front closes, the one that takes its place comes
        /// to the front, as for any closed tab; the last tab gives way to Today.
        func turned(_ next: (MacRoute) -> MacRoute?) -> Snapshot {
            let left = tabs.map { $0.turned(next) }
            let kept = left.compactMap { $0 }
            guard !kept.isEmpty else { return Snapshot(tabs: [MacTab(route: .today)], active: 0) }
            return Snapshot(tabs: kept, active: min(left.prefix(active).compactMap { $0 }.count, kept.count - 1))
        }
    }

    var snapshot: Snapshot { Snapshot(tabs: all, active: active) }

    /// Undo: the tabs as they stood `before`, unless they changed since they
    /// were left as `after`. False when they had.
    func comeBack(to before: Snapshot, from after: Snapshot) -> Bool {
        guard snapshot == after else { return false }
        show(before)
        return true
    }

    private func show(_ next: Snapshot) {
        guard next != snapshot else { return }
        all = next.tabs
        active = next.active
    }

    // MARK: Kept across launches

    /// Whether the kept tabs are read and written. Not by a run that must
    /// start clean (UI tests pass -ApplePersistenceIgnoreState, previews).
    @ObservationIgnored private let isKept: Bool

    init(isKept: Bool? = nil) {
        self.isKept = isKept
            ?? (!MacSession.isPreviewRun && !ProcessInfo.processInfo.arguments.contains("-ApplePersistenceIgnoreState"))
    }

    /// What the vault's tabs are saved under; nil while they are being set up.
    @ObservationIgnored private var key: String?

    static func key(_ vault: String) -> String { "kore.mac.tabs." + vault }

    private func kept(for vault: String) -> Snapshot? {
        guard isKept, let data = UserDefaults.standard.data(forKey: Self.key(vault)),
              let kept = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
        let tabs = kept.tabs.filter(\.isWhole)
        guard !tabs.isEmpty else { return nil }
        return Snapshot(tabs: tabs, active: min(max(0, kept.active), tabs.count - 1))
    }

    /// `vault`'s tabs and splits as the last launch left them (Tauri keeps
    /// them: "tabs stay forever"); a first open starts on Today.
    func load(for vault: String) {
        flush()
        key = nil
        let kept = kept(for: vault)
        all = kept?.tabs ?? [MacTab(route: .today)]
        active = kept?.active ?? 0
        // Another vault's tabs never come back here.
        closed = []
        justClosed = nil
        key = Self.key(vault)
    }

    // A single navigation can change both the pane tree and active tab.
    // Persist only the final state, once the new page has drawn.
    @ObservationIgnored private var isDirty = false

    private func save() {
        guard !isDirty, key != nil, isKept else { return }
        isDirty = true
        ActionSignpost.afterCommit { [weak self] in self?.flush() }
    }

    func flush() {
        guard isDirty, let key else { return }
        isDirty = false
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
