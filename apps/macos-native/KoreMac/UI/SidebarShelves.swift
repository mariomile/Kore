import SwiftUI

/// What the list of shelves lends each shelf's header: it drags the shelf to
/// another place, and its ••• moves or hides it (sidebar-sortable-section.tsx).
/// A shelf outside that list (Tabs) has none and keeps a plain header.
struct ShelfPlace {
    let section: SidebarSection
    /// The shelves on screen: an empty one shows nothing, so a step skips it.
    let shown: [SidebarSection]
    let reorder: Reorder<SidebarSection>

    /// Where a shelf keeps whether it is open.
    nonisolated static func foldKey(_ title: String) -> String { "kore.mac.shelf.\(title)" }
}

extension EnvironmentValues {
    @Entry var shelfPlace: ShelfPlace?
}

extension View {
    /// Drags the shelf by this view, when it can be arranged.
    @ViewBuilder func dragsShelf(_ place: ShelfPlace?) -> some View {
        if let place {
            reorderHandle(place.section, in: place.reorder, among: place.shown) { target in
                SidebarArrangement.shared.change { $0.move(place.section, onto: target) }
            }
        } else {
            self
        }
    }
}

/// A shelf's ••• : Move up, Move down, Hide section.
struct ShelfMenu: View {
    let title: String
    let place: ShelfPlace
    /// It shows with the pointer on the shelf's header or the keyboard on it.
    let shelfHovered: Bool
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Menu {
            Button("Move up") { SidebarArrangement.shared.change { $0.step(place.section, by: -1, among: place.shown) } }
                .disabled(place.section == place.shown.first)
            Button("Move down") { SidebarArrangement.shared.change { $0.step(place.section, by: 1, among: place.shown) } }
                .disabled(place.section == place.shown.last)
            Button("Hide section") { SidebarArrangement.shared.change { $0.hide(place.section) } }
        } label: {
            KoreIcon(name: "MoreHorizontal", size: 14, spoken: "\(title) options")
                .foregroundStyle(hovering || focused ? MacTokens.text : MacTokens.textMuted)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.korePlain)
        .menuIndicator(.hidden)
        .fixedSize()
        .focused($focused)
        .onHover { hovering = $0 }
        .opacity(shelfHovered || focused ? 1 : 0.001)
        .iconHelp("\(title) options")
        .accessibilityIdentifier("shelf.options.\(title)")
    }
}

/// The way back for a hidden shelf (HiddenItemsMenu): a quiet line under the
/// shelves with a menu of them. Hidden pages are in the row's •••.
struct HiddenSidebarItems: View {
    let items: [SidebarSection]
    @State private var hovering = false

    var body: some View {
        Menu {
            ForEach(items, id: \.self) { item in
                Button("Show \(item.title)") { SidebarArrangement.shared.change { $0.show(item) } }
            }
        } label: {
            Text(items.count == 1 ? "1 hidden item" : "\(items.count) hidden items")
                .font(MacTokens.font(MacTokens.text2xs, .medium))
                .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.korePlain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .padding(.horizontal, MacTokens.space2)
        .padding(.top, MacTokens.space4)
        .accessibilityIdentifier("sidebar.hidden")
    }
}
