import SwiftUI

/// A type page's board, calendar, timeline and grid (Tauri's
/// mobile-board.tsx, mobile-calendar.tsx, mobile-timeline.tsx,
/// mobile-gallery.tsx). This view reads the notes' fields once and hands
/// each layout the rows, a way to change one field, and a way to add a note.
struct TypeArranged: View {
    let type: NoteType
    let layout: SavedView.Layout
    var query = ""
    var sort: NoteListScreen.Sort = .titleAsc
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.writeFailed) private var writeFailed
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    @State private var loaded = false

    var body: some View {
        let notes = sort.ordered(store.notes(ofType: type.key))
        let rows = TypeLens.search(notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }, query, properties: type.properties)
        Group {
            switch layout {
            case .board:
                TypeBoard(type: type, rows: rows, loaded: loaded, open: open, write: write, create: create)
            case .calendar:
                if let property = TypeCalendarLayout.dateProperty(type.properties) {
                    TypeCalendar(type: type, rows: rows, property: property, open: open, create: create)
                }
            case .timeline:
                if let fields = TypeTimelineLayout.fields(type.properties) {
                    TypeTimeline(type: type, rows: rows, fields: fields, open: open)
                }
            case .grid, .table:
                TypeGallery(type: type, rows: rows, searching: !TypeSearch.words(query).isEmpty, open: open)
            }
        }
        .task(id: notes.map(\.path) + [String(store.revision)]) {
            let vault = store.vault, paths = notes.map(\.path)
            values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value
            loaded = true
        }
    }

    /// Sets one field: shown at once, put back with a note if the write fails.
    private func write(_ note: NoteSummary, _ key: String, _ value: FrontmatterValue?) {
        let vault = store.vault
        guard let text = try? vault.read(note.path) else { return }
        let next = NoteText.settingProperty(text, key: key, value: value)
        guard next != text else { return }
        let before = values[note.path]
        values[note.path] = TypeTable.values(of: next)
        do {
            _ = try vault.save(next, to: note.path, base: text)
            store.noteChangedOnDisk(note.path)
            Haptics.impact(.light)
        } catch {
            values[note.path] = before
            writeFailed("Couldn't move \(note.displayTitle). It is back where it was.")
            Haptics.notify(.error)
        }
    }

    /// A new note of the type with `fields` set, opened to write in.
    private func create(_ fields: [String: FrontmatterValue]) {
        Haptics.impact(.light)
        if let note = store.newNote(of: type, values: fields) {
            open(note)
        } else {
            writeFailed("Couldn't create the note.")
        }
    }
}

// MARK: Chips

/// Up to four of a card's fields, in the type's order (Tauri's
/// CardPropertyChips): a ticked checkbox shows its name with a check, a
/// select its option's colour, a date as "Dec 20", the rest on a quiet wash.
struct CardChips: View {
    let row: TypeRow
    let properties: [SchemaProperty]

    private struct Chip: Identifiable {
        let id: String
        let text: String
        let checked: Bool
        let color: OptionColor?
    }

    static let shortDay: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMM d")
        return f
    }()

    private var chips: [Chip] {
        var chips: [Chip] = []
        for property in properties where chips.count < 4 {
            let cell = TypeLens.cell(row, property)
            if cell.mismatch { continue }
            if property.type == "checkbox" {
                if cell.checked { chips.append(Chip(id: property.key, text: property.name, checked: true, color: nil)) }
                continue
            }
            guard !cell.text.isEmpty else { continue }
            var text = cell.text
            if property.type == "date", TypeCalendarLayout.isCalendarDate(text), let day = TypeLens.dayFormat.date(from: text) {
                text = Self.shortDay.string(from: day)
            }
            let colored = property.type == "select" || property.type == "status"
            chips.append(Chip(id: property.key, text: text, checked: false, color: colored ? OptionColor.of(cell.text, colors: property.colors) : nil))
        }
        return chips
    }

    var body: some View {
        let chips = chips
        if !chips.isEmpty {
            FlowLayout(spacing: Tokens.space1) {
                ForEach(chips) { chip in
                    HStack(spacing: 2) {
                        if chip.checked { KoreIcon(name: "Check", size: 12) }
                        Text(chip.text).lineLimit(1)
                    }
                    .font(.inter(11, .medium))
                    .foregroundStyle(Color(token: chip.color.map(Tokens.optionInk) ?? Tokens.textSecondary))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(token: chip.color.map(Tokens.optionWash) ?? Tokens.surfaceHover)))
                }
            }
        }
    }
}

