import Foundation

/// A page of the sidebar's top row. The names are the ones Tauri's settings
/// store (`sidebarNav`); Canvases and the ones after Memory are Kore Native's own.
enum SidebarPage: String, CaseIterable {
    case daily, allNotes, tasks, chat, graph, canvases, memory, livePages, bases, insights, activity, browser

    /// It waits in the ••• until the person puts it in the row.
    var startsInMore: Bool {
        switch self {
        case .livePages, .bases, .insights, .activity, .browser: true
        case .daily, .allNotes, .tasks, .chat, .graph, .canvases, .memory: false
        }
    }

    var title: String {
        switch self {
        case .daily: "Daily notes"
        case .allNotes: "All notes"
        case .tasks: "Tasks"
        case .chat: "Chat"
        case .graph: "Graph"
        case .canvases: "Canvases"
        case .memory: "Memory"
        case .livePages: "Live pages"
        case .bases: "Bases"
        case .insights: "Insights"
        case .activity: "Activity"
        case .browser: "Browser"
        }
    }
}

/// A shelf under the top row, by the name Tauri stores (`sidebarSections`).
enum SidebarSection: String, CaseIterable {
    case pinned, folders, types, tags, library

    var title: String { rawValue.capitalized }
}

/// What can be hidden from the sidebar: a page's button or a whole shelf.
enum SidebarItem: Hashable {
    case page(SidebarPage), section(SidebarSection)

    init?(id: String) {
        if let page = SidebarPage(rawValue: id) { self = .page(page) }
        else if let section = SidebarSection(rawValue: id) { self = .section(section) }
        else { return nil }
    }

    var id: String {
        switch self {
        case .page(let page): page.rawValue
        case .section(let section): section.rawValue
        }
    }
}

/// How the person arranged the sidebar (schema-editor.ts): the order of its
/// pages and shelves, always complete, and what they hid. A hidden item
/// keeps its place in the order and comes back there; a hidden page is in
/// the row's •••.
struct SidebarLayout: Equatable {
    private(set) var pages: [SidebarPage]
    private(set) var sections: [SidebarSection]
    private(set) var hidden: [SidebarItem]
    /// The pages that start in the ••• and were put in the row.
    private(set) var added: [SidebarPage]

    /// From the stored ids. Unknown and repeated ones drop, and what a list
    /// doesn't name joins beside its neighbours. The Library starts hidden:
    /// it lists every agent's folder, clutter to anyone not browsing skills.
    init(pages: [String]? = nil, sections: [String]? = nil, hidden: [String]? = nil, added: [String]? = nil) {
        self.pages = Self.complete((pages ?? []).compactMap(SidebarPage.init))
        self.sections = Self.complete((sections ?? []).compactMap(SidebarSection.init))
        self.hidden = Self.unique((hidden ?? [SidebarSection.library.rawValue]).compactMap(SidebarItem.init))
        self.added = Self.unique((added ?? []).compactMap(SidebarPage.init).filter(\.startsInMore))
    }

    var shownPages: [SidebarPage] { pages.filter { $0.startsInMore ? added.contains($0) : !hidden.contains(.page($0)) } }
    var shownSections: [SidebarSection] { sections.filter { !hidden.contains(.section($0)) } }
    var hiddenSections: [SidebarSection] {
        hidden.compactMap { if case .section(let section) = $0 { section } else { nil } }
    }

    mutating func hide(_ section: SidebarSection) { hide(.section(section)) }
    mutating func show(_ section: SidebarSection) { hidden.removeAll { $0 == .section(section) } }

    /// Takes a page out of the row, into the •••.
    mutating func hide(_ page: SidebarPage) {
        if page.startsInMore { added.removeAll { $0 == page } } else { hide(.page(page)) }
    }

    private mutating func hide(_ item: SidebarItem) { if !hidden.contains(item) { hidden.append(item) } }

    /// Puts a page in the row, which has buttons for `room` of the pages
    /// `available` in this vault: in its own place, or in the last one when
    /// that is past the row's end. Returns the page it pushed into the •••.
    mutating func show(_ page: SidebarPage, room: Int, available: [SidebarPage]) -> SidebarPage? {
        func row() -> [SidebarPage] { Array(shownPages.filter(available.contains).prefix(room)) }
        let before = row()
        if page.startsInMore { if !added.contains(page) { added.append(page) } } else { hidden.removeAll { $0 == .page(page) } }
        if !row().contains(page), let last = before.last { move(page, onto: last) }
        let after = row()
        return before.first { !after.contains($0) }
    }

    /// A drop: `page` takes `target`'s place.
    mutating func move(_ page: SidebarPage, onto target: SidebarPage) { Self.move(page, onto: target, in: &pages) }
    mutating func move(_ section: SidebarSection, onto target: SidebarSection) { Self.move(section, onto: target, in: &sections) }

    /// One step past the neighbour on screen (`shown`), so a press always
    /// visibly moves the item (moveSidebarItem).
    mutating func step(_ page: SidebarPage, by offset: Int, among shown: [SidebarPage]) { Self.step(page, by: offset, among: shown, in: &pages) }
    mutating func step(_ section: SidebarSection, by offset: Int, among shown: [SidebarSection]) { Self.step(section, by: offset, among: shown, in: &sections) }

    private static func move<ID: Equatable>(_ id: ID, onto target: ID, in order: inout [ID]) {
        guard id != target, let from = order.firstIndex(of: id), let to = order.firstIndex(of: target) else { return }
        order.insert(order.remove(at: from), at: to)
    }

    private static func step<ID: Equatable>(_ id: ID, by offset: Int, among shown: [ID], in order: inout [ID]) {
        let visible = order.filter(shown.contains)
        guard let at = visible.firstIndex(of: id), visible.indices.contains(at + offset),
              let from = order.firstIndex(of: id), let to = order.firstIndex(of: visible[at + offset]) else { return }
        order.swapAt(from, to)
    }

    /// `order` with every case it lacks put just before the first one that
    /// follows it by default, else at the end (withMissingInDefaultPlace).
    private static func complete<ID: CaseIterable & Hashable>(_ order: [ID]) -> [ID] {
        var result = unique(order)
        let defaults = Array(ID.allCases)
        for (index, id) in defaults.enumerated() where !result.contains(id) {
            let next = defaults[(index + 1)...].lazy.compactMap { result.firstIndex(of: $0) }.first
            result.insert(id, at: next ?? result.count)
        }
        return result
    }

    private static func unique<ID: Hashable>(_ ids: [ID]) -> [ID] {
        var seen = Set<ID>()
        return ids.filter { seen.insert($0).inserted }
    }
}
