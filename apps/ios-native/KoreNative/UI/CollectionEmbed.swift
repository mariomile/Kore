import SwiftUI
import UIKit

/// A ` ```collection ` fence drawn as a live view of a type's notes, laid
/// over the room the fence's paragraph keeps (as `WebCard`): a header with
/// the type, its count, View options and a way to remove it, the layout
/// pills, then a preview of the rows (apps/desktop/src/editor/collection-embed).
final class CollectionCard: UIView, LiveCard {
    private let host: UIHostingController<AnyView>
    private let store: VaultStore

    init(fence: CollectionFence, store: VaultStore, open: @escaping (NoteSummary) -> Void,
         change: @escaping (CollectionFence, CollectionFence?) -> Void, height: @escaping (CGFloat) -> Void) {
        self.store = store
        host = UIHostingController(rootView: AnyView(EmptyView()))
        super.init(frame: .zero)
        let root = CollectionEmbedView(written: fence, open: open, change: change,
                                       present: { [weak self] in self?.present($0) }, height: height)
            .environment(store)
        host.rootView = AnyView(root)
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
        addSubview(host.view)
        accessibilityIdentifier = "collection-embed"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func stop() {}

    /// A card with nothing in it, while the editor has no vault yet.
    static var empty: any LiveCard { EmptyCard() }

    /// A sheet over the note (the card's own view has no controller).
    private func present(_ content: AnyView) {
        guard var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIHostingController(rootView: AnyView(content.environment(store).tint(Color(token: Tokens.accent))))
        if let presentation = sheet.sheetPresentationController {
            presentation.detents = [.medium(), .large()]
            presentation.prefersGrabberVisible = true
        }
        top.present(sheet, animated: true)
    }
}

private final class EmptyCard: UIView, LiveCard {
    func stop() {}
}

/// The fence the card shows, kept current while its options sheet writes
/// several changes in a row.
private final class FenceBox {
    var fence: CollectionFence
    init(_ fence: CollectionFence) { self.fence = fence }
}

struct CollectionEmbedView: View {
    /// The fence as the note has it.
    let written: CollectionFence
    let open: (NoteSummary) -> Void
    /// Writes the fence back (nil removes it from the note).
    let change: (CollectionFence, CollectionFence?) -> Void
    let present: (AnyView) -> Void
    let height: (CGFloat) -> Void
    @Environment(VaultStore.self) private var store
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    @State private var loaded = false
    @State private var all = false

    /// The settings it draws with: the fence's own, or its saved view's.
    private var lens: SavedView { store.lens(of: written) }
    private var isDeleted: Bool { store.view(of: written) == .deleted }

    /// Rows a preview shows before "Show all".
    static let preview = 8
    static let laneCards = 4

    // MARK: What it shows

    var body: some View {
        let source = store.selection(of: written)
        let notes = source.notes
        let properties = source.properties
        let lens = lens, isDeleted = isDeleted
        let typed = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let rows = TypeLens.sort(TypeLens.filter(typed, lens.filters, match: lens.match, properties: properties), lens.sorts, properties: properties)
        let shown = properties.filter { lens.hidden?.contains($0.key) != true }
        VStack(alignment: .leading, spacing: Tokens.space2) {
            header(source, count: rows.count)
            if !isDeleted { pills(properties) }
            if source.isLost {
                message("Saved view “\(source.title)” could not be found.")
            } else if isDeleted {
                message("This view was deleted.")
            } else if !loaded {
                message("Loading view\u{2026}")
            } else if rows.isEmpty {
                message(lens.filters.isEmpty ? "No notes yet." : "No notes match this view.")
            } else {
                switch lens.noteLayout {
                case .board: board(rows, properties: properties, shown: shown)
                case .calendar: calendar(rows, properties: properties)
                case .timeline: timeline(rows, properties: properties)
                case .grid: grid(rows, properties: properties, shown: shown)
                default: table(rows, properties: properties, shown: shown)
                }
            }
        }
        .padding(Tokens.space3)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { height(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, value in height(value) }
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: notes.map(\.path) + [String(store.revision)]) {
            let vault = store.vault, paths = notes.map(\.path)
            values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value
            loaded = true
        }
    }

    // MARK: Header

