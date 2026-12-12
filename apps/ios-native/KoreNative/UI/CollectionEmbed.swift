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
        let root = CollectionEmbedView(fence: fence, open: open, change: change,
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
    let fence: CollectionFence
    let open: (NoteSummary) -> Void
    /// Writes the fence back (nil removes it from the note).
    let change: (CollectionFence, CollectionFence?) -> Void
    let present: (AnyView) -> Void
    let height: (CGFloat) -> Void
    @Environment(VaultStore.self) private var store
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    @State private var loaded = false
    @State private var all = false
    @State private var box: FenceBox?

    /// Rows a preview shows before "Show all".
    static let preview = 8
    static let laneCards = 4

    // MARK: What it shows

    private var source: (type: NoteType?, tags: [String], include: [String], exclude: [String]) {
        switch fence.selection {
        case .tag(let tag):
            return (type(tag), [tag], [], [])
        case .definition(let reference):
            guard let note = store.resolve(reference), let text = try? store.vault.read(note.path),
                  let head = NoteText.splitFrontmatter(text).0,
                  let kore = TypeYAML.parse(head)["kore"] as? [String: Any],
                  let sources = kore["sources"] as? [String: Any] else { return (nil, [], [], []) }
            func list(_ key: String) -> [String] { (sources[key] as? [Any] ?? []).map { "\($0)" } }
            let tags = list("tags").map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            return (tags.lazy.compactMap(type).first, tags, list("include"), list("exclude"))
        }
    }

    private func type(_ tag: String) -> NoteType? {
        let key = NoteType.fold(tag)
        return store.types.first { $0.key == key }
    }

    private var title: String {
        switch fence.selection {
        case .tag(let tag): source.type?.name ?? "#" + tag
        case .definition(let reference): VaultStore.linkTarget(reference.replacingOccurrences(of: #"^\[\[|\]\]$"#, with: "", options: .regularExpression))
        }
    }

    private func notes(_ source: (type: NoteType?, tags: [String], include: [String], exclude: [String])) -> [NoteSummary] {
        var seen = Set<String>()
        var notes: [NoteSummary] = []
        for tag in source.tags {
            for note in store.notes(ofType: NoteType.fold(tag)) where seen.insert(note.path).inserted { notes.append(note) }
        }
        for link in source.include {
            if let note = store.resolve(link.replacingOccurrences(of: #"^\[\[|\]\]$"#, with: "", options: .regularExpression)), seen.insert(note.path).inserted { notes.append(note) }
        }
        let out = Set(source.exclude.compactMap { store.resolve($0.replacingOccurrences(of: #"^\[\[|\]\]$"#, with: "", options: .regularExpression))?.path })
        return notes.filter { !out.contains($0.path) }
    }

    var body: some View {
        let source = source
        let notes = notes(source)
        let type = source.type
        let properties = type?.properties ?? []
        let lens = fence.lens
        let typed = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let rows = TypeLens.sort(TypeLens.filter(typed, lens.filters, match: lens.match, properties: properties), lens.sorts, properties: properties)
        let shown = properties.filter { !fence.hidden.contains($0.key) }
        VStack(alignment: .leading, spacing: Tokens.space2) {
            header(type: type, count: rows.count)
            pills(properties)
            if !loaded {
                message("Loading view\u{2026}")
            } else if rows.isEmpty {
                message(fence.filters.isEmpty ? "No notes yet." : "No notes match this view.")
            } else {
                switch fence.view {
                case .board: board(rows, properties: properties, shown: shown)
                case .calendar: calendar(rows, properties: properties)
                case .grid: grid(rows, shown: shown)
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
    private func header(type: NoteType?, count: Int) -> some View {
        HStack(spacing: Tokens.space2) {
            Group {
                if let glyph = type?.glyph {
                    Text(glyph).font(.system(size: 16))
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
                    Text(title).font(.inter(16, .semibold)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Text("\(count)").font(.inter(14)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                    if typeTag != nil {
                        KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(typeTag == nil)
            .accessibilityLabel("Open \(title)")
            Spacer(minLength: 0)
            if let type {
                iconButton("Sliders", label: "View options", lit: fence.lens.narrowed) { options(type) }
            }
            iconButton("Trash", label: "Remove view from note", lit: false) { change(fence, nil) }
        }
    }

    /// The tag whose page the chevron opens: the type's.
    private var typeTag: String? {
        switch fence.selection {
        case .tag(let tag): tag
        case .definition: source.type?.key
        }
    }

    private func iconButton(_ icon: String, label: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            KoreIcon(name: icon, size: 18)
                .foregroundStyle(Color(token: lit ? Tokens.accentSoftText : Tokens.textMuted))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color(token: lit ? Tokens.accentSoft : .clear)))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }

    /// Tauri's shape switcher: icons in one soft track, the chosen shape
    /// lit with its name, and only the shapes this type can draw (a board
    /// needs a field to group by, a calendar a date).
    private func pills(_ properties: [SchemaProperty]) -> some View {
        let shapes = CollectionFence.layouts.filter { layout in
            switch layout {
            case .board: !TypeBoardLayout.groupable(properties).isEmpty
            case .calendar: TypeLens.dateField(properties) != nil
            default: true
            }
        }
        return HStack(spacing: 2) {
            ForEach(shapes, id: \.self) { layout in
                let on = fence.view == layout
                Button {
                    guard !on else { return }
                    Haptics.selection()
                    var next = fence
                    next.view = layout
                    change(fence, next)
                } label: {
                    HStack(spacing: 6) {
                        KoreIcon(name: layout.icon, size: 16)
                        if on { Text(layout.label).font(.inter(14, .medium)) }
                    }
                    .foregroundStyle(Color(token: on ? Tokens.text : Tokens.textMuted))
                    .padding(.horizontal, on ? 12 : 10)
                    .frame(minWidth: 40, minHeight: 36)
                    .background(Capsule().fill(Color(token: on ? Tokens.surface : .clear)))
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(layout.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
        .frame(minHeight: 44)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.inter(14))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Tokens.space2)
    }

    private func showAll(_ count: Int) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.easeOut(duration: 0.15)) { all = true }
        } label: {
            Text("Show all \(count)")
                .font(.inter(14, .medium))
                .foregroundStyle(Color(token: Tokens.accentSoftText))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }

    private func options(_ type: NoteType) {
        let box = self.box ?? FenceBox(fence)
        box.fence = fence
        self.box = box
        let change = self.change
        let state = TypeViewState.fence(type: type, lens: fence.lens, hidden: fence.hidden, write: { view in
            let next = box.fence.with(view)
            guard next != box.fence else { return }
            change(box.fence, next)
            box.fence = next
        }, writeHidden: { keys in
            var next = box.fence
            next.hidden = keys
            guard next != box.fence else { return }
            change(box.fence, next)
            box.fence = next
        })
        present(AnyView(TypeViewOptionsSheet(type: type, state: state, layout: fence.view, failed: { _ in Haptics.notify(.error) }, embedded: true)))
    }

    // MARK: Layouts

    private func openRow(_ note: NoteSummary) {
        Haptics.selection()
        open(note)
    }

    /// Tauri's embedded table: the type page's grid (row numbers, column
    /// icons, hairlines) edge to edge in the card, then a New row.
    private func table(_ rows: [TypeRow], properties: [SchemaProperty], shown: [SchemaProperty]) -> some View {
        let limit = all ? rows.count : Self.preview
        var items: [(id: String, head: BoardLane?, row: TypeRow?, number: Int)] = []
        var count = 0
        if let key = fence.group, let property = TypeBoardLayout.tableGroupable(properties).first(where: { $0.key == key }) {
            for lane in TypeBoardLayout.lanes(rows, by: property) where !lane.rows.isEmpty {
                guard count < limit else { break }
                items.append(("h:" + lane.label, lane, nil, 0))
                for row in lane.rows.prefix(limit - count) { count += 1; items.append((lane.label + row.id, nil, row, count)) }
            }
        } else {
            for row in rows.prefix(limit) { count += 1; items.append((row.id, nil, row, count)) }
        }
        let number = TypeTable.numberWidth, titleWidth = TypeTable.titleWidth
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        headCell("#", icon: nil, width: number, alignment: .center)
                        headCell("Title", icon: "Note", width: titleWidth)
                        ForEach(shown, id: \.key) {
                            headCell($0.name, icon: TypeTable.icon($0.type), width: TypeTable.width($0.type),
                                     alignment: TypeTable.numeric($0.type) ? .trailing : .leading)
                        }
                    }
                    .gridLine(.bottom)
                    ForEach(items, id: \.id) { item in
                        if let lane = item.head {
                            HStack(spacing: Tokens.space2) {
                                GroupPill(label: lane.label, color: lane.color)
                                Text("\(lane.rows.count)").font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            .padding(.horizontal, Tokens.space3)
                            .frame(height: TypeTable.headerHeight)
                            .gridLine(.bottom)
                        } else if let row = item.row {
                            Button { openRow(row.note) } label: {
                                HStack(spacing: 0) {
                                    Text("\(item.number)")
                                        .font(.inter(11)).monospacedDigit()
                                        .foregroundStyle(Color(token: Tokens.textMuted).opacity(0.8))
                                        .frame(width: number, height: TypeTable.rowHeight)
                                        .gridLine(.trailing)
                                    Text(row.note.displayTitle)
                                        .font(.inter(14, .medium))
                                        .foregroundStyle(Color(token: Tokens.text))
                                        .lineLimit(1)
                                        .padding(.horizontal, 10)
                                        .frame(width: titleWidth, height: TypeTable.rowHeight, alignment: .leading)
                                        .gridLine(.trailing)
                                    ForEach(shown, id: \.key) { property in
                                        cell(row, property)
                                            .padding(.horizontal, 10)
                                            .frame(width: TypeTable.width(property.type), height: TypeTable.rowHeight,
                                                   alignment: TypeTable.numeric(property.type) ? .trailing : .leading)
                                            .gridLine(.trailing)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressScaleStyle())
                            .gridLine(.bottom)
                            .accessibilityLabel(row.note.displayTitle)
                        }
                    }
                    newRow(number: number, titleWidth: titleWidth)
                }
            }
            .padding(.horizontal, -Tokens.space3)
            if count < rows.count { showAll(rows.count) }
        }
    }

    /// "New" under the rows: a note of this type, opened to write.
    private func newRow(number: CGFloat, titleWidth: CGFloat) -> some View {
        Button {
            guard let type = source.type, let note = store.newNote(of: type) else { return }
            Haptics.selection()
            open(note)
        } label: {
            HStack(spacing: 0) {
                KoreIcon(name: "Plus", size: 14)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(width: number, height: TypeTable.rowHeight)
                    .gridLine(.trailing)
                Text("New")
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.horizontal, 10)
                    .frame(width: titleWidth, height: TypeTable.rowHeight, alignment: .leading)
                    .gridLine(.trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(source.type == nil)
        .accessibilityLabel("New")
    }

    private func headCell(_ name: String, icon: String?, width: CGFloat, alignment: Alignment = .leading) -> some View {
        HStack(spacing: 6) {
            if let icon { KoreIcon(name: icon, size: 14).foregroundStyle(Color(token: Tokens.textMuted)) }
            Text(name)
                .font(.inter(12, .medium))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: TypeTable.headerHeight, alignment: alignment)
        .gridLine(.trailing)
    }

    @ViewBuilder private func cell(_ row: TypeRow, _ property: SchemaProperty) -> some View {
        let value = row.values[property.key]
        let items = value?.items.filter { !$0.isEmpty } ?? []
        if property.type == "checkbox" {
            let on = TypeLens.cell(row, property).checked
            KoreIcon(name: on ? "CheckCircle" : "Circle", size: 16)
                .foregroundStyle(Color(token: on ? Tokens.accent : Tokens.textMuted))
        } else if ["select", "status", "multiselect"].contains(property.type), !items.isEmpty {
            HStack(spacing: Tokens.space1) {
                ForEach(Array(items.prefix(2).enumerated()), id: \.offset) { _, item in
                    OptionBadge(option: item, colors: property.colors).fixedSize()
                }
            }
        } else {
            Text(TypeTable.text(value, property.type))
                .font(.inter(13))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineLimit(1)
        }
    }

    @ViewBuilder private func board(_ rows: [TypeRow], properties: [SchemaProperty], shown: [SchemaProperty]) -> some View {
        let choices = TypeBoardLayout.groupable(properties)
        if let property = choices.first(where: { $0.key == fence.group }) ?? choices.first {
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
                                Text(lane.label).font(.inter(14, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                Text("\(lane.rows.count)").font(.inter(13)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            .padding(.horizontal, Tokens.space1)
                            .frame(minHeight: 28)
                            ForEach(lane.rows.prefix(Self.laneCards)) { row in
                                card(row, fields: shown.filter { $0.key != property.key })
                            }
                            if lane.rows.count > Self.laneCards {
                                Text("+\(lane.rows.count - Self.laneCards) more")
                                    .font(.inter(13))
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

    private func card(_ row: TypeRow, fields: [SchemaProperty]) -> some View {
        let filled = fields.filter { !TypeLens.cell(row, $0).text.isEmpty }.prefix(2)
        return Button { openRow(row.note) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(row.note.displayTitle)
                    .font(.inter(14, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                ForEach(Array(filled), id: \.key) { cell(row, $0) }
            }
            .padding(Tokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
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
                                    .font(.inter(13, .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Color(token: item.day == today ? Tokens.accentSoftText : Tokens.textMuted))
                                    .frame(width: 92, alignment: .leading)
                                Text(item.row.note.displayTitle)
                                    .font(.inter(14, .medium))
                                    .foregroundStyle(Color(token: Tokens.text))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityLabel(item.row.note.displayTitle)
                    }
                }
            }
        } else {
            message("A calendar needs a date field.")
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

    private func grid(_ rows: [TypeRow], shown: [SchemaProperty]) -> some View {
        let limit = all ? rows.count : Self.preview
        return VStack(alignment: .leading, spacing: 0) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Tokens.space2), GridItem(.flexible(), spacing: Tokens.space2)], spacing: Tokens.space2) {
                ForEach(rows.prefix(limit)) { row in card(row, fields: shown) }
            }
            if limit < rows.count { showAll(rows.count) }
        }
    }
}
