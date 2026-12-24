import AppKit
import SwiftUI

/// Craft's ‹ period › pill (period-pill.tsx): the chevrons step to the next
/// period, the label jumps back to the current one (muted when already there).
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
                .foregroundStyle(MacTokens.textMuted)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .iconHelp(help)
    }
}

/// The subject of a weekly note (week-header.tsx): `Week 47` display-sized
/// over its dates, the period pill, then the week's seven days as quiet
/// cards (a dot marks a day with a note, today is tinted). The days are drawn
/// from the week, never written into the file.
struct MacWeekHeader: View {
    let week: IsoWeek
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let thisWeek = IsoWeek(date: .now)
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                HStack(alignment: .top, spacing: MacTokens.space3) {
                    VStack(alignment: .leading, spacing: MacTokens.space1) {
                        Text(week.title)
                            .font(MacTokens.font(MacTokens.textSubject, .bold))
                            .kerning(-0.02 * MacTokens.textSubject)
                            .foregroundStyle(MacTokens.text)
                        Text(week.range).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                    }
                    Spacer(minLength: MacTokens.space3)
                    PeriodPill(label: "This week", labelHelp: "Jump to this week", labelDisabled: thisWeek == week,
                               onLabel: { session.go(.note(thisWeek.path)) },
                               previousHelp: "Previous week", nextHelp: "Next week",
                               onPrevious: { session.go(.note(week.adding(weeks: -1).path)) },
                               onNext: { session.go(.note(week.adding(weeks: 1).path)) })
                        .padding(.top, MacTokens.space1)
                }
                Rectangle().fill(MacTokens.border).frame(height: 1)
            }
            HStack(spacing: 6) {
                ForEach(week.days, id: \.self) { day in dayCard(day) }
            }
            if session.livePath == week.path, session.liveBlank {
                empty(isThisWeek: thisWeek == week)
            }
        }
        .padding(.top, MacTokens.space4)
        .padding(.bottom, MacTokens.space4)
    }

    /// An empty week's note says so in words, and offers today's page,
    /// never a lone bullet under the days.
    private func empty(isThisWeek: Bool) -> some View {
        HStack(spacing: MacTokens.space3) {
            Text("Nothing written in this week’s note yet")
                .font(MacTokens.secondary)
                .foregroundStyle(MacTokens.textMuted)
            if isThisWeek {
                Button { session.go(.today) } label: {
                    HStack(spacing: 6) {
                        KoreIcon(name: "Pencil", size: 14).foregroundStyle(MacTokens.textMuted)
                        Text("Write today").font(MacTokens.secondary)
                    }
                    .foregroundStyle(MacTokens.textSecondary)
                    .padding(.horizontal, MacTokens.space3)
                    .frame(height: 28)
                    .background(Capsule().fill(MacTokens.surfaceHover))
                    .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
                .accessibilityIdentifier("week.writeToday")
            }
        }
        .padding(.top, MacTokens.space2)
        .transition(.opacity)
    }

    /// No words past frontmatter and a title heading: blank lines and bare
    /// list or task markers. Stops at the first line with words, so a long
    /// note costs no more than a short one.
    static func isBlank(_ text: String) -> Bool {
        var rest = NoteText.splitFrontmatter(text).1
        while !rest.isEmpty {
            let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
            let words = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
            guard words.hasPrefix("# ") || ["", "-", "*", "+", "- [ ]", "* [ ]"].contains(words) else { return false }
            rest = rest[end...].dropFirst()
        }
        return true
    }

    private func dayCard(_ day: Date) -> some View {
        let isToday = Calendar.current.isDateInToday(day)
        let hasNote = store.exists(store.daily.path(for: day))
        return Button { session.go(isToday ? .today : .day(day)) } label: {
            VStack(spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "en_US"))))
                    .font(MacTokens.font(MacTokens.text2xs, .medium))
                    .foregroundStyle(isToday ? MacTokens.accentSoftText : MacTokens.textMuted)
                Text("\(Calendar.current.component(.day, from: day))")
                    .font(MacTokens.font(MacTokens.textBase, .semibold)).monospacedDigit()
                    .foregroundStyle(isToday ? MacTokens.accentSoftText : MacTokens.text)
                Circle().fill(hasNote ? (isToday ? MacTokens.accent : MacTokens.textMuted) : .clear).frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, MacTokens.space2)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(isToday ? MacTokens.accentSoft : MacTokens.surfaceHover))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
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
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en_US"))))
                    .font(MacTokens.font(30, .bold))
                    .kerning(-0.6)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(MacTokens.text)
                Spacer()
                PeriodPill(label: thisMonth ? "This month" : month.formatted(.dateTime.month(.abbreviated).locale(Locale(identifier: "en_US"))),
                           labelHelp: "Jump to this month", labelDisabled: thisMonth,
                           onLabel: { month = calendar.dateInterval(of: .month, for: .now)?.start ?? month; digests = Self.cache.cached(month, in: store) ?? [:] },
                           previousHelp: "Previous month", nextHelp: "Next month",
                           onPrevious: { step(-1) }, onNext: { step(1) })
            }
            .padding(.bottom, MacTokens.space5)
            HStack(spacing: MacTokens.space2) {
                ForEach(weekdays, id: \.self) { weekday in
                    Text(weekday).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, MacTokens.space2)
                }
            }
            .padding(.bottom, MacTokens.space2)
            // Every day gets an equal share. Give SwiftUI the exact sizes
            // up front so it needn't measure every preview to lay out a row.
            GeometryReader { proxy in
                let grid = MonthTileGrid(size: proxy.size, rows: weeks.count)
                let days = weeks.flatMap { $0 }
                VStack(spacing: MacTokens.space2) {
                    ForEach(weeks, id: \.first) { week in
                        HStack(spacing: MacTokens.space2) {
                            ForEach(week, id: \.self) { day in
                                tile(day, roomy: grid.tile.width >= DayTile.roomyWidth)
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
            HStack(alignment: .bottom, spacing: MacTokens.space6) {
                stat(inMonth.filter { !$0.preview.isEmpty }.count, "days written")
                stat(inMonth.reduce(0) { $0 + $1.tasksDone }, "tasks done")
                stat(inMonth.reduce(0) { $0 + $1.notesMade }, "notes made")
                Spacer(minLength: MacTokens.space4)
                // The hint only where it fits on one line; never a ragged column.
                ViewThatFits(in: .horizontal) {
                    Text("Pinch open on a day to read it · Esc back to the day").fixedSize()
                    Text("Esc back to the day").fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            .padding(.top, MacTokens.space4)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, MacTokens.space8)
        .padding(.top, MacTokens.space6)
        .padding(.bottom, MacTokens.space6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(MacTokens.surface)
        .background(Pinch { opened in if opened { close() } })
        .onExitCommand(perform: close)
        .task(id: month) { await load() }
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

    private func tile(_ day: Date, roomy: Bool) -> some View {
        DayTile(day: day, digest: digests[day], roomy: roomy, hover: hover,
                inMonth: Calendar.current.isDate(day, equalTo: month, toGranularity: .month),
                isOrigin: Calendar.current.isDate(day, inSameDayAs: origin),
                hot: MacDayDrop.shared.hover == day && MacDayDrop.shared.takes(day)) {
            session.go(.on(day))
            close()
        }
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)").font(MacTokens.font(MacTokens.text2xl, .bold)).monospacedDigit().foregroundStyle(MacTokens.text)
            Text(label).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                .lineLimit(1).fixedSize()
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
            .fill(hot ? MacTokens.accentSoft : hover.day == day ? MacTokens.surfaceHover : hasContent ? MacTokens.surfaceApp : .clear)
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

    private func dayLabel(withMonth: Bool, number: Int, isToday: Bool) -> some View {
        HStack(spacing: 4) {
            Text("\(number)").font(MacTokens.font(MacTokens.textSm, .semibold)).monospacedDigit()
                .foregroundStyle(isToday ? MacTokens.accent : MacTokens.text)
                .fixedSize()
            if withMonth {
                // A narrow tile drops the month name rather than wrap.
                Text(Self.monthName.string(from: day))
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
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
        let marks = Self.marks(digest)
        Button(action: open) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                dayLabel(withMonth: roomy && (number == 1 || !inMonth), number: number, isToday: isToday)
                if roomy, let preview = digest?.preview, !preview.isEmpty {
                    Text(preview).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(marks.isEmpty ? 3 : 2).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(-1)
                }
                Spacer(minLength: 0)
                if !marks.isEmpty {
                    HStack(spacing: roomy ? 10 : 6) {
                        ForEach(marks, id: \.text) { mark in
                            HStack(spacing: 4) {
                                KoreIcon(name: mark.icon, size: 14)
                                // Narrow: the count alone ("2"), never "2 d…".
                                Text(roomy ? mark.text : String(mark.text.prefix { $0.isNumber })).lineLimit(1)
                            }
                        }
                    }
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                    .frame(height: 20)
                    .clipped()
                }
            }
            .padding(MacTokens.space2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .background(DayTileSurface(day: day, hover: hover, hot: hot, hasContent: digest?.isEmpty == false))
            .overlay {
                if isToday || hot {
                    RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.accent, lineWidth: 2)
                } else if isOrigin {
                    RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.text.opacity(0.2), lineWidth: 1)
                }
            }
            .opacity(inMonth ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .help(Self.longDay.string(from: day))
    }

    static func marks(_ digest: DayDigest?) -> [(icon: String, text: String)] {
        guard let digest else { return [] }
        var marks: [(icon: String, text: String)] = []
        let open = digest.tasksTotal - digest.tasksDone
        if digest.tasksDone > 0 { marks.append(("CheckCircle", "\(digest.tasksDone) done")) }
        if digest.tasksDue > 0 { marks.append(("CalendarClock", "\(digest.tasksDue) due")) } else if open > 0 { marks.append(("CalendarClock", "\(open) open")) }
        if digest.notesMade > 0 { marks.append(("NotePlus", "\(digest.notesMade) \(digest.notesMade == 1 ? "note" : "notes")")) }
        return marks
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
