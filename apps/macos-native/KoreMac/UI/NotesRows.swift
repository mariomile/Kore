import AppKit
import SwiftUI

/// The All Notes table's rows drawn by AppKit (all-notes-row.tsx): one
/// reused view per visible row that draws its subject, snippet, type chips
/// and date straight into its layer. A SwiftUI view per row cost ~5 ms each
/// as rows scrolled in (Mario 2026-12-18: speed goes to the Native apps).
struct NotesRowTable: NSViewRepresentable {
    enum Entry: Equatable {
        case folder(String, count: Int)
        case note(NoteSummary, tags: [String])

        var id: String {
            switch self {
            case let .folder(folder, _): "folder:" + folder
            case let .note(note, _): note.path
            }
        }
    }

    let entries: [Entry]
    let grid: NotesGrid
    let selected: String?
    let bottomInset: CGFloat
    let open: (String) -> Void
    let preview: (String) -> Void
    let openFolder: (String) -> Void
    let menu: (NoteSummary) -> NSMenu

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NotesTableView()
        let column = NSTableColumn(identifier: .init("row"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = MacTokens.rowSingle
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
        table.coordinator = context.coordinator

        let scroll = PageScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)
        context.coordinator.table = table
        context.coordinator.update(self)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        weak var table: NotesTableView?
        var model: NotesRowTable?
        var entries: [Entry] = []
        var hovered: Int?

        func update(_ new: NotesRowTable) {
            let old = model
            model = new
            let changed = entries != new.entries
            if changed && !entries.elementsEqual(new.entries, by: { $0.id == $1.id }) {
                entries = new.entries
                hovered = nil
                table?.reloadData()
                return
            }
            // Same rows: redraw only what changed (a title, the selection, the column widths).
            let gridChanged = old.map { $0.grid != new.grid } ?? true
            entries = new.entries
            guard let table, gridChanged || changed || old?.selected != new.selected else { return }
            let rows = table.rows(in: table.visibleRect)
            guard rows.length > 0 else { return }
            for index in rows.location..<NSMaxRange(rows) where index < entries.count {
                (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? NotesRowView).map { configure($0, index) }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let view = tableView.makeView(withIdentifier: NotesRowView.id, owner: nil) as? NotesRowView ?? NotesRowView()
            view.identifier = NotesRowView.id
            configure(view, row)
            return view
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        private func configure(_ view: NotesRowView, _ row: Int) {
            guard let model else { return }
            let entry = entries[row]
            let selected: Bool = if case let .note(note, _) = entry { note.path == model.selected } else { false }
            view.show(entry, grid: model.grid, selected: selected, hovered: hovered == row)
        }

        func hover(_ row: Int?) {
            guard row != hovered, let table else { return }
            let previous = hovered
            hovered = row
            for index in [previous, row].compactMap({ $0 }) where index < entries.count {
                (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? NotesRowView).map { configure($0, index) }
            }
        }

        func click(_ row: Int, at x: CGFloat, count: Int) {
            guard let model, row >= 0, row < entries.count else { return }
            switch entries[row] {
            case let .folder(folder, _): model.openFolder(folder)
            case let .note(note, _):
                // The title opens the note, as does a double click; elsewhere a click previews it.
                let onTitle = x >= NotesTable.inset && x <= NotesTable.inset + NotesRowView.titleWidth(note, grid: model.grid)
                if count >= 2 || onTitle { model.open(note.path) } else { model.preview(note.path) }
            }
        }

        func menu(_ row: Int) -> NSMenu? {
            guard let model, row >= 0, row < entries.count, case let .note(note, _) = entries[row] else { return nil }
            return model.menu(note)
        }
    }
}

/// The table: hover and clicks go to the coordinator by row.
final class NotesTableView: NSTableView {
    weak var coordinator: NotesRowTable.Coordinator?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    private func rowAt(_ event: NSEvent) -> Int {
        row(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let row = rowAt(event)
        coordinator?.hover(row >= 0 ? row : nil)
    }

    override func mouseExited(with event: NSEvent) { coordinator?.hover(nil) }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        coordinator?.click(row(at: point), at: point.x, count: event.clickCount)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        coordinator?.menu(rowAt(event))
    }
}

/// One row, drawn: the selected or hovered pill, then the four columns of
/// `NotesGrid` (subject, snippet, type chips, date).
final class NotesRowView: NSView {
    static let id = NSUserInterfaceItemIdentifier("notesRow")

    private var entry: NotesRowTable.Entry?
    private var grid = NotesGrid()
    private var selected = false
    private var hovered = false

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        switch entry {
        case let .folder(folder, count): "\((folder as NSString).lastPathComponent), \(count) notes"
        case let .note(note, _): note.displayTitle
        case nil: nil
        }
    }

    func show(_ entry: NotesRowTable.Entry, grid: NotesGrid, selected: Bool, hovered: Bool) {
        guard entry != self.entry || grid != self.grid || selected != self.selected || hovered != self.hovered else { return }
        self.entry = entry
        self.grid = grid
        self.selected = selected
        self.hovered = hovered
        needsDisplay = true
    }

    private static func font(_ size: CGFloat) -> NSFont {
        MacTokens.inter((size * MacAppearance.uiScale).rounded(.toNearestOrAwayFromZero))
    }

    private static func attributes(_ size: CGFloat, _ ink: MacTokens.Ink) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return [.font: font(size), .foregroundColor: MacTokens.ns(ink), .paragraphStyle: p]
    }