/// A card's title row as the board and the calendar draw it.
private struct CardTitle: View {
    let title: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
            KoreIcon(name: "Note", size: 15)
                .foregroundStyle(Color(token: Tokens.textMuted))
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            Text(title)
                .font(.inter(15, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .multilineTextAlignment(.leading)
                .lineLimit(3)
        }
    }
}

/// The pill a lane or a group is headed by: its option's colour and dot,
/// or the neutral wash.
struct GroupPill: View {
    let label: String
    let color: OptionColor?
    var body: some View {
        HStack(spacing: 6) {
            if let color {
                Circle().fill(Color(token: Tokens.optionDot(color))).frame(width: 8, height: 8)
            }
            Text(label).lineLimit(1)
        }
        .font(.inter(13, .medium))
        .foregroundStyle(Color(token: color.map(Tokens.optionInk) ?? Tokens.textSecondary))
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .background(Capsule().fill(Color(token: color.map(Tokens.optionWash) ?? Tokens.surfaceActive)))
    }
}

// MARK: Board

/// Lanes side by side, one per value of a field, snapping into place with
/// the next one peeking. A card opens its note; its chevron moves it to
/// another lane; + adds a note already in the lane. With more than one
/// field to lane by, a pill above picks it.
struct TypeBoard: View {
    let type: NoteType
    let rows: [TypeRow]
    let loaded: Bool
    let open: (NoteSummary) -> Void
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    let create: ([String: FrontmatterValue]) -> Void
    @Environment(VaultStore.self) private var store
    @AppStorage private var group: String

    init(type: NoteType, rows: [TypeRow], loaded: Bool, open: @escaping (NoteSummary) -> Void,
         write: @escaping (NoteSummary, String, FrontmatterValue?) -> Void, create: @escaping ([String: FrontmatterValue]) -> Void) {
        self.type = type
        self.rows = rows
        self.loaded = loaded
        self.open = open
        self.write = write
        self.create = create
        _group = AppStorage(wrappedValue: "", "kore.type.group.\(type.key)")
    }

