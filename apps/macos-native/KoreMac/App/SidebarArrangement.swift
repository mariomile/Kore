import SwiftUI

/// The sidebar's arrangement as this Mac keeps it, one for every window. The
/// ids are Tauri's (`sidebarNav`, `sidebarSections`, `hiddenSidebarItems`),
/// so its settings come over as they are.
@MainActor @Observable
final class SidebarArrangement {
    static let shared = SidebarArrangement()
    nonisolated static let pagesKey = "kore.mac.sidebarNav"
    nonisolated static let sectionsKey = "kore.mac.sidebarSections"
    nonisolated static let hiddenKey = "kore.mac.hiddenSidebarItems"
    /// Native's own: Tauri's row has none of these pages.
    nonisolated static let addedKey = "kore.mac.addedSidebarPages"

    private(set) var layout: SidebarLayout
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        #if DEBUG
        // UI tests start from a fresh install's sidebar.
        if ProcessInfo.processInfo.arguments.contains("-KoreFreshSidebar") {
            let folds = SidebarSection.allCases.map { ShelfPlace.foldKey($0.title) }
            for key in [Self.pagesKey, Self.sectionsKey, Self.hiddenKey, Self.addedKey] + folds { defaults.removeObject(forKey: key) }
        }
        #endif
        layout = SidebarLayout(pages: defaults.stringArray(forKey: Self.pagesKey),
                               sections: defaults.stringArray(forKey: Self.sectionsKey),
                               hidden: defaults.stringArray(forKey: Self.hiddenKey),
                               added: defaults.stringArray(forKey: Self.addedKey))
    }

    /// Changes the arrangement and stores the lists that changed: one never
    /// touched stays free to take a later default. The sidebar glides to it.
    func change(_ edit: (inout SidebarLayout) -> Void) {
        let before = layout
        withAnimation(MacTokens.snappy) { edit(&layout) }
        if layout.pages != before.pages { defaults.set(layout.pages.map(\.rawValue), forKey: Self.pagesKey) }
        if layout.sections != before.sections { defaults.set(layout.sections.map(\.rawValue), forKey: Self.sectionsKey) }
        if layout.hidden != before.hidden { defaults.set(layout.hidden.map(\.id), forKey: Self.hiddenKey) }
        if layout.added != before.added { defaults.set(layout.added.map(\.rawValue), forKey: Self.addedKey) }
    }
}
