import AppKit
import SwiftUI

/// The All notes rows drawn by AppKit: one reused view per visible row that
/// draws its icon, title, opening sentence, type and date straight into its
/// layer, under a quiet label per group of days. A SwiftUI view per row cost ~5 ms each
/// as rows scrolled in (Mario 2026-12-18: speed goes to the Native apps).
struct NotesRowTable: NSViewRepresentable {
    enum Entry: Equatable {
        /// A group's name over its rows.
        case label(String)
        case folder(String, count: Int)
        /// `timed` says the hour of a day the label already names.
        case note(NoteSummary, type: NoteType?, timed: Bool)

        var id: String {
            switch self {
            case let .label(words): "label:" + words
            case let .folder(folder, _): "folder:" + folder
            case let .note(note, _, _): note.path
            }
        }

        var isLabel: Bool { if case .label = self { true } else { false } }
    }

    let entries: [Entry]
    let grid: NotesGrid
    let bottomInset: CGFloat
    let open: (String) -> Void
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
            // Same rows: redraw only what changed (a title, the column widths).
            let gridChanged = old.map { $0.grid != new.grid } ?? true
            entries = new.entries
            guard let table, gridChanged || changed else { return }
            let rows = table.rows(in: table.visibleRect)
            guard rows.length > 0 else { return }
            for index in rows.location..<NSMaxRange(rows) where index < entries.count {
                (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? NotesRowView).map { configure($0, index) }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

        /// A label stands 14 clear of the group above it.
        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard entries.indices.contains(row), row > 0, case .label = entries[row] else { return MacTokens.rowSingle }
            return MacTokens.rowSingle + 14
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let view = tableView.makeView(withIdentifier: NotesRowView.id, owner: nil) as? NotesRowView ?? NotesRowView()
            view.identifier = NotesRowView.id
            configure(view, row)
            return view
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        private func configure(_ view: NotesRowView, _ row: Int) {
            guard let model else { return }
            view.show(entries[row], grid: model.grid, hovered: hovered == row)
        }

        func hover(_ row: Int?) {
            var row = row
            if let at = row, !entries.indices.contains(at) || entries[at].isLabel { row = nil }
            guard row != hovered, let table else { return }
            let previous = hovered
            hovered = row
            for index in [previous, row].compactMap({ $0 }) where index < entries.count {
                (table.view(atColumn: 0, row: index, makeIfNecessary: false) as? NotesRowView).map { configure($0, index) }
            }
        }

        /// A click anywhere on a row opens it: with no side panel there is
        /// nothing to preview a note in.
        func click(_ row: Int) {
            guard let model, row >= 0, row < entries.count else { return }
            switch entries[row] {
            case .label: break
            case let .folder(folder, _): model.openFolder(folder)
            case let .note(note, _, _): model.open(note.path)
            }
        }

        func menu(_ row: Int) -> NSMenu? {
            guard let model, row >= 0, row < entries.count, case let .note(note, _, _) = entries[row] else { return nil }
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
        // Nothing lights up under a dialog or Settings laid over the table.
        let row = pointerLandsHere(event) ? rowAt(event) : -1
        coordinator?.hover(row >= 0 ? row : nil)
    }

    override func mouseExited(with event: NSEvent) { coordinator?.hover(nil) }

    override func mouseDown(with event: NSEvent) {
        // The first click opens; a double click's second adds nothing.
        guard event.clickCount == 1 else { return }
        coordinator?.click(rowAt(event))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        coordinator?.menu(rowAt(event))
    }
}

/// One row, drawn: the hovered pill, then the four columns of
/// `NotesGrid` (icon and title, opening sentence, type, date).
final class NotesRowView: NSView {
    static let id = NSUserInterfaceItemIdentifier("notesRow")

    private var entry: NotesRowTable.Entry?
    private var grid = NotesGrid()
    private var hovered = false

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { entry?.isLabel == true ? .staticText : .button }
    override func accessibilityLabel() -> String? {
        switch entry {
        case let .label(words): words
        case let .folder(folder, count): "\((folder as NSString).lastPathComponent), \(count) notes"
        case let .note(note, _, _): note.displayTitle
        case nil: nil
        }
    }