    var body: some View {
        let choices = TypeBoardLayout.groupable(type.properties)
        if let property = choices.first(where: { $0.key == group }) ?? choices.first {
            let lanes = TypeBoardLayout.lanes(rows, by: property)
            let chips = type.properties.filter { $0.key != property.key }
            let openTasks = Dictionary(grouping: (store.tasks ?? []).filter { !$0.checked }, by: \.notePath).mapValues(\.count)
            VStack(alignment: .leading, spacing: 10) {
                if choices.count > 1 {
                    Menu {
                        Section("Group by") {
                            ForEach(choices, id: \.key) { choice in
                                Button {
                                    Haptics.selection()
                                    group = choice.key
                                } label: {
                                    if choice.key == property.key { Label(choice.name, image: "Check") } else { Text(choice.name) }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(property.name).font(.inter(13, .medium)).foregroundStyle(Color(token: Tokens.textSecondary))
                            KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.horizontal, Tokens.space3)
                        .frame(height: 32)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                    }
                    .accessibilityLabel("Group by: \(property.name)")
                    .padding(.horizontal, Tokens.screenMargin)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Tokens.space3) {
                        ForEach(lanes) { lane in
                            laneView(lane, lanes: lanes, property: property, chips: chips, openTasks: openTasks)
                                .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.78, 328) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .contentMargins(.horizontal, Tokens.screenMargin, for: .scrollContent)
                .accessibilityLabel("\(property.name) lanes")
            }
            .padding(.top, Tokens.space1)
            .padding(.bottom, Tokens.space6)
        }
    }

    private func laneView(_ lane: BoardLane, lanes: [BoardLane], property: SchemaProperty, chips: [SchemaProperty], openTasks: [String: Int]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            HStack(spacing: Tokens.space2) {
                GroupPill(label: lane.label, color: lane.color)
                Text("\(lane.rows.count)")
                    .font(.inter(13))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textMuted))
                Spacer(minLength: 0)
                Button { create(TypeBoardLayout.starting(lane, property: property)) } label: {
                    KoreIcon(name: "Plus", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: 32, height: 32)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Add in \(lane.label)")
            }
            .padding(.leading, Tokens.space1)
            .padding(.trailing, -10)
            .frame(height: 36)
            if lane.rows.isEmpty && loaded {
                Text("Nothing in \(lane.label)")
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Tokens.space4)
            }
            ForEach(lane.rows) { row in
                card(row, lane: lane, lanes: lanes, property: property, chips: chips, openTasks: openTasks[row.id] ?? 0)
            }
            Button { create(TypeBoardLayout.starting(lane, property: property)) } label: {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Plus", size: 16)
                    Text("New in \(lane.label)").lineLimit(1)
                }
                .font(.inter(14, .medium))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.horizontal, Tokens.space3)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface).opacity(0.5)))
                .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
            }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("board-new-\(lane.label)")
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .padding(.top, Tokens.space1)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceHover).opacity(0.75)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(lane.label)
    }

    private func card(_ row: TypeRow, lane: BoardLane, lanes: [BoardLane], property: SchemaProperty, chips: [SchemaProperty], openTasks: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: Tokens.space1) {
                Button { open(row.note) } label: {
                    CardTitle(title: row.note.displayTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if openTasks > 0 {
                    Text("\(openTasks)")
                        .font(.inter(11, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        .accessibilityLabel("\(openTasks) open \(openTasks == 1 ? "task" : "tasks")")
                        .padding(.top, 2)
                }
                Menu {
                    Section("Move to") {
                        ForEach(lanes) { target in
                            Button {
                                if let value = TypeBoardLayout.move(row, from: lane, to: target, property: property) {
                                    write(row.note, property.key, value)
                                }
                            } label: {
                                if target.label == lane.label {
                                    Label("\(target.label)  \(target.rows.count)", image: "Check")
                                } else {
                                    Text("\(target.label)  \(target.rows.count)")
                                }
                            }
                        }
                    }
                } label: {
                    KoreIcon(name: "ChevronDown", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle().inset(by: -6))
                }
                .padding(.top, -6)
                .padding(.trailing, -6)
                .accessibilityLabel("Move \(row.note.displayTitle)")
                .accessibilityHint("Move from \(lane.label)")
            }
            CardChips(row: row, properties: chips)
        }
        .padding(Tokens.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
        .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        .onTapGesture { open(row.note) }
    }
}

// MARK: Calendar

/// A month of days, each with a dot per note on it (up to three); the day
/// picked lists its notes under the grid and can add one dated that day.
struct TypeCalendar: View {
    let type: NoteType
    let rows: [TypeRow]
    let property: SchemaProperty
    let open: (NoteSummary) -> Void
    let create: ([String: FrontmatterValue]) -> Void
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var selected = Calendar.current.startOfDay(for: .now)

    private let calendar = Calendar.current
    private static let monthTitle: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return f
    }()
    private static let dayTitle: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEE MMMM d")
        return f
    }()
    private static let dayLabel: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEE MMMM d")
        return f
    }()

    var body: some View {
        let placed = TypeCalendarLayout.byDay(rows, property)
        let today = calendar.startOfDay(for: .now)
        let showToday = !calendar.isDate(month, equalTo: today, toGranularity: .month) || selected != today
        let picked = placed.days[TypeLens.dayFormat.string(from: selected)] ?? []
        VStack(alignment: .leading, spacing: Tokens.space3) {
            HStack(spacing: Tokens.space1) {
                Text(Self.monthTitle.string(from: month))
                    .font(.inter(17, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if showToday {
                    Button {
                        Haptics.selection()
                        month = calendar.dateInterval(of: .month, for: today)!.start
                        selected = today
                    } label: {
                        Text("Today")
                            .font(.inter(13, .medium))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .padding(.horizontal, Tokens.space3)
                            .frame(height: 32)
                            .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                }
                monthButton("ChevronLeft", "Previous month", by: -1)
                monthButton("ChevronRight", "Next month", by: 1)
            }
            VStack(spacing: Tokens.space1) {
                HStack(spacing: 0) {
                    ForEach(weekdays, id: \.self) { symbol in
                        Text(symbol)
                            .font(.inter(11, .medium))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                    ForEach(TypeCalendarLayout.grid(month: month, calendar: calendar), id: \.self) { day in
                        dayCell(day, notes: placed.days[TypeLens.dayFormat.string(from: day)]?.count ?? 0, today: today)
                    }
                }
            }
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(spacing: Tokens.space2) {
                    Text(Self.dayTitle.string(from: selected))
                        .font(.inter(15, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                    if !picked.isEmpty {
                        Text("\(picked.count)").font(.inter(13)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Tokens.space2)
                ForEach(picked) { row in
                    Button { open(row.note) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            CardTitle(title: row.note.displayTitle)
                            CardChips(row: row, properties: type.properties)
                        }
                        .padding(Tokens.space3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
                        .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
                    }
                    .buttonStyle(RowPressStyle())
                }
                Button { create([property.key: .string(TypeLens.dayFormat.string(from: selected))]) } label: {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: "Plus", size: 16)
                        Text(picked.isEmpty ? "New on \(CardChips.shortDay.string(from: selected))" : "New")
                    }
                    .font(.inter(14, .medium))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.horizontal, Tokens.space3)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("calendar-new")
            }
            if placed.undated > 0 {
                Text(TypeCalendarLayout.undatedLine(placed.undated, field: property.name))
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.top, Tokens.space2)
            }
        }
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.top, Tokens.space1)
        .padding(.bottom, Tokens.space6)
    }

    private var weekdays: [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        return (0..<7).map { String(symbols[($0 + calendar.firstWeekday - 1) % 7].prefix(2)).uppercased() }
    }

    private func monthButton(_ icon: String, _ label: String, by step: Int) -> some View {
        Button {
            Haptics.selection()
            month = calendar.date(byAdding: .month, value: step, to: month) ?? month
        } label: {
            KoreIcon(name: icon, size: 18)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }

    private func dayCell(_ day: Date, notes: Int, today: Date) -> some View {
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isSelected = day == selected
        let isToday = day == today
        return Button {
            Haptics.selection()
            selected = day
            if !inMonth { month = calendar.dateInterval(of: .month, for: day)!.start }
        } label: {
            VStack(spacing: 3) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.inter(15, isSelected || isToday ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: isSelected ? Tokens.textOnAccent : isToday ? Tokens.accent : Tokens.text))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color(token: Tokens.accentFill)).opacity(isSelected ? 1 : 0))
                HStack(spacing: 3) {
                    ForEach(0..<min(notes, 3), id: \.self) { _ in
                        Circle().fill(Color(token: Tokens.accent)).frame(width: 4, height: 4)
                    }
                }
                .frame(height: 4)
            }
            .opacity(inMonth ? 1 : 0.5)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.dayLabel.string(from: day) + (notes > 0 ? ", \(notes) \(notes == 1 ? "note" : "notes")" : ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: Timeline

/// Each dated note as a bar from its start to its end across the days, at
/// a week, month or quarter zoom; Today brings today back a quarter in.
/// A bar off screen leaves a chip at that edge that scrolls back to it.
struct TypeTimeline: View {
    let type: NoteType
    let rows: [TypeRow]
    let fields: TypeTimelineLayout.Fields
    let open: (NoteSummary) -> Void
    @AppStorage private var zoom: SavedView.Zoom
    @State private var position = ScrollPosition(edge: .leading)
    @State private var offsetX: CGFloat = 0
    @State private var viewport: CGFloat = 0

    private let calendar = Calendar.current
    static let rowHeight: CGFloat = 44
    static let headerHeight: CGFloat = 48
    static let barHeight: CGFloat = 32

    init(type: NoteType, rows: [TypeRow], fields: TypeTimelineLayout.Fields, open: @escaping (NoteSummary) -> Void) {
        self.type = type
        self.rows = rows
        self.fields = fields
        self.open = open
        _zoom = AppStorage(wrappedValue: .month, "kore.type.zoom.\(type.key)")
    }

    private static let monthTitle: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return f
    }()
    private static let narrowWeekday: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEEE"
        return f
    }()
    private static let longDay: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        return f
    }()

    var body: some View {
        let bars = rows.compactMap { row in TypeTimelineLayout.span(row, fields).map { (row, $0) } }
        let today = calendar.startOfDay(for: .now)
        let window = TypeTimelineLayout.window(bars.map(\.1), zoom: zoom, today: today, calendar: calendar)
        let dayWidth = CGFloat(zoom.dayWidth)
        let undated = rows.count - bars.count
        let todayX = (CGFloat(days(window.start, today)) + 0.5) * dayWidth
        VStack(alignment: .leading, spacing: Tokens.space3) {
            HStack(spacing: Tokens.space2) {
                zoomPicker
                Spacer(minLength: 0)
                Button {
                    Haptics.selection()
                    withAnimation(.snappy) { position.scrollTo(x: max(0, todayX - viewport / 4)) }
                } label: {
                    Text("Today")
                        .font(.inter(13, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, Tokens.space3)
                        .frame(height: 32)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
            }
            .padding(.horizontal, Tokens.screenMargin)
            if bars.isEmpty {
                Text(TypeTimelineLayout.emptyLine(field: fields.start.name))
                    .font(.inter(14))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.horizontal, Tokens.screenMargin)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        header(window, dayWidth: dayWidth)
                        Rectangle()
                            .fill(Color(token: Tokens.accent))
                            .frame(width: 1.5, height: Self.headerHeight + CGFloat(bars.count) * Self.rowHeight)
                            .offset(x: todayX)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(bars, id: \.0.id) { row, span in
                                bar(row, span, x: CGFloat(days(window.start, span.first)) * dayWidth, dayWidth: dayWidth)
                            }
                        }
                        .padding(.top, Self.headerHeight)
                    }
                    .frame(width: CGFloat(window.days) * dayWidth, alignment: .topLeading)
                }
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in offsetX = x }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewport = $0 }
                .overlay(alignment: .topLeading) {
                    edgeChips(bars, window: window, dayWidth: dayWidth)
                }
                .onAppear { position.scrollTo(x: max(0, todayX - viewport / 4)) }
                .onChange(of: viewport) { old, _ in if old == 0 { position.scrollTo(x: max(0, todayX - viewport / 4)) } }
                .onChange(of: zoom) { position.scrollTo(x: max(0, todayX - viewport / 4)) }
            }
            if undated > 0 && !bars.isEmpty || undated > 0 && bars.isEmpty {
                Text(TypeCalendarLayout.undatedLine(undated, field: fields.start.name))
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.horizontal, Tokens.screenMargin)
            }
        }
        .padding(.top, Tokens.space1)
        .padding(.bottom, Tokens.space6)
    }

    private func days(_ from: Date, _ to: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }

    private var zoomPicker: some View {
        HStack(spacing: 2) {
            ForEach(SavedView.Zoom.allCases, id: \.self) { option in
                Button {
                    Haptics.selection()
                    zoom = option
                } label: {
                    Text(option.label)
                        .font(.inter(13, .medium))
                        .foregroundStyle(Color(token: option == zoom ? Tokens.text : Tokens.textMuted))
                        .padding(.horizontal, Tokens.space3)
                        .frame(height: 32)
                        .background(Capsule().fill(Color(token: Tokens.surface)).opacity(option == zoom ? 1 : 0))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == zoom ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline zoom")
    }

    /// Month bands over the day (week zoom) or week-start ticks.
    private func header(_ window: (start: Date, days: Int), dayWidth: CGFloat) -> some View {
        let dates = (0..<window.days).map { calendar.date(byAdding: .day, value: $0, to: window.start)! }
        let months = Dictionary(grouping: dates.indices, by: { calendar.dateInterval(of: .month, for: dates[$0])!.start })
            .map { (start: $0.key, first: $0.value.min()!, count: $0.value.count) }
            .sorted { $0.first < $1.first }
        return ZStack(alignment: .topLeading) {
            ForEach(months, id: \.start) { month in
                // The label rides along the band while the band is on screen.
                let start = CGFloat(month.first) * dayWidth
                let width = CGFloat(month.count) * dayWidth
                let shift = min(max(0, offsetX - start), max(0, width - 120))
                Text(Self.monthTitle.string(from: month.start))
                    .font(.inter(12, .semibold))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1)
                    .padding(.leading, 6 + shift)
                    .frame(width: width, alignment: .leading)
                    .clipped()
                    .offset(x: start)
            }
            ForEach(dates.indices.filter { zoom == .week || calendar.component(.weekday, from: dates[$0]) == calendar.firstWeekday }, id: \.self) { i in
                let weekend = calendar.isDateInWeekend(dates[i])
                VStack(spacing: 0) {
                    Text(zoom == .week ? Self.narrowWeekday.string(from: dates[i]) : "")
                        .font(.inter(10))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                    Text("\(calendar.component(.day, from: dates[i]))")
                        .font(.inter(11, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color(token: weekend ? Tokens.textMuted : Tokens.textSecondary))
                }
                .frame(width: zoom == .week ? dayWidth : 28, alignment: zoom == .week ? .center : .leading)
                .offset(x: CGFloat(i) * dayWidth + (zoom == .week ? 0 : 2), y: 18)
            }
        }
        .frame(height: Self.headerHeight, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private func bar(_ row: TypeRow, _ span: TypeTimelineLayout.Span, x: CGFloat, dayWidth: CGFloat) -> some View {
        let width = max(CGFloat(span.days) * dayWidth, 14)
        let title = row.note.displayTitle
        let inside = width >= CGFloat(title.count) * 7.4 + 24
        return HStack(spacing: Tokens.space2) {
            Button { open(row.note) } label: {
                Text(inside ? title : "")
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: Tokens.accentSoftText))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(width: width, height: Self.barHeight, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.accentSoft)))
                    .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous))
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("\(title), \(span.startText) to \(span.endText)")
            if !inside {
                Text(title)
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1)
                    .fixedSize()
                    .onTapGesture { open(row.note) }
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, x)
        .frame(height: Self.rowHeight, alignment: .leading)
    }

    /// A chip at the edge a bar has scrolled past, that brings it back.
    private func edgeChips(_ bars: [(TypeRow, TypeTimelineLayout.Span)], window: (start: Date, days: Int), dayWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(bars, id: \.0.id) { row, span in
                let x = CGFloat(days(window.start, span.first)) * dayWidth
                let width = max(CGFloat(span.days) * dayWidth, 14)
                let title = CGFloat(row.note.displayTitle.count) * 7.4
                // A title beside a short bar still shows the bar's place.
                let end = x + width + (width >= title + 24 ? 0 : title + Tokens.space2)
                let back = { withAnimation(.snappy) { position.scrollTo(x: max(0, x - viewport / 4)) } }
                HStack {
                    if end < offsetX + 4 {
                        chip(row.note.displayTitle, icon: "ChevronLeft", go: back)
                    }
                    Spacer(minLength: 0)
                    if x > offsetX + viewport - 4 {
                        chip(row.note.displayTitle, icon: "ChevronRight", trailing: true, go: back)
                    }
                }
                .padding(.horizontal, Tokens.space2)
                .frame(height: Self.rowHeight)
            }
        }
        .padding(.top, Self.headerHeight)
    }

    private func chip(_ title: String, icon: String, trailing: Bool = false, go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 4) {
                if !trailing { KoreIcon(name: icon, size: 12) }
                Text(title).lineLimit(1).frame(maxWidth: 120).fixedSize()
                if trailing { KoreIcon(name: icon, size: 12) }
            }
            .font(.inter(12, .medium))
            .foregroundStyle(Color(token: Tokens.accentSoftText))
            .padding(.horizontal, Tokens.space2)
            .frame(height: 26)
            .background(Capsule().fill(Color(token: Tokens.accentSoft)))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Scroll to \(title)")
    }
}

