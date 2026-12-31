import Foundation

/// One pane: the page it shows and the pages behind and ahead of it.
struct MacPane: Identifiable, Equatable, Codable {
    /// Kept with the tab across launches: the tab's tree names panes by it.
    let id: UUID
    private(set) var route: MacRoute
    private(set) var back: [MacRoute] = []
    private(set) var forward: [MacRoute] = []

    init(route: MacRoute) { id = UUID(); self.route = route }

    mutating func visit(_ next: MacRoute) {
        // A new pane's launcher is a way in, not a page to come back to.
        if route != .launcher {
            back.append(route)
            if back.count > 100 { back.removeFirst() }
        }
        forward = []
        route = next
    }

    /// Another page in place of this one, which Back does not return to.
    mutating func replace(_ next: MacRoute) { route = next }

    /// `steps` pages back at once, those between kept ahead; nothing past the first.
    mutating func goBack(_ steps: Int = 1) { Self.step(steps, from: &back, to: &forward, showing: &route) }

    mutating func goForward(_ steps: Int = 1) { Self.step(steps, from: &forward, to: &back, showing: &route) }

    private static func step(_ steps: Int, from: inout [MacRoute], to: inout [MacRoute], showing route: inout MacRoute) {
        guard steps > 0, steps <= from.count else { return }
        for _ in 0..<steps {
            to.append(route)
            route = from.removeLast()
        }
    }

    /// The page shown and the ones behind and ahead of it.
    var pages: [MacRoute] { back + [route] + forward }

    /// Every page becomes what `next` makes of it, here and in the history;
    /// nil drops it, and the page before takes the place of the one on
    /// screen. False when none is left.
    mutating func turn(_ next: (MacRoute) -> MacRoute?) -> Bool {
        // A page that stood on both sides of a dropped one is one step, not two.
        back = back.compactMap(next).steps
        forward = forward.compactMap(next).steps
        guard let page = next(route) ?? back.popLast() else { return false }
        route = page
        if back.last == route { back.removeLast() }
        if forward.last == route { forward.removeLast() }
        return true
    }
}

private extension [MacRoute] {
    /// The same pages without one following itself.
    var steps: Self { reduce(into: []) { if $0.last != $1 { $0.append($1) } } }
}

/// One tab: a page, or a split of panes tiled as `tree` says (Tauri's split
/// tab, Mario 2026-12-17: "lo split è una tab"). Everything that reads or
/// moves "the tab's page" acts on the focused pane, so a tab of one pane is
/// what a tab always was.
struct MacTab: Identifiable, Equatable, Codable {
    let id = UUID()
    /// A tab comes back from the last launch with a new id; its panes keep theirs.
    private enum CodingKeys: String, CodingKey { case panes, tree, focus, zoomed, pin = "pinned" }
    /// Its tree tiles exactly its panes, and it has the pane it focuses.
    var isWhole: Bool { Set(tree.leaves) == Set(panes.map(\.id)) && panes.count == tree.leaves.count && pane(focus) != nil }
    private(set) var panes: [MacPane]
    private(set) var tree: PaneTree
    private(set) var focus: MacPane.ID
    /// The pane zoomed to fill the tab (⌥⌘↩), nil when all show.
    private(set) var zoomed: MacPane.ID?
    /// Optional, so tabs kept by a version without it still open.
    private var pin: Bool?
    /// A pinned tab leads the strip as its icon alone and stays when the
    /// others are closed at once (open-tabs-provider.tsx).
    var isPinned: Bool {
        get { pin == true }
        set { pin = newValue ? true : nil }
    }

    init(route: MacRoute) { self.init(pane: MacPane(route: route)) }

    init(pane: MacPane) {
        panes = [pane]
        tree = .pane(pane.id)
        focus = pane.id
    }

    private var focused: Int { panes.firstIndex { $0.id == focus } ?? 0 }
    var route: MacRoute { panes[focused].route }
    var back: [MacRoute] { panes[focused].back }
    var forward: [MacRoute] { panes[focused].forward }
    var isSplit: Bool { panes.count > 1 }
    /// How its panes tile the page; nil when one page fills it (a lone pane, or one zoomed).
    var tiles: PaneTree? { isSplit && zoomed == nil ? tree : nil }
    /// A tab of one pane on Today with no history: what a last close leaves.
    var isUntouchedToday: Bool { !isSplit && route == .today && back.isEmpty && forward.isEmpty }
    /// The panes on screen: all of them, or the zoomed one.
    var shown: [MacPane.ID] { zoomed.map { [$0] } ?? tree.leaves }

    func pane(_ id: MacPane.ID) -> MacPane? { panes.first { $0.id == id } }
    /// The pages on screen beside a chat pane, in the order the tree tiles
    /// them; none when the tab holds no chat or only one pane.
    var besideChat: [MacRoute] {
        guard isSplit, pane(showing: .chat) != nil else { return [] }
        return shown.compactMap { pane($0)?.route }.filter { $0 != .chat }
    }
    /// The pane already showing `route`, if one does.
    func pane(showing route: MacRoute) -> MacPane.ID? { panes.first { $0.route.settled == route.settled }?.id }