    func show(_ entry: NotesRowTable.Entry, grid: NotesGrid, hovered: Bool) {
        guard entry != self.entry || grid != self.grid || hovered != self.hovered else { return }
        self.entry = entry
        self.grid = grid
        self.hovered = hovered
        needsDisplay = true
    }

    private static func attributes(_ size: CGFloat, _ ink: MacTokens.Ink) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return [.font: MacTokens.scaledInter(size), .foregroundColor: MacTokens.ns(ink), .paragraphStyle: p]
    }

    /// Kore's icons in the rows' ink, made once: a list draws the same few
    /// on every line.
    private static var icons: [String: NSImage] = [:]

    private static func icon(_ name: String, dark: Bool) -> NSImage? {
        let key = "\(name) \(dark) \(MacInks.shared.version)"
        if let known = icons[key] { return known }
        let made = NSImage.kore(name, size: iconSize, color: MacTokens.ns(.textSecondary))
        icons[key] = made
        return made
    }

    private static let iconSize: CGFloat = 16

    override func draw(_ dirtyRect: NSRect) {
        guard let entry else { return }
        let inset = MacTokens.pageGutter - MacTokens.space2
        if hovered {
            MacTokens.ns(.surfaceHover).setFill()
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
            // One line cut at its last character (the paragraph style's tail
            // truncation): word wrapping would end it at a word, half empty.
            (string as NSString).draw(with: CGRect(x: at, y: (bounds.height - height) / 2, width: x + width - at, height: height),
                                      options: [.usesLineFragmentOrigin], attributes: attrs)
        }
        /// A title behind its icon, as the sidebar draws folders and types.
        func subject(_ name: String, icon: String, glyph: String? = nil) {
            let box = CGRect(x: x, y: (bounds.height - Self.iconSize) / 2, width: Self.iconSize, height: Self.iconSize)
            if let glyph {
                (glyph as NSString).draw(at: box.origin, withAttributes: [.font: NSFont.systemFont(ofSize: 13)])
            } else {
                let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                Self.icon(icon, dark: dark)?.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let taken = Self.iconSize + MacTokens.space2
            text(name, Self.attributes(row, .text), x: x + taken, width: grid.subject - taken)
        }
        switch entry {
        case let .label(words):
            let attrs = Self.attributes(meta, .textSecondary), font = attrs[.font] as! NSFont
            let height = ceil(font.ascender - font.descender)
            // Centred in the line it stands on, the space above it left clear.
            (words as NSString).draw(at: CGPoint(x: x, y: bounds.height - (MacTokens.rowSingle + height) / 2), withAttributes: attrs)
        case let .folder(folder, count):
            subject((folder as NSString).lastPathComponent, icon: "Folder")
            x += grid.subject + NotesGrid.gap
            text("\(count) note\(count == 1 ? "" : "s")", Self.attributes(row, .textSecondary), x: x, width: grid.snippet)
        case let .note(note, type, timed):
            // A vault file listed with the notes (a picture, a PDF, a page)
            // has its kind's icon, so it never reads as an empty note.
            let ext = (note.path as NSString).pathExtension.lowercased()
            let isFile = !ext.isEmpty && ext != "md"
            subject(note.displayTitle, icon: isFile ? VaultFile.Kind(extension: ext).icon : type?.symbol ?? "Note", glyph: isFile ? nil : type?.glyph)
            x += grid.subject + NotesGrid.gap
            if grid.snippet > 0 {
                text(PreviewLine.withoutTags(note.preview), Self.attributes(row, .textSecondary), x: x, width: grid.snippet)
                x += grid.snippet + NotesGrid.gap
            }
            if grid.types > 0 {
                text(type?.name ?? "", Self.attributes(meta, .textSecondary), x: x, width: grid.types)
                x += grid.types + NotesGrid.gap
            }
            text(timed ? DateDisplay.time(note.modified) : RelativeDay.recency(note.modified), Self.attributes(meta, .textSecondary), x: x, width: grid.updated, right: true)
        }
    }
}
