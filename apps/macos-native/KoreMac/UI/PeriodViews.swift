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
                Text(label)
                    .font(MacTokens.font(MacTokens.textXs, .medium))
                    .foregroundStyle(labelDisabled ? MacTokens.textMuted : MacTokens.textSecondary)
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.plain)
            .disabled(labelDisabled)
            .help(labelDisabled ? "" : labelHelp)
            chevron("ChevronRight", nextHelp, onNext)
        }
        .padding(2)
        .background(Capsule().fill(MacTokens.surface))
        .overlay(Capsule().strokeBorder(MacTokens.border))
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
    }

    private func chevron(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 14)
                .foregroundStyle(MacTokens.textMuted)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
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
        }
        .padding(.top, MacTokens.space4)
        .padding(.bottom, MacTokens.space4)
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
        .buttonStyle(.plain)
        .help(day.formatted(.dateTime.weekday(.wide).month(.wide).day()) + (hasNote ? ", has daily note" : ""))
    }
}

/// Daily zoomed out to its month (month-zoom.tsx): each day a tile with what
/// it holds, from the files: the daily note's first lines, tasks done there,
/// open tasks due that day, notes made that day. Click a tile (or pinch open
/// over it) to read that day; Esc or pinch open elsewhere goes back.
struct MonthZoom: View {
    let origin: Date
    let close: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var month: Date
    @State private var digests: [Date: DayDigest] = [:]

    init(origin: Date, close: @escaping () -> Void) {
        self.origin = origin
        self.close = close
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: origin)?.start ?? origin)
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: MacTokens.space2), count: 7)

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
                           onLabel: { month = calendar.dateInterval(of: .month, for: .now)?.start ?? month },
                           previousHelp: "Previous month", nextHelp: "Next month",
                           onPrevious: { step(-1) }, onNext: { step(1) })
            }
            .padding(.bottom, MacTokens.space5)
            LazyVGrid(columns: columns, spacing: MacTokens.space2) {
                ForEach(weekdays, id: \.self) { weekday in
                    Text(weekday).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textMuted)
                        .lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, MacTokens.space2)
                }
            }
            .padding(.bottom, MacTokens.space2)
            GeometryReader { geo in
                let rowHeight = max(52, (geo.size.height - CGFloat(weeks.count - 1) * MacTokens.space2) / CGFloat(max(1, weeks.count)))
                LazyVGrid(columns: columns, spacing: MacTokens.space2) {
                    ForEach(weeks.flatMap { $0 }, id: \.self) { day in
                        tile(day).frame(height: rowHeight)
                    }
                }
            }
            .frame(maxHeight: .infinity)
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
    }

    private func tile(_ day: Date) -> some View {
        DayTile(day: day, digest: digests[day],
                inMonth: Calendar.current.isDate(day, equalTo: month, toGranularity: .month),
                isOrigin: Calendar.current.isDate(day, inSameDayAs: origin)) {
            session.go(Calendar.current.isDateInToday(day) ? .today : .day(day))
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
        let days = MonthGrid.weeks(of: month, calendar: DateDisplay.calendar).flatMap { $0 }
        if store.tasks == nil { await store.loadTasks() }
        let vault = store.vault, layout = store.daily, tasks = store.tasks ?? [], notes = store.notes
        digests = await Task.detached(priority: .userInitiated) {
            vault.dayDigests(days, layout: layout, openTasks: tasks, notes: notes)
        }.value
    }
}

private struct DayTile: View {
    private func dayLabel(withMonth: Bool, number: Int, isToday: Bool) -> some View {
        HStack(spacing: 4) {
            Text("\(number)").font(MacTokens.font(MacTokens.textSm, .semibold)).monospacedDigit()
                .foregroundStyle(isToday ? MacTokens.accent : MacTokens.text)
            if withMonth {
                Text(day.formatted(.dateTime.month(.abbreviated).locale(Locale(identifier: "en_US"))))
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
            }
        }
        .lineLimit(1).fixedSize()
    }

    let day: Date
    let digest: DayDigest?
    let inMonth: Bool
    let isOrigin: Bool
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let calendar = Calendar.current
        let isToday = calendar.isDateInToday(day)
        let number = calendar.component(.day, from: day)
        let marks = Self.marks(digest)
        Button(action: open) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                ViewThatFits(in: .horizontal) {
                    dayLabel(withMonth: number == 1 || !inMonth, number: number, isToday: isToday)
                    dayLabel(withMonth: false, number: number, isToday: isToday)
                }
                if let preview = digest?.preview, !preview.isEmpty {
                    Text(preview).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(marks.isEmpty ? 3 : 2).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(-1)
                }
                Spacer(minLength: 0)
                if !marks.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(marks, id: \.text) { mark in
                            HStack(spacing: 4) {
                                KoreIcon(name: mark.icon, size: 14)
                                Text(mark.text).lineLimit(1)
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
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceHover : (digest.map { !$0.isEmpty } ?? false) ? MacTokens.surfaceApp : .clear))
            .overlay {
                if isToday {
                    RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.accent, lineWidth: 2)
                } else if isOrigin {
                    RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.text.opacity(0.2), lineWidth: 1)
                }
            }
            .opacity(inMonth ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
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