    mutating func visit(_ next: MacRoute) { panes[focused].visit(next) }
    mutating func replace(_ next: MacRoute, in pane: MacPane.ID) {
        if let at = panes.firstIndex(where: { $0.id == pane }) { panes[at].replace(next) }
    }
    mutating func goBack(_ steps: Int = 1) { panes[focused].goBack(steps) }
    mutating func goForward(_ steps: Int = 1) { panes[focused].goForward(steps) }

    mutating func focus(_ pane: MacPane.ID) {
        if pane != focus, panes.contains(where: { $0.id == pane }) { focus = pane }
    }

    /// The pane beside the focused one, nil at the split's edge.
    func neighbour(toward side: PaneTree.Side) -> MacPane.ID? { tree.neighbour(of: focus, toward: side) }

    /// The focus moves to the pane on `side`; a zoomed pane gives way to all
    /// of them, as Tauri's. Nil, and nothing changes, at the split's edge.
    @discardableResult
    mutating func focusNeighbour(toward side: PaneTree.Side) -> MacPane.ID? {
        guard let next = neighbour(toward: side) else { return nil }
        zoomed = nil
        focus = next
        return next
    }

    /// Opens `route` in a new pane on `side` of `target` and focuses it.
    @discardableResult
    mutating func split(_ target: MacPane.ID, side: PaneTree.Side, route: MacRoute) -> MacPane.ID {
        let pane = MacPane(route: route)
        adopt(pane, at: target, side: side)
        return pane.id
    }

    /// `pane`, with its history, joins on `side` of `target` (a pane or the
    /// tree's root) and takes the focus.
    mutating func adopt(_ pane: MacPane, at target: UUID, side: PaneTree.Side) {
        panes.append(pane)
        tree = tree.splitting(target, side: side, with: pane.id)
        zoomed = nil
        focus = pane.id
    }

    /// Takes a pane out; the focus goes to the pane beside it. False for the
    /// last pane, which a tab never loses.
    @discardableResult
    mutating func remove(_ pane: MacPane.ID) -> Bool {
        guard isSplit, let rest = tree.removing(pane) else { return false }
        let heir = [PaneTree.Side.left, .right, .top, .bottom].compactMap { tree.neighbour(of: pane, toward: $0) }.first
        tree = rest
        panes.removeAll { $0.id == pane }
        if zoomed == pane { zoomed = nil }
        if focus == pane { focus = heir ?? tree.leaves[0] }
        return true
    }

    mutating func resize(_ split: UUID, to sizes: [CGFloat]) { tree = tree.resizing(split, to: sizes) }
    mutating func equalize() { tree = tree.equalized }

    /// Trades places with the pane beside (right, else left, below, above).
    mutating func swap(_ pane: MacPane.ID) {
        guard zoomed == nil, let other = [PaneTree.Side.right, .left, .bottom, .top]
            .compactMap({ tree.neighbour(of: pane, toward: $0) }).first else { return }
        tree = tree.swapping(pane, other)
    }

    /// A pane picked up by its grip lands on `side` of `target`.
    mutating func move(_ pane: MacPane.ID, to target: MacPane.ID, side: PaneTree.Side) {
        guard pane != target, zoomed == nil, let rest = tree.removing(pane) else { return }
        tree = rest.splitting(target, side: side, with: pane)
        focus = pane
    }

    /// A zoomed pane that is not the focused one gives way, so the page the
    /// focus went to shows.
    mutating func uncoverFocus() {
        if zoomed != nil, zoomed != focus { zoomed = nil }
    }

    mutating func toggleZoom(_ pane: MacPane.ID) {
        guard isSplit else { return }
        zoomed = zoomed == pane ? nil : pane
        focus = pane
    }

    /// Every pane's pages, behind and ahead included.
    var pages: [MacRoute] { panes.flatMap(\.pages) }

    /// The tab with every page turned into what `next` makes of it; a pane
    /// left with none closes. Nil when that was the whole tab.
    func turned(_ next: (MacRoute) -> MacRoute?) -> MacTab? {
        var tab = self
        for pane in panes where !tab.turnPages(of: pane.id, next) { return nil }
        return tab
    }

    /// False when the tab's last pane has no page left.
    private mutating func turnPages(of pane: MacPane.ID, _ next: (MacRoute) -> MacRoute?) -> Bool {
        guard let place = panes.firstIndex(where: { $0.id == pane }) else { return true }
        return panes[place].turn(next) || remove(pane)
    }
}

/// The window's tabs and the one in front, as they stand at one moment.
struct OpenTabs: Equatable {
    var tabs: [MacTab]
    var active: Int

    /// With every page turned into what `next` makes of it, nil for one that
    /// goes. When the tab in front closes, the one that takes its place comes
    /// to the front, as for any closed tab; the last tab gives way to Today.
    func turned(_ next: (MacRoute) -> MacRoute?) -> OpenTabs {
        let left = tabs.map { $0.turned(next) }
        let kept = left.compactMap { $0 }
        guard !kept.isEmpty else { return OpenTabs(tabs: [MacTab(route: .today)], active: 0) }
        return OpenTabs(tabs: kept, active: min(left.prefix(active).compactMap { $0 }.count, kept.count - 1))
    }
}
