import AppKit
import SwiftUI

/// Craft's ‹ period › pill (period-pill.tsx): the chevrons step to the next
/// period, the label jumps back to the current one (quiet when already there).
/// The label keeps its width from one period to the next, so a second click
/// on a chevron lands on the chevron.
struct PeriodPill: View {
    let label: String
    let labelHelp: String
    var labelDisabled = false
    let onLabel: () -> Void
    let previousHelp: String
    let nextHelp: String
    let onPrevious: () -> Void
    let onNext: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            chevron("ChevronLeft", previousHelp, onPrevious)
            Button(action: onLabel) {
                // The day in a filled pill, the chevrons plain (mock "Daily").
                Text(label)
                    .font(MacTokens.control)
                    .foregroundStyle(labelDisabled ? MacTokens.textSecondary : MacTokens.text)
                    .padding(.horizontal, MacTokens.space3)
                    .frame(minWidth: 92)
                    .frame(height: MacTokens.rowSingle)
                    .background(Capsule().fill(MacTokens.surfaceHover))
            }
            .buttonStyle(.korePlain)
            .disabled(labelDisabled)
            .help(labelDisabled ? "" : labelHelp)
            chevron("ChevronRight", nextHelp, onNext)
        }
    }

    private func chevron(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 14)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .iconHelp(help)
    }
}

/// A page's own controls on its top line, left of the pane's split and •••:
/// the day's, the week's and the month's pill all stand in this one place.
struct CornerLine<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        content
            .frame(height: MacTokens.titleBar)
            .padding(.trailing, visibility.split ? MacTokens.space5 : PaneCorner.room)
    }
}

/// ‹ This week › over a weekly note, where the day keeps its own pill.
struct WeekPill: View {
    let week: IsoWeek
    @Environment(MacSession.self) private var session

    var body: some View {
        let thisWeek = IsoWeek(date: .now)
        CornerLine {
            PeriodPill(label: "This week", labelHelp: "Jump to this week", labelDisabled: thisWeek == week,
                       onLabel: { session.go(.note(thisWeek.path)) },
                       previousHelp: "Previous week", nextHelp: "Next week",
                       onPrevious: { session.go(.note(week.adding(weeks: -1).path)) },
                       onNext: { session.go(.note(week.adding(weeks: 1).path)) })
        }
    }
}

/// The subject of a weekly note (week-header.tsx): `Week 47` over its dates,
/// then the week's seven days as the iPhone's strip (a dot marks a day with
/// a note, today is the filled circle). The days are drawn from the week,
/// never written into the file.
struct MacWeekHeader: View {
    let week: IsoWeek

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space6) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text(week.title)
                    .font(MacTokens.title)
                    .kerning(-0.02 * MacTokens.textSubject)
                    .foregroundStyle(MacTokens.text)
                Text(week.range).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
            }
            HStack(spacing: MacTokens.space1) {
                ForEach(week.days, id: \.self) { WeekDay(day: $0) }
            }
            // The first and last day's hover reaches past the text's edges,
            // as a list row's does.
            .padding(.horizontal, -MacTokens.space2)
        }
        .padding(.top, MacTokens.space2)
        .padding(.bottom, MacTokens.space4)
    }
}

/// One day of the week's strip: a click opens it.
private struct WeekDay: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        let hasNote = store.exists(store.daily.path(for: day))
        Button { session.go(isToday ? .today : .day(day)) } label: {
            VStack(spacing: MacTokens.space1) {
                Text(day.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "en_US"))))
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textSecondary)
                Text("\(Calendar.current.component(.day, from: day))")
                    .font(MacTokens.font(MacTokens.textBase, isToday ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(isToday ? MacTokens.textOnAccent : MacTokens.text)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isToday ? MacTokens.accentFill : .clear))
                Circle().fill(hasNote ? MacTokens.textMuted : .clear).frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityIdentifier(isToday ? "week.today" : "week.day")
        .help(day.formatted(.dateTime.weekday(.wide).month(.wide).day()) + (hasNote ? ", has daily note" : ""))
    }
}