// MARK: Grid

/// Two columns of cards as tall as they are: the note's first picture, its
/// title and up to four fields; a note without a picture is a short card.
struct TypeGallery: View {
    let type: NoteType
    let rows: [TypeRow]
    let searching: Bool
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        if rows.isEmpty {
            EmptyState(title: searching ? "No matches" : "No \(type.name) notes yet", icon: searching ? "Search" : (type.symbol ?? "Sym-widget"))
                .padding(.top, 40)
                .frame(maxWidth: .infinity)
        } else {
            HStack(alignment: .top, spacing: Tokens.space3) {
                ForEach(0..<2, id: \.self) { column in
                    LazyVStack(spacing: Tokens.space3) {
                        ForEach(Array(rows.enumerated()).filter { $0.offset % 2 == column }.map(\.element)) { row in
                            Button { open(row.note) } label: { card(row) }
                                .buttonStyle(PressScaleStyle())
                                .accessibilityLabel(row.note.displayTitle)
                        }
                    }
                }
            }
            .padding(.horizontal, Tokens.screenMargin)
            .padding(.top, Tokens.space1)
            .padding(.bottom, Tokens.space6)
        }
    }

    private func card(_ row: TypeRow) -> some View {
        let preview = CardPreviews.shared.preview(row.note, vault: store.vault)
        return VStack(alignment: .leading, spacing: 0) {
            if let source = preview.picture, let image = CardPreviews.shared.picture(source, vault: store.vault, width: 200) {
                let ratio = image.size.width / max(image.size.height, 1)
                Color.clear
                    .frame(maxWidth: .infinity)
                    .aspectRatio(ratio, contentMode: .fit)
                    .frame(minHeight: 96, maxHeight: 288)
                    .overlay(Image(uiImage: image).resizable().scaledToFill())
                    .clipped()
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(row.note.displayTitle)
                    .font(.inter(14, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                CardChips(row: row, properties: type.properties)
            }
            .padding(Tokens.space3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(token: Tokens.surface))
        .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
    }
}
