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
    }

    /// The folders, then the notes. A row is put together when it is drawn:
    /// a list of thousands costs the page only the rows on screen, and the
    /// same lists again compare at once.
    struct Rows: Equatable {
        var folders: [String] = []
        var counts: [Int] = []
        var notes: [NoteSummary] = []
        var tags: [String: [String]] = [:]

        var count: Int { folders.count + notes.count }

        subscript(row: Int) -> Entry {
            guard row >= folders.count else { return .folder(folders[row], count: counts[row]) }
            let note = notes[row - folders.count]
            return .note(note, tags: tags[note.path] ?? [])
        }

        /// The same rows in the same order, whatever each now says.
        func lists(_ other: Rows) -> Bool {
            folders == other.folders && (notes == other.notes || notes.elementsEqual(other.notes) { $0.path == $1.path })
        }
    }

    let rows: Rows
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
        var entries = Rows()
        var hovered: Int?

        func update(_ new: NotesRowTable) {
            let old = model
            model = new
            let changed = entries != new.rows
            if changed && !entries.lists(new.rows) {
                entries = new.rows
                hovered = nil
                table?.reloadData()
                return
            }
            // Same rows: redraw only what changed (a title, the column widths).
            let gridChanged = old.map { $0.grid != new.grid } ?? true
            entries = new.rows
            guard let table, gridChanged || changed else { return }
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
            view.show(entries[row], grid: model.grid, hovered: hovered == row)
        }

        func hover(_ row: Int?) {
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
            case let .folder(folder, _): model.openFolder(folder)
            case let .note(note, _): model.open(note.path)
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
/// `NotesGrid` (subject, snippet, type chips, date).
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
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        switch entry {
        case let .folder(folder, count): "\((folder as NSString).lastPathComponent), \(count) notes"
        case let .note(note, _): note.displayTitle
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

    private static func font(_ size: CGFloat) -> NSFont {
        MacTokens.inter((size * MacAppearance.uiScale).rounded(.toNearestOrAwayFromZero))
    }

    private static func attributes(_ size: CGFloat, _ ink: MacTokens.Ink) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return [.font: font(size), .foregroundColor: MacTokens.ns(ink), .paragraphStyle: p]
    }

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
        /// A subject led by its glyph, as the sidebar draws folders and files.
        func subject(_ name: String, icon: String, _ attrs: [NSAttributedString.Key: Any]) {
            let size: CGFloat = 16
            if let image = NSImage(named: KoreIcon.asset(icon, size: size)) {
                let ink = MacTokens.ns(.textSecondary)
                let tinted = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
                    image.draw(in: rect)
                    ink.set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: CGRect(x: x, y: (bounds.height - size) / 2, width: size, height: size), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            text(name, attrs, x: x + size + MacTokens.space2, width: grid.subject - size - MacTokens.space2)
        }
        switch entry {
        case let .folder(folder, count):
            subject((folder as NSString).lastPathComponent, icon: "Folder", Self.attributes(row, .text))
            x += grid.subject + NotesGrid.gap
            text("\(count) note\(count == 1 ? "" : "s")", Self.attributes(row, .textMuted), x: x, width: grid.snippet)
        case let .note(note, tags):
            // A vault file listed with the notes (a picture, a PDF, a page):
            // its kind's glyph, so it never reads as an empty note.
            let ext = (note.path as NSString).pathExtension.lowercased()
            if ext.isEmpty || ext == "md" {
                text(note.displayTitle, Self.attributes(row, .text), x: x, width: grid.subject)
            } else {
                subject(note.displayTitle, icon: VaultFile.Kind(extension: ext).icon, Self.attributes(row, .text))
            }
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
