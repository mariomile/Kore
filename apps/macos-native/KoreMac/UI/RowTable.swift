import AppKit
import SwiftUI

/// A long list of SwiftUI rows of one fixed height, on AppKit's table: only
/// the rows on screen exist, each is reused as it scrolls out, and no row is
/// ever measured. SwiftUI's lazy stack sizes every row it places, which made
/// a 5,000-note list drop frames; this scrolls at the cost of a screenful.
struct RowTable<Item: Identifiable, Row: View>: NSViewRepresentable {
    let items: [Item]
    let rowHeight: CGFloat
    var bottomInset: CGFloat = 0
    /// Each row is drawn with these (the window's session and store).
    let environment: (AnyView) -> AnyView
    @ViewBuilder let row: (Item) -> Row

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        let column = NSTableColumn(identifier: .init("row"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = rowHeight
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.backgroundColor = .clear
        table.gridStyleMask = []
        table.style = .plain
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.focusRingType = .none
        table.dataSource = context.coordinator
        table.delegate = context.coordinator

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)
        context.coordinator.table = table
        update(context.coordinator)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        update(context.coordinator)
    }

    private func update(_ coordinator: Coordinator) {
        let ids = items.map { AnyHashable($0.id) }
        coordinator.make = { index in environment(AnyView(row(items[index]))) }
        coordinator.count = items.count
        if ids != coordinator.ids {
            coordinator.ids = ids
            coordinator.table?.reloadData()
        } else {
            // Same rows, new values (a title, a preview): redraw the visible ones.
            coordinator.refreshVisible()
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        weak var table: NSTableView?
        var ids: [AnyHashable] = []
        var count = 0
        var make: (Int) -> AnyView = { _ in AnyView(EmptyView()) }
        private static let cell = NSUserInterfaceItemIdentifier("kore.row")

        func numberOfRows(in tableView: NSTableView) -> Int { count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            if let reused = tableView.makeView(withIdentifier: Self.cell, owner: nil) as? NSHostingView<AnyView> {
                reused.rootView = make(row)
                return reused
            }
            let host = NSHostingView(rootView: make(row))
            host.identifier = Self.cell
            host.sizingOptions = []
            return host
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func refreshVisible() {
            guard let table else { return }
            let rows = table.rows(in: table.visibleRect)
            guard rows.length > 0 else { return }
            for index in rows.location..<NSMaxRange(rows) where index < count {
                (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? NSHostingView<AnyView>)?.rootView = make(index)
            }
        }
    }
}