    /// Tauri's embed header: the type, its count and a chevron to its page,
    /// then View options and remove as plain icons.
    private func header(_ source: CollectionSelection, count: Int) -> some View {
        let title = source.title
        // The options list every field its notes have.
        let type = source.types.first?.showing(source.properties)
        return HStack(spacing: Tokens.space2) {
            Group {
                if let glyph = type?.glyph {
                    Text(glyph).font(.kore(.row))
                } else {
                    KoreIcon(name: type?.symbol ?? "Sym-widget", size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                }
            }
            .frame(width: 22)
            Button {
                guard let tag = typeTag else { return }
                Haptics.selection()
                IntentInbox.shared.tag = tag
            } label: {
                HStack(spacing: 6) {
                    Text(title).font(.kore(.headline)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Text("\(count)").font(.kore(.control)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                    if typeTag != nil {
                        KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                .frame(minHeight: KoreLayout.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(KorePressStyle())
            .disabled(typeTag == nil)
            .accessibilityLabel("Open \(title)")
            Spacer(minLength: 0)
            if let type, !isDeleted {
                iconButton("Sliders", label: "View options", lit: lens.narrowed) { options(type) }
            }
            iconButton("Trash", label: "Remove view from note", lit: false) { change(written, nil) }
        }
    }

    /// The tag whose page the chevron opens: the type's. A reusable
    /// collection has no page of its own.
    private var typeTag: String? {
        if case .tag(let tag) = written.selection { tag } else { nil }
    }

    private func iconButton(_ icon: String, label: String, lit: Bool, action: @escaping () -> Void) -> some View {
        KoreIconButton(icon: icon, label: label, kind: .content, tint: lit ? Tokens.accent : Tokens.textSecondary) {
            Haptics.selection()
            action()
        }
    }

    /// Tauri's shape switcher: icons in one soft track, the chosen shape
    /// lit with its name, and only the shapes this type can draw (a board
    /// needs a field to group by, a calendar a date).
    private func pills(_ properties: [SchemaProperty]) -> some View {
        let shapes = CollectionFence.layouts.filter { layout in
            switch layout {
            case .board: !TypeBoardLayout.groupable(properties).isEmpty
            case .calendar, .timeline: TypeLens.dateField(properties) != nil
            default: true
            }
        }
        return KoreSegmented(
            options: shapes.map { .init(value: $0, icon: $0.icon, label: $0.label) },
            selection: Binding(get: { lens.noteLayout }, set: { layout in
                guard lens.noteLayout != layout else { return }
                Haptics.selection()
                do { try change(FenceBox(written)) { $0.view = layout } } catch { Haptics.notify(.error) }
            }))
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.kore(.control))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Tokens.space2)
    }

    private func showAll(_ count: Int) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.koreFade) { all = true }
        } label: {
            Text("Show all \(count)")
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.accent))
                .frame(maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
    }

    private func options(_ type: NoteType) {
        let box = FenceBox(written)
        let state = TypeViewState.fence(type: type, lens: lens) { edit in
            try change(box, edit)
            return store.lens(of: box.fence)
        }
        present(AnyView(TypeViewOptionsSheet(type: type, state: state, layout: lens.noteLayout, failed: { _ in Haptics.notify(.error) }, embedded: true, savedIn: savedName)))
    }

    /// The saved view the block shows, by name.
    private var savedName: String? {
        if case .saved(let view) = store.view(of: written) { view.name } else { nil }
    }

    /// Changes the settings where the block keeps them: its lines in the
    /// note, or the saved view it shows.
    private func change(_ box: FenceBox, _ edit: (inout SavedView) throws -> Void) throws {
        guard let own = try store.change(box.fence, edit), own != box.fence else { return }
        change(box.fence, own)
        box.fence = own
    }

    // MARK: Layouts

    private func openRow(_ note: NoteSummary) {
        Haptics.selection()
        open(note)
    }

    /// The type page's table, edge to edge in the card: its first notes, a
    /// tap opening each, then a New row.
    private func table(_ rows: [TypeRow], properties: [SchemaProperty], shown: [SchemaProperty]) -> some View {
        let limit = all ? rows.count : Self.preview
        let plot = TypeTablePlot(rows: rows, properties: properties, lens: lens, hidden: Set(lens.hidden ?? []),
                                 folded: [], frozen: "", widths: TypeTablePlot.widths(shown, Array(rows.prefix(limit))))
        var room = limit
        // The first notes, each under its group's head.
        let lines = plot.lines.prefix { line in
            guard case .note = line else { return room > 0 }
            room -= 1
            return room >= 0
        }
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        headCell("Title", width: TypeTablePlot.titleWidth, alignment: .leading, lead: Tokens.space3)
                        ForEach(plot.columns) { headCell($0.property.name, width: $0.width, alignment: $0.trailing ? .trailing : .leading) }
                    }
                    .gridLine(.bottom)
                    ForEach(lines) { line in
                        switch line {
                        case .group(let lane, _):
                            TypeGroupLabel(lane: lane)
                                .padding(.horizontal, Tokens.space3)
                                .frame(minHeight: TypeTablePlot.headerHeight)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .gridLine(.bottom)
                        case .note(let row):
                            tableRow(row, plot)
                        }
                    }
                    newRow
                }
            }
            .padding(.horizontal, -Tokens.space3)
            if limit < rows.count { showAll(rows.count) }
        }
    }

    private func tableRow(_ row: TypeRow, _ plot: TypeTablePlot) -> some View {
        let height = plot.heights[row.id] ?? TypeTablePlot.rowHeight
        return Button { openRow(row.note) } label: {
            HStack(spacing: 0) {
                Text(row.note.displayTitle)
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .padding(.leading, Tokens.space3)
                    .padding(.trailing, TypeTablePlot.cellPadding)
                    .frame(width: TypeTablePlot.titleWidth, height: height, alignment: .leading)
                    .gridLine(.trailing)
                ForEach(plot.columns) { column in
                    TypeValue(row: row, property: column.property, finished: plot.finished.contains(row.id), colors: column.colors)
                        .padding(.horizontal, TypeTablePlot.cellPadding)
                        .frame(width: column.width, height: height, alignment: column.trailing ? .trailing : .leading)
                        .clipped()
                        .gridLine(.trailing, shown: column != plot.columns.last)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CellPressStyle())
        .gridLine(.bottom)
        .accessibilityLabel(row.note.displayTitle)
    }

    private var canAdd: Bool {
        let source = store.selection(of: written)
        return source.definition != nil || !source.types.isEmpty
    }

    private func newNote() -> NoteSummary? {
        let source = store.selection(of: written)
        if let definition = source.definition { return try? store.newNote(inCollection: definition.note) }
        return source.types.first.flatMap { store.newNote(of: $0) }
    }

    /// "New" under the rows: a note this collection takes, opened to write.
    private var newRow: some View {
        Button {
            guard let note = newNote() else { return }
            Haptics.selection()
            open(note)
        } label: {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: "Plus", size: 16)
                Text("New").font(.kore(.control))
            }
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(.horizontal, Tokens.space3)
            .frame(height: TypeTablePlot.headerHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
        .disabled(!canAdd)
        .accessibilityLabel("New")
    }

    private func headCell(_ name: String, width: CGFloat, alignment: Alignment, lead: CGFloat = TypeTablePlot.cellPadding) -> some View {
        Text(name)
            .font(.kore(.secondary, .medium))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .lineLimit(1)
            .padding(.leading, lead)
            .padding(.trailing, TypeTablePlot.cellPadding)
            .frame(width: width, height: TypeTablePlot.headerHeight, alignment: alignment)
            .gridLine(.trailing)
    }

    @ViewBuilder private func board(_ rows: [TypeRow], properties: [SchemaProperty], shown: [SchemaProperty]) -> some View {
        let choices = TypeBoardLayout.groupable(properties)
        if let property = choices.first(where: { $0.key == lens.group }) ?? choices.first {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Tokens.space2) {
                    // A preview keeps the lanes that hold notes.
                    ForEach(TypeBoardLayout.lanes(rows, by: property).filter { !$0.rows.isEmpty }) { lane in
                        // Tauri's lane: a grey column, its dot, name and count on top.
                        VStack(alignment: .leading, spacing: Tokens.space2) {
                            HStack(spacing: 6) {
                                if let color = lane.color {
                                    Circle().fill(Color(token: Tokens.optionDot(color))).frame(width: 8, height: 8)
                                }
                                Text(lane.label).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                Text("\(lane.rows.count)").font(.kore(.secondary)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            .padding(.horizontal, Tokens.space1)
                            .padding(.vertical, Tokens.space1)
                            ForEach(lane.rows.prefix(Self.laneCards)) { row in
                                card(row, fields: shown.filter { $0.key != property.key }, of: properties)
                            }
                            if lane.rows.count > Self.laneCards {
                                Text("+\(lane.rows.count - Self.laneCards) more")
                                    .font(.kore(.secondary))
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                                    .padding(.leading, Tokens.space1)
                            }
                        }
                        .padding(Tokens.space2)
                        .frame(width: 216, alignment: .topLeading)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                    }
                }
            }
        } else {
            message("A board needs a select, status or checkbox field.")
        }
    }

    private func card(_ row: TypeRow, fields: [SchemaProperty], of properties: [SchemaProperty]) -> some View {
        let filled = fields.filter { !TypeLens.cell(row, $0).text.isEmpty }.prefix(2)
        // The status that ends a note may be a field the card doesn't show.
        let finished = TypeTableModel.finished(row, properties)
        return Button { openRow(row.note) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(row.note.displayTitle)
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                ForEach(Array(filled), id: \.key) { TypeValue(row: row, property: $0, finished: finished, role: .secondary) }
            }
            .padding(Tokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous))
        }
        .buttonStyle(KorePressStyle())
        .accessibilityLabel(row.note.displayTitle)
    }

    @ViewBuilder private func calendar(_ rows: [TypeRow], properties: [SchemaProperty]) -> some View {
        if let field = TypeLens.dateField(properties) {
            let today = TaskDates.iso.string(from: Date())
            let dated = rows.compactMap { row -> (day: String, row: TypeRow)? in
                guard let day = row.values[field.key].flatMap({ TypeLens.day($0.text) }), day >= today else { return nil }
                return (day, row)
            }
            .sorted { $0.day < $1.day }
            .prefix(Self.preview)
            if dated.isEmpty {
                message("Nothing on the calendar from today on.")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(dated), id: \.row.id) { item in
                        Button { openRow(item.row.note) } label: {
                            HStack(spacing: Tokens.space3) {
                                Text(Self.dayLabel(item.day))
                                    .font(.kore(.secondary, .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Color(token: item.day == today ? Tokens.accentSoftText : Tokens.textMuted))
                                    .frame(width: 92, alignment: .leading)
                                Text(item.row.note.displayTitle)
                                    .font(.kore(.control, .medium))
                                    .foregroundStyle(Color(token: Tokens.text))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: KoreLayout.rowSingle)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KorePressStyle())
                        .accessibilityLabel(item.row.note.displayTitle)
                    }
                }
            }
        } else {
            message("A calendar needs a date field.")
        }
    }

    /// The type page's timeline, edge to edge in the card.
    @ViewBuilder private func timeline(_ rows: [TypeRow], properties: [SchemaProperty]) -> some View {
        if let fields = TypeTimelineLayout.fields(properties, start: lens.start, end: lens.end) {
            TypeTimeline(rows: rows, fields: fields, zoom: lens.zoom ?? .month, setZoom: { zoom in
                do { try change(FenceBox(written)) { $0.zoom = zoom } } catch { Haptics.notify(.error) }
            }, open: openRow).padding(.horizontal, -Tokens.space3)
        } else {
            message("A timeline needs a date field.")
        }
    }

    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return formatter
    }()

    static func dayLabel(_ day: String) -> String {
        guard let date = TaskDates.iso.date(from: day) else { return day }
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
        return dayFormat.string(from: date)
    }

    private func grid(_ rows: [TypeRow], properties: [SchemaProperty], shown: [SchemaProperty]) -> some View {
        let limit = all ? rows.count : Self.preview
        return VStack(alignment: .leading, spacing: 0) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Tokens.space2), GridItem(.flexible(), spacing: Tokens.space2)], spacing: Tokens.space2) {
                ForEach(rows.prefix(limit)) { row in card(row, fields: shown, of: properties) }
            }
            if limit < rows.count { showAll(rows.count) }
        }
    }
}