/// Daily zoomed out to its month (month-zoom.tsx): each day a tile with what
/// it holds, from the files: the daily note's first lines, tasks done there,
/// open tasks due that day, notes made that day. Click a tile (or pinch open
/// over it) to read that day; Esc or pinch open elsewhere goes back.
/// The month over the day page, on its own so that zooming out never makes
/// the page (and its editor) draw again: only this view reads `showsMonth`.
struct MonthOverlay: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility

    var body: some View {
        let presented = visibility.front && session.showsMonth
        ZStack {
            if presented {
                MonthZoom(origin: day, store: store) { session.showsMonth = false }
                    .compositingGroup()
                    // Tauri's kore-month-zoom-in: the month grows out of the day, 1.12 to 1.
                    .transition(.scale(scale: 1.12).combined(with: .opacity))
            }
        }
        .animation(MacTokens.smooth, value: presented)
    }
}

struct MonthZoom: View {
    let origin: Date
    let close: () -> Void
    @Environment(MacSession.self) private var session
    let store: VaultStore
    @State private var month: Date
    @State private var digests: [Date: DayDigest]
    @State private var hover = MonthHover()
    private static let cache = MonthDigestCache()

    init(origin: Date, store: VaultStore, close: @escaping () -> Void) {
        self.origin = origin
        self.store = store
        self.close = close
        let month = Calendar.current.dateInterval(of: .month, for: origin)?.start ?? origin
        _month = State(initialValue: month)
        _digests = State(initialValue: Self.cache.cached(month, in: store) ?? [:])
    }

    var body: some View {
        let calendar = DateDisplay.calendar
        let weeks = MonthGrid.weeks(of: month, calendar: calendar)
        let inMonth = digests.values.filter { calendar.isDate($0.date, equalTo: month, toGranularity: .month) }
        let thisMonth = calendar.isDate(month, equalTo: .now, toGranularity: .month)
        VStack(alignment: .leading, spacing: 0) {
            CornerLine {
                HStack(spacing: MacTokens.space3) {
                    Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en_US"))))
                        .font(MacTokens.title)
                        .kerning(-0.02 * MacTokens.textSubject)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(MacTokens.text)
                    Spacer(minLength: 0)
                    PeriodPill(label: thisMonth ? "This month" : month.formatted(.dateTime.month(.abbreviated).locale(Locale(identifier: "en_US"))),
                               labelHelp: "Jump to this month", labelDisabled: thisMonth,
                               onLabel: { month = calendar.dateInterval(of: .month, for: .now)?.start ?? month; digests = Self.cache.cached(month, in: store) ?? [:] },
                               previousHelp: "Previous month", nextHelp: "Next month",
                               onPrevious: { step(-1) }, onNext: { step(1) })
                        .layoutPriority(1)
                }
            }
            .padding(.leading, MacTokens.pageGutter)
            .padding(.bottom, MacTokens.space3)
            grid(weeks)
                .padding(.horizontal, MacTokens.pageGutter)
            HStack(spacing: MacTokens.space6) {
                Text(inMonth.monthSentence).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                // The hint only where it fits on one line; never a ragged column.
                ViewThatFits(in: .horizontal) {
                    Text("Click or pinch open a day to read it, Esc to go back").fixedSize()
                    Text("Esc to go back").fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            .font(MacTokens.meta)
            .monospacedDigit()
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.top, MacTokens.space4)
            .padding(.horizontal, MacTokens.pageGutter)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, MacTokens.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(MacTokens.surface)
        .background(Pinch { opened in if opened { close() } })
        .onExitCommand(perform: close)
        .task(id: month) { await load() }
    }

    private func grid(_ weeks: [[Date]]) -> some View {
        VStack(spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                ForEach(weekdays, id: \.self) { weekday in
                    Text(weekday).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, MacTokens.space2)
                }
            }
            // Every day gets an equal share. Give SwiftUI the exact sizes
            // up front so it needn't measure every preview to lay out a row.
            GeometryReader { proxy in
                let grid = MonthTileGrid(size: proxy.size, rows: weeks.count)
                let days = weeks.flatMap { $0 }
                VStack(spacing: MacTokens.space2) {
                    ForEach(weeks, id: \.first) { week in
                        HStack(spacing: MacTokens.space2) {
                            ForEach(week, id: \.self) { day in
                                tile(day, roomy: grid.tile.width >= DayTile.roomyWidth, previewLines: weeks.count > 5 ? 1 : 2)
                                    .frame(width: grid.tile.width, height: grid.tile.height)
                            }
                        }
                    }
                }
                // One AppKit tracking area for the month, not one per date.
                .onPointerMove { point in
                    let index = point.flatMap { grid.index(at: $0) }
                    let day = index.flatMap { days.indices.contains($0) ? days[$0] : nil }
                    if hover.day != day { hover.day = day }
                }
            }
            .frame(minHeight: MonthTileGrid.minimumHeight(rows: weeks.count))
            // A block carried from the note beside: each day takes it.
            .overlay { if MacDayDrop.shared.active { DayCatcher(weeks: weeks) } }
        }
    }