    /// How wide the title draws: a click inside it opens the note.
    static func titleWidth(_ note: NoteSummary, grid: NotesGrid) -> CGFloat {
        min(grid.subject, ceil((note.displayTitle as NSString).size(withAttributes: [.font: font(MacTokens.textXs)]).width))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let entry else { return }
        let inset = MacTokens.pageGutter - MacTokens.space2
        if selected || hovered {
            MacTokens.ns(selected ? .surfaceActive : .surfaceHover).setFill()
            let pill = bounds.insetBy(dx: inset, dy: 0)
            NSBezierPath(roundedRect: pill, xRadius: MacTokens.radius, yRadius: MacTokens.radius).fill()
        }
        var x = NotesTable.inset
        let row = MacTokens.textXs, meta = MacTokens.text2xs
        func text(_ string: String, _ attrs: [NSAttributedString.Key: Any], x: CGFloat, width: CGFloat, right: Bool = false) {
            guard width > 0, !string.isEmpty else { return }
            let font = attrs[.font] as! NSFont
            let height = ceil(font.ascender - font.descender)
            var at = x
            if right { at = x + width - min(width, ceil((string as NSString).size(withAttributes: attrs).width)) }
            (string as NSString).draw(with: CGRect(x: at, y: (bounds.height - height) / 2, width: x + width - at, height: height),
                                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
        }
        switch entry {
        case let .folder(folder, count):
            let icon: CGFloat = 16
            if let image = NSImage(named: KoreIcon.asset("Folder", size: icon)) {
                let ink = MacTokens.ns(.textSecondary)
                let tinted = NSImage(size: NSSize(width: icon, height: icon), flipped: false) { rect in
                    image.draw(in: rect)
                    ink.set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: CGRect(x: x, y: (bounds.height - icon) / 2, width: icon, height: icon), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            text((folder as NSString).lastPathComponent, Self.attributes(row, .text), x: x + icon + MacTokens.space2, width: grid.subject - icon - MacTokens.space2)
            x += grid.subject + NotesGrid.gap
            text("\(count) note\(count == 1 ? "" : "s")", Self.attributes(row, .textMuted), x: x, width: grid.snippet)
        case let .note(note, tags):
            text(note.displayTitle, Self.attributes(row, .text), x: x, width: grid.subject)
            x += grid.subject + NotesGrid.gap
            text(note.preview, Self.attributes(row, .textSecondary), x: x, width: grid.snippet)
            if grid.snippet > 0 { x += grid.snippet + NotesGrid.gap }
            if grid.types > 0 {
                drawChips(tags, right: x + grid.types)
                x += grid.types + NotesGrid.gap
            }
            text(RelativeDay.recency(note.modified), Self.attributes(meta, .textSecondary), x: x, width: grid.updated, right: true)
        }
    }

    /// TagChips(neutral): two chips at most, right-aligned, then "+N".
    private func drawChips(_ tags: [String], right: CGFloat) {
        guard !tags.isEmpty else { return }
        let chip = Self.attributes(MacTokens.text2xs, .textSecondary)
        let more = Self.attributes(MacTokens.text2xs, .textMuted)
        var x = right
        if tags.count > 2 {
            let label = "+\(tags.count - 2)"
            let w = ceil((label as NSString).size(withAttributes: more).width)
            x -= w
            (label as NSString).draw(at: CGPoint(x: x, y: (bounds.height - (more[.font] as! NSFont).boundingRectForFont.height) / 2), withAttributes: more)
            x -= MacTokens.space1
        }
        let font = chip[.font] as! NSFont
        let height = ceil(font.ascender - font.descender) + 4
        for tag in tags.prefix(2).reversed() {
            let label = tag.split(separator: "/").last.map(String.init) ?? tag
            let remaining = x - (right - grid.types)
            guard remaining >= MacTokens.space2 * 2 + 16 else { break }
            let w = min(remaining, ceil((label as NSString).size(withAttributes: chip).width) + MacTokens.space2 * 2)
            let box = CGRect(x: x - w, y: (bounds.height - height) / 2, width: w, height: height)
            MacTokens.ns(.surfaceHover).setFill()
            NSBezierPath(roundedRect: box, xRadius: height / 2, yRadius: height / 2).fill()
            (label as NSString).draw(with: box.insetBy(dx: MacTokens.space2, dy: 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: chip)
            x = box.minX - MacTokens.space1
        }
    }
}
