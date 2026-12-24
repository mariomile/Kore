import SwiftUI

/// Settings > Appearance > Theme (Tauri's `visualTheme`, by the same ids):
/// how the window's surfaces are built, whatever the colour scheme.
enum MacLook: String, CaseIterable, Identifiable {
    /// The page as a rounded card on the sunken ground.
    case standard = "default"
    /// The desktop through the ground, the floating controls as glass.
    case liquidGlass = "liquid-glass"
    /// One plane: the page runs edge to edge beside the sidebar.
    case flat

    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: "Default"
        case .liquidGlass: "Liquid Glass"
        case .flat: "Flat"
        }
    }

    static let key = "kore.mac.look"
    static var current: MacLook { UserDefaults.standard.string(forKey: key).flatMap(MacLook.init) ?? .standard }

    /// Up to 0.2.43 the look was one switch, glass or not.
    static func migrate(_ defaults: UserDefaults = .standard) {
        let old = "kore.mac.glass"
        guard defaults.object(forKey: old) != nil else { return }
        // Off by hand is a choice too: the Kore app's look must not replace it.
        if defaults.object(forKey: key) == nil { defaults.set((defaults.bool(forKey: old) ? liquidGlass : standard).rawValue, forKey: key) }
        defaults.removeObject(forKey: old)
    }

    /// The gutter around the page card; Flat has none.
    var gutter: CGFloat { self == .flat ? 0 : MacTokens.space2 }
    /// The page card's corners; Flat's page is square whatever Corners says.
    var pageRadius: CGFloat { self == .flat ? 0 : MacTokens.radiusXl }
    var isGlass: Bool { self == .liquidGlass }
}

/// Flat's page surface, from the sidebar's edge to the window's other three:
/// the tabs sit on it too (index.css `[data-visual-theme='flat'] .workspace-main`).
struct FlatPage: View {
    /// The room the sidebar column takes, as it opens and closes.
    let side: CGFloat

    var body: some View {
        MacTokens.surface.padding(.leading, side).allowsHitTesting(false)
    }
}

/// The hairlines around Flat's page, over it so that no pane or swiped page
/// covers them: one parts it from the sidebar, one the tabs above from a
/// split's panes, where the lines between those (`PaneLine`) end.
struct FlatLines: View {
    /// The room the sidebar column takes, as it opens and closes.
    let side: CGFloat
    /// How open the sidebar is, 1 to 0: the rail it folds to has no line.
    let open: CGFloat
    @Environment(MacSession.self) private var session

    var body: some View {
        let tabsAbove = !session.tabsInSidebar
        Color.clear
            .overlay(alignment: .leading) { MacTokens.border.frame(width: 1).opacity(open) }
            .overlay(alignment: .top) {
                if session.tabs[session.active].tiles != nil {
                    MacTokens.border.frame(height: 1)
                        .opacity(tabsAbove ? 1 : 0)
                        // From the sidebar's line on, not over it.
                        .padding(.leading, open)
                        // The page's top edge, wherever the tabs put it.
                        .padding(.top, tabsAbove ? MacTokens.titleBar - 1 : 0)
                        .animation(MacTokens.reduceMotion ? nil : MacTokens.glide, value: tabsAbove)
                }
            }
            .padding(.leading, side)
            .allowsHitTesting(false)
    }
}