    private var weekdays: [String] {
        let calendar = DateDisplay.calendar
        let symbols = calendar.shortStandaloneWeekdaySymbols
        return (0..<7).map { symbols[($0 + calendar.firstWeekday - 1) % 7] }
    }

    private func step(_ delta: Int) {
        month = Calendar.current.date(byAdding: .month, value: delta, to: month) ?? month
        digests = Self.cache.cached(month, in: store) ?? [:]
    }

    private func tile(_ day: Date, roomy: Bool, previewLines: Int) -> some View {
        DayTile(day: day, digest: digests[day], roomy: roomy, previewLines: previewLines, hover: hover,
                inMonth: Calendar.current.isDate(day, equalTo: month, toGranularity: .month),
                isOrigin: Calendar.current.isDate(day, inSameDayAs: origin),
                hot: MacDayDrop.shared.hover == day && MacDayDrop.shared.takes(day)) {
            session.go(.on(day))
            close()
        }
    }

    private func load() async {
        let requested = month
        if store.tasks == nil { await store.loadTasks() }
        guard !Task.isCancelled, requested == month else { return }
        let fresh = await Self.cache.read(requested, in: store)
        guard !Task.isCancelled, requested == month else { return }
        if fresh != digests { digests = fresh }
    }
}

struct MonthTileGrid {
    let tile: CGSize
    private let size: CGSize

    init(size: CGSize, rows: Int) {
        self.size = size
        let gap = MacTokens.space2
        let count = CGFloat(max(1, rows))
        tile = CGSize(width: max(0, (size.width - 6 * gap) / 7),
                      height: max(0, (size.height - (count - 1) * gap) / count))
    }

    func index(at point: CGPoint) -> Int? {
        guard CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let strideX = tile.width + MacTokens.space2, strideY = tile.height + MacTokens.space2
        let column = Int(point.x / strideX), row = Int(point.y / strideY)
        guard point.x - CGFloat(column) * strideX < tile.width,
              point.y - CGFloat(row) * strideY < tile.height else { return nil }
        return row * 7 + column
    }

    static func minimumHeight(rows: Int) -> CGFloat {
        CGFloat(rows) * 52 + CGFloat(max(0, rows - 1)) * MacTokens.space2
    }
}

/// A month reads the frontmatter of the entire vault for its "notes made"
/// counts. Rapid pinches share one read, including while it is still running.
@MainActor
final class MonthDigestCache {
    private struct Version: Equatable {
        let revision: Int
        let notes: Int
        let tasks: Int
        let calendar: Calendar

        @MainActor init(_ store: VaultStore) {
            revision = store.revision
            notes = store.notesVersion
            tasks = store.tasksVersion
            calendar = DateDisplay.calendar
        }
    }

    private weak var owner: VaultStore?
    private var version: Version?
    private var ready: [Date: [Date: DayDigest]] = [:]
    private var pending: [Date: Task<[Date: DayDigest], Never>] = [:]

    func cached(_ month: Date, in store: VaultStore) -> [Date: DayDigest]? {
        guard owner === store, version == Version(store) else { return nil }
        return ready[month]
    }

    func read(_ month: Date, in store: VaultStore) async -> [Date: DayDigest] {
        let requested = Version(store)
        if owner !== store || version != requested {
            owner = store
            version = requested
            ready.removeAll()
            pending.removeAll()
        }
        if let result = ready[month] { return result }
        if let read = pending[month] { return await read.value }
        let vault = store.vault, layout = store.daily, tasks = store.tasks ?? [], notes = store.notes
        let read = Task.detached(priority: .userInitiated) {
            let days = MonthGrid.weeks(of: month, calendar: requested.calendar).flatMap { $0 }
            return vault.dayDigests(days, layout: layout, openTasks: tasks, notes: notes, calendar: requested.calendar)
        }
        pending[month] = read
        let result = await read.value
        if owner === store, version == requested {
            pending[month] = nil
            ready[month] = result
        }
        return result
    }
}

@Observable private final class MonthHover {
    var day: Date?
}

