import AppKit

/// Where a link to a page of the vault opens it.
enum LinkPlace {
    /// In place of the page the link is in, which Back brings back.
    case here
    /// In the tab that shows it already, or a new one.
    case tab
    /// In the pane that shows it already, the one on the right, or a new one there.
    case beside

    /// Whether ⌘-click opens beside; when off it opens a tab.
    static let besideKey = "kore.mac.opensLinksBeside"

    /// Where the click being handled opens a link.
    @MainActor static var clicked: LinkPlace { clicked(command: NSEvent.modifierFlags.contains(.command)) }

    static func clicked(command: Bool, defaults: UserDefaults = .standard) -> LinkPlace {
        guard command else { return .here }
        return defaults.object(forKey: besideKey) as? Bool ?? true ? .beside : .tab
    }
}

extension MacSession {
    /// Opens the page a link names. In a tab or beside, the page the link is
    /// in stays.
    func follow(_ target: MacRoute, in place: LinkPlace) {
        // A daily note named by its path is its day's page, which a tab may hold already.
        let page = if case .note(let path) = target { notePage(at: path) } else { target }
        defer { tabs.front.uncoverFocus() }
        switch place {
        case .here: return go(page)
        case .tab: bringForward(page)
        case .beside:
            // Shown already, a link in it to itself makes no second copy.
            if let shown = tabs.front.pane(showing: page) { tabs.front.focus(shown) } else { openToTheRight(page) }
        }
        if case .note(let path) = target { store?.recordOpen(path) }
    }
}