/// The hover changes only the background, leaving all preview text alone.
private struct DayTileSurface: View {
    let day: Date
    let hover: MonthHover
    let hot: Bool
    let hasContent: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
            .fill(tone).toneFade(hovering)
    }

    private var hovering: Bool { hover.day == day }

    /// A day with something in it stands on a tone; the pointer goes one step up.
    private var tone: Color {
        if hot { return MacTokens.accentSoft }
        return hovering ? (hasContent ? MacTokens.surfaceActive : MacTokens.surfaceHover) : hasContent ? MacTokens.surfaceHover : .clear
    }
}

private struct DayTile: View {
    /// Built once: a formatter per tile per draw was most of the grid's cost.
    private static let monthName: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.setLocalizedDateFormatFromTemplate("MMM")
        return f
    }()
    private static let longDay: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return f
    }()

    /// Today is the week strip's filled circle, the same on every calendar.
    private func dayLabel(withMonth: Bool, number: Int, isToday: Bool) -> some View {
        HStack(spacing: MacTokens.space1) {
            Text("\(number)")
                .font(MacTokens.font(MacTokens.textXs, isToday ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(isToday ? MacTokens.textOnAccent : inMonth ? MacTokens.text : MacTokens.textMuted)
                .fixedSize()
                .frame(minWidth: isToday ? 24 : nil, minHeight: 24)
                .background(Circle().fill(isToday ? MacTokens.accentFill : .clear))
                // The circle hangs a little outside, so its number stays
                // over the words like every other day's.
                .padding(.leading, isToday ? -MacTokens.space1 : 0)
            if withMonth {
                // A narrow tile drops the month name rather than wrap.
                Text(Self.monthName.string(from: day))
                    .font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                    .truncationMode(.tail)
            }
        }
        .lineLimit(1)
    }

    /// Tiles narrower than this show the day and its marks only. The preview and month name need more room.
    static let roomyWidth: CGFloat = 104

    let day: Date
    let digest: DayDigest?
    let roomy: Bool
    let previewLines: Int
    let hover: MonthHover
    let inMonth: Bool
    let isOrigin: Bool
    /// A carried block would land here.
    let hot: Bool
    let open: () -> Void

    var body: some View {
        let calendar = Calendar.current
        let isToday = calendar.isDateInToday(day)
        let number = calendar.component(.day, from: day)
        let marks = digest?.marks ?? []
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                dayLabel(withMonth: roomy && (number == 1 || !inMonth), number: number, isToday: isToday)
                if roomy, let preview = digest?.preview, !preview.isEmpty {
                    Text(preview).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(previewLines).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(-1)
                }
                Spacer(minLength: 0)
                if !marks.isEmpty {
                    HStack(spacing: roomy ? MacTokens.space2 : 6) {
                        ForEach(marks, id: \.icon) { mark in
                            HStack(spacing: MacTokens.space1) {
                                KoreIcon(name: mark.icon, size: 14)
                                // The word where it stands whole, alone on a
                                // roomy tile; else the count, never "2 o…".
                                Text(roomy && marks.count == 1 ? mark.words : "\(mark.count)").lineLimit(1)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(mark.words)
                            .help(mark.words)
                        }
                    }
                    .font(MacTokens.meta)
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.textSecondary)
                    .frame(height: 20)
                    .clipped()
                }
            }
            .padding(MacTokens.space2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .background(DayTileSurface(day: day, hover: hover, hot: hot, hasContent: digest?.isEmpty == false))
            .decoration {
                if hot {
                    RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.accent, lineWidth: 2)
                } else if isOrigin, !isToday {
                    RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.text.opacity(0.2), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .help(Self.longDay.string(from: day))
    }
}

/// A trackpad pinch anywhere in the window while this view is on screen:
/// `false` for a pinch in (fingers closing), `true` for a pinch open. A
/// local event monitor, so a pinch over the note's text view counts too.
struct Pinch: NSViewRepresentable {
    let action: (Bool) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PinchView()
        view.action = action
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { (view as? PinchView)?.action = action }

    final class PinchView: NSView {
        var action: ((Bool) -> Void)?
        private var monitor: Any?
        private var total: CGFloat = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                if event.phase == .began { self.total = 0 }
                self.total += event.magnification
                if event.phase == .ended || event.phase == .cancelled {
                    if self.total < -0.15 { self.action?(false) } else if self.total > 0.15 { self.action?(true) }
                    self.total = 0
                }
                return event
            }
        }
    }
}
