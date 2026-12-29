import SwiftUI

/// Daily: the day's daily note, in the same file the Mac app and Obsidian
/// use, laid out like Kore's iPhone Daily (mobile/screens/daily.tsx): the
/// month as the title, settings on the left, the week number on the right,
/// the week strip, then the day in the accent above its page. The file is
/// born with the first keystroke, never on open, so browsing days leaves no
/// empty notes behind (Kore's rule).
/// A request from outside (the Daily tab's long-press menu) to show a day.
struct DayJump: Equatable {
    let id = UUID()
    let day: Date
}

struct TodayScreen: View {
    /// Bumped from outside (New, Daily) to come back to today.
    var toToday = 0
    var jump: DayJump? = nil
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// An update whose notes aren't read: a dot on the Settings button.
    @State private var unread = UnreadUpdate.shared
    /// Kept, so the strip and the header move on at midnight by themselves.
    @State private var today = Calendar.current.startOfDay(for: .now)
    /// The day the page has come to rest on.
    @State private var day = Calendar.current.startOfDay(for: .now)
    /// The day the pager is heading to while it moves: the strip's circle
    /// follows it at once, not when the page comes to rest.
    @State private var heading: Date?
    @State private var showMonth = false
    /// Zoomed out to the month (a pinch in on the day).
    @State private var zoomed = false
    /// Weeks the strip has been swiped away from the selected day's week:
    /// browsing never changes the day (Tauri's calendar strip).
    @State private var browsed = 0

    var body: some View {
        VStack(spacing: 0) {
            // The settings disc sits on the 16 margin (a 44 target around a
            // 36 disc), the last pill ends on it.
            header
                .padding(.leading, KoreLayout.margin - 4)
                .padding(.trailing, KoreLayout.margin)
            WeekStrip(today: today, selected: Binding(get: { heading ?? day }, set: go(to:)), browsed: $browsed) { day in
                // The disk is not observed: a save has the dots ask it again.
                _ = store.revision
                return store.exists(store.daily.path(for: day))
            }
                .padding(.horizontal, Tokens.space2)
                // Room under the dots: the page scrolls under the strip.
                .padding(.vertical, Tokens.space2)
            DayPager(day: day, slides: !reduceMotion, onHeading: {
                guard $0 != (heading ?? day) else { return }
                // A swipe under the finger has no time to wait for, only frames.
                MotionWatch.shared.watch("action.open.daily")
                heading = $0
            }, onRest: { day = $0; heading = nil }) { page in
                DayPage(day: page)
                    .environment(store)
                    .environment(\.openNote, openNote)
                    .repaintsWithAppearance()
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .background(Color(token: Tokens.surfaceApp))
        // Pinch in through time: the day zooms out to its month.
        // A pinch in on the window over this screen (see PinchIn).
        .background(PinchIn(enabled: !zoomed) {
            Haptics.impact(.light)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            withAnimation(.koreSmooth) { zoomed = true }
        })
        .overlay {
            if zoomed {
                MonthZoom(origin: heading ?? day, open: { target in
                    go(to: target)
                    withAnimation(.koreSmooth) { zoomed = false }
                }, close: {
                    withAnimation(.koreSmooth) { zoomed = false }
                })
                .transition(reduceMotion ? .opacity : .scale(scale: 1.6).combined(with: .opacity))
            }
        }
        .pullToSearch()
        .showsNote(store.daily.path(for: heading ?? day))
        .toolbar(.hidden, for: .navigationBar)
        // Unseen: names the day in a note's back history.
        // A page swiped to rest moves the strip back to its own week.
        .onChange(of: heading ?? day) { browsed = 0 }
        .navigationTitle(DatePrefs.mobileDayTitle(heading ?? day))
        .navigationDestination(for: NoteSummary.self) { NoteDestination(note: $0).id($0.path).pageSurface() }
        .koreFeedback(.selection, trigger: day)
        .navigationDestination(for: SettingsRoute.self) { _ in SettingsScreen().pageSurface() }
        // Back from Settings: the pages repaint with any theme change.
        .onAppear { AppearanceSignal.shared.commit() }
        .sheet(isPresented: $showMonth) {
            MonthPicker(day: Binding(get: { day }, set: go(to:)), shown: heading ?? day)
        }
        .onChange(of: day) {
            // The page typed on is now beside the screen: its keyboard goes.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            // So are the blocks selected on it; a note open over Daily, or in
            // another tab at midnight, keeps its own.
            if let owner = BlockSelectionModel.shared.owner, owner.isDaily { owner.clear() }
        }
        .onChange(of: jump) { _, request in
            guard let request else { return }
            go(to: request.day)
        }
        .onChange(of: toToday) { _, _ in
            today = Calendar.current.startOfDay(for: .now)
            go(to: today)
        }
        // Left open across midnight: a page resting on the day that just
        // ended rolls over to the new today (Tauri's useToday).
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = Calendar.current.startOfDay(for: .now)
            guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today), day == yesterday else { return }
            go(to: today)
        }
        // A task lifted on the page may go to a day of the strip.
        .onAppear {
            let drop = DayDrop.shared
            drop.enabled = true
            drop.source = day
            drop.move = { [store] block, day in await store.moveBlock(block, toDay: day) }
            drop.takeBack = { [store] moved in await store.takeBack(moved) }
        }
        .onDisappear { DayDrop.shared.enabled = false }
        .onChange(of: day) { _, now in DayDrop.shared.source = now }
        .overlay(alignment: .bottom) {
            if let moved = DayDrop.shared.moved {
                GlassToast(text: moved.text, icon: "Calendar", action: ("Undo", {
                    moved.undo()
                    withAnimation(.koreSmooth) { DayDrop.shared.moved = nil }
                }))
                .id(moved.id)
                .task(id: moved.id) {
                    try? await Task.sleep(for: .seconds(5))
                    withAnimation(.koreSmooth) { if DayDrop.shared.moved == moved { DayDrop.shared.moved = nil } }
                }
            }
        }
        .animation(.koreSmooth, value: DayDrop.shared.moved)
        .onAppear { Perf.shared.end("today_open") }
    }

    /// Shows `target`: the next or previous day slides in as a swipe would;
    /// a day further away (or any under Reduce Motion) takes the page's place.
    private func go(to target: Date) {
        // Picking a day, or Today, brings a browsed-away strip back.
        browsed = 0
        heading = nil
        PerfBench.untilNextFrame("action.open.daily")
        day = Calendar.current.startOfDay(for: target)
    }

    /// The day the title and the W pill name: the selection's, or while the
    /// strip is browsed the middle of the week on show (Tauri's headerDate).
    private var visible: Date {
        WeekStrip.visibleDay(selected: heading ?? day, browsed: browsed)
    }

    private var header: some View {
        // The month stands beside Settings on every day, so the Today pill
        // never cuts its name; what blocks are doing is said in the middle.
        HeaderColumns {
            // Pushed onto the Daily stack's path, so a rebuild of the page
            // under it never drops it.
            NavigationLink(value: SettingsRoute()) {
                KoreIcon(name: "Settings", size: 18)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(token: Tokens.surfaceHover)))
                    // An update not read yet waits here, not over the page.
                    .overlay(alignment: .topTrailing) {
                        if unread.since != nil { UnreadDot().offset(x: 1, y: -1) }
                    }
                    .animation(.koreSnappy, value: unread.since)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .simultaneousGesture(TapGesture().onEnded { PerfBench.untilNextFrame("action.settingsOpen") })
            .accessibilityLabel("Settings")
            .accessibilityValue(unread.since == nil ? "" : "Update notes not read")
            .opacity(DayDrop.shared.active ? 0 : 1)
            .allowsHitTesting(!DayDrop.shared.active)

            // Selected blocks: how many and Done take the month's and the pills' place.
            WhileSelecting { BlockSelectionCount().headerCentred(true) } otherwise: { monthButton.headerCentred(dropTitle != nil) }
            WhileSelecting { BlockSelectionDone().buttonStyle(HeaderPillStyle()) } otherwise: { pills }
        }
        .animation(.koreFade, value: DayDrop.shared.active)
    }

    private var monthButton: some View {
        Button { showMonth = true } label: {
            HStack(spacing: Tokens.space1) {
                // A carried block: the title names where it would land (Tauri's strip).
                if let carrying = dropTitle {
                    Text(carrying)
                        .font(.kore(.headline))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .contentTransition(.identity)
                        .accessibilityIdentifier("day-drop-title")
                } else {
                Text(visible.formatted(.dateTime.month(.wide).year()))
                    .font(.kore(.headline))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.tail)
                    .contentTransition(.identity)
                KoreIcon(name: "ChevronDown", size: 16)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .layoutPriority(1)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            // A block held here moves the strip on a week at a time.
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { DayDrop.shared.monthRect = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick a day, \(visible.formatted(.dateTime.month(.wide).year()))")
    }

    /// On today, its week in the strip: nothing to come back to.
    private var onToday: Bool { browsed == 0 && Calendar.current.isDate(day, inSameDayAs: today) }

    private var pills: some View {
        let week = IsoWeek(date: visible).week
        return HStack(spacing: 6) {
            // Away from today, a pill brings you back.
            if !onToday {
            Button { go(to: .now) } label: {
                Text("Today")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.text))
            }
            .buttonStyle(HeaderPillStyle())
            .transition(.opacity)
            }
            // The week, Kore's W pill: opens the weekly note of the week under the strip.
            Button {
                Perf.shared.begin("note_open")
                openNote(IsoWeek(date: visible).summary)
            } label: {
                Text("W\(week)")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.text))
                    .contentTransition(.numericText())
            }
            .buttonStyle(HeaderPillStyle())
            .accessibilityLabel("Open week \(week)")
        }
        .opacity(DayDrop.shared.active ? 0 : 1)
        .allowsHitTesting(!DayDrop.shared.active)
    }

    /// While a block is carried: "Drop on a day", "Move to Fri, Dec 11", or
    /// "Already here" over the page's own day.
    private var dropTitle: String? {
        let drop = DayDrop.shared
        guard drop.active else { return nil }
        guard let hover = drop.hover else { return "Drop on a day" }
        if let source = drop.source, Calendar.current.isDate(source, inSameDayAs: hover) { return "Already here" }
        return "Move to \(DayMove.label(of: hover))"
    }

}

/// The header's pills: a 32 capsule in a 44 target.
private struct HeaderPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Tokens.space3)
            .frame(minWidth: 32, minHeight: 32)
            .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.koreSnappy, value: configuration.isPressed)
    }
}

/// Three columns: the leading and trailing views at their own size, the
/// middle one centred on the row (`headerCentred`) or beside the leading one,
/// shrinking before it runs under either side.
private struct HeaderColumns: Layout {
    var spacing: CGFloat = Tokens.space2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let heights = subviews.map { $0.sizeThatFits(.unspecified).height }
        return CGSize(width: proposal.width ?? 0, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let centred = subviews[1][HeaderCentred.self]
        let leading = subviews[0].sizeThatFits(.unspecified).width + spacing
        let trailing = subviews[2].sizeThatFits(.unspecified).width + spacing
        let room = max(0, bounds.width - (centred ? 2 * max(leading, trailing) : leading + trailing))
        let width = min(subviews[1].sizeThatFits(ProposedViewSize(width: room, height: bounds.height)).width, room)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: centred ? bounds.midX - width / 2 : bounds.minX + leading, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
    }
}

/// Said by the middle view itself, so the header never reads the selection.
private struct HeaderCentred: LayoutValueKey {
    static let defaultValue = false
}

private extension View {
    func headerCentred(_ centred: Bool) -> some View { layoutValue(key: HeaderCentred.self, value: centred) }
}

/// One day's page: the day (in the accent on today), then the daily note.
private struct DayPage: View {
    let day: Date
    @State private var chrome = NoteChromeModel()
    @State private var backlinks: [Backlink]?
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote

    var body: some View {
        let path = store.daily.path(for: day)
        // Tauri's daily heading (`EEEE, MMMM d`), tinted only on today: the
        // top of the page, scrolling away with it.
        let heading = VStack(spacing: 0) {
            Text(DatePrefs.mobileDayTitle(day))
                .font(.kore(.title))
                .foregroundStyle(Color(token: Calendar.current.isDateInToday(day) ? Tokens.accent : Tokens.text))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KoreLayout.margin)
                .padding(.top, Tokens.space2)
                // The room under the day before the note's first block (the
                // pieces below end with the same): `pageHeaderFoot`.
                .padding(.bottom, Tokens.space5)
            DayEventsStrip(day: day) { meeting in
                store.noteChangedOnDisk(meeting)
                if let note = store.vault.summary(of: meeting) {
                    Perf.shared.begin("note_open")
                    openNote(note)
                }
            }
            // What agents did since you last worked, opening today.
            if Calendar.current.isDateInToday(day) { AwayCard() }
        }
        .environment(store)
        VStack(spacing: 0) {
            NoteEditor(path: path, vault: store.vault, placeholder: "What’s on your mind?", background: Tokens.surfaceApp, backlinks: backlinks, chrome: chrome, withBacklinks: true, pageHeader: AnyView(heading), pageHeaderFoot: Tokens.space5, onOpenLink: { openNote(link: $0, in: store) }, suggest: { store.suggestions(for: $0) }, suggestTags: { store.tagSuggestions(for: $0) }, typeOf: { store.types(of: $0).first }, resolve: { store.resolve($0) }, seed: { NoteTemplates.seed(forPath: path, dailyDate: day, vault: store.vault) }, onSaved: { path, text in
                store.didSave(path: path, text: text)
            })
            .modifier(AsksWhichVersion(path: path, title: DatePrefs.mobileDayTitle(day), chrome: chrome))
            // A new daily notes folder moves the day's file.
            .id(path)
        }
        // Scrolled, the page fades out under the week instead of being cut there.
        .overlay(alignment: .top) { ScrollEdgeFade(edge: .top, shown: chrome.scrolled, height: Tokens.space6) }
        .overlay(alignment: .bottom) {
            if chrome.clash { ClashBanner(chrome: chrome) }
        }
        .modifier(NoteWriters(path: path, chrome: chrome))
        // Again once the vault's notes have loaded (they may not have yet).
        .task(id: "\(path)|\(store.revision)|\(store.notes.count)") {
            chrome.onThisDayDate = day
            chrome.onThisDay = await store.onThisDay(day)
        }
        // The notes that link to this day sit under it, as on Kore's day slide.
        .modifier(BacklinksLoader(path: path, backlinks: $backlinks))
        .task(id: path) {
            let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            chrome.path = path
            chrome.title = stem
            chrome.vault = store.vault
            chrome.store = store
            chrome.openSource = { source, offset in store.openSource(source, at: offset) { openNote($0) } }
        }
    }
}

/// The month title's picker, as Kore's month drawer
/// (mobile/month-picker-drawer.tsx): a year pager over the twelve months.
/// Browsing years goes nowhere; tapping a month does.
struct MonthPicker: View {
    @Binding var day: Date
    @Environment(\.dismiss) private var dismiss
    @State private var year: Int

    /// `shown` is the month the strip shows now: the year the sheet opens on.
    init(day: Binding<Date>, shown: Date) {
        _day = day
        _year = State(initialValue: Calendar.current.component(.year, from: shown))
    }

    /// Where a picked month lands: the selection's own month keeps the
    /// selection, today's month goes to today, any other opens on its first day
    /// (Kore's `monthPickTarget`).
    static func target(year: Int, month: Int, selected: Date, today: Date = .now) -> Date {
        let calendar = Calendar.current
        for anchor in [selected, today] {
            let c = calendar.dateComponents([.year, .month], from: anchor)
            if c.year == year, c.month == month { return calendar.startOfDay(for: anchor) }
        }
        return calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? selected
    }

    var body: some View {
        let calendar = Calendar.current
        let selected = calendar.dateComponents([.year, .month], from: day)
        let today = calendar.dateComponents([.year, .month], from: .now)
        VStack(spacing: Tokens.space3) {
            HStack {
                step("ChevronLeft", label: "Previous year", by: -1)
                Spacer()
                Text(String(year))
                    .font(.kore(.headline))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(Color(token: Tokens.text))
                Spacer()
                step("ChevronRight", label: "Next year", by: 1)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.space2), count: 3), spacing: Tokens.space2) {
                ForEach(1...12, id: \.self) { month in
                    let isSelected = selected.year == year && selected.month == month
                    let isThisMonth = today.year == year && today.month == month
                    Button {
                        Haptics.selection()
                        day = Self.target(year: year, month: month, selected: day)
                        dismiss()
                    } label: {
                        Text(calendar.shortMonthSymbols[month - 1])
                            .font(.kore(.control, isSelected || isThisMonth ? .semibold : .regular))
                            .foregroundStyle(Color(token: isSelected ? Tokens.textOnAccent : isThisMonth ? Tokens.accent : Tokens.text))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Capsule().fill(isSelected ? Color(token: Tokens.accentFill) : .clear))
                            .overlay { TodayRing(isShown: isThisMonth && !isSelected, outline: Capsule()) }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(calendar.monthSymbols[month - 1] + " \(year)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(Tokens.space4)
        .koreFittedDetent(340)
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(token: Tokens.surfaceApp))
    }

    private func step(_ icon: String, label: String, by delta: Int) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.koreSnappy) { year += delta }
        } label: {
            KoreIcon(name: icon, size: 18)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(token: Tokens.surfaceActive)))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }
}

/// The mark under a day: a daily note takes it; otherwise today keeps its
/// accent dot while another day is selected (Tauri's week row). A view of its
/// own, so a save redraws the dots and not the strip around them.
private struct DayDot: View {
    let day: Date
    let isTodayAway: Bool
    let hasNote: (Date) -> Bool

    var body: some View {
        let written = hasNote(day)
        Circle()
            .fill(Color(token: written ? Tokens.textMuted : isTodayAway && !Appearance.isNeutral ? Tokens.accent : .clear))
            .opacity(written ? 0.5 : 1)
            .frame(width: 4, height: 4)
    }
}

/// Seven days around the selected one; swipe for the previous or next week.
/// Selected is a solid accent circle that slides between days, today the accent ink,
/// a dot marks a day with a note.
struct WeekStrip: View {
    let today: Date
    @Binding var selected: Date
    /// Weeks swiped away from the selected day's week; the selection stays.
    @Binding var browsed: Int
    let hasNote: (Date) -> Bool
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let calendar = DatePrefs.calendar
        let drop = DayDrop.shared
        // A held block over the month moves the strip on, a week at a time.
        let shown = Self.shown(selected: selected, browsed: browsed, dropOffset: drop.active ? drop.weekOffset : 0, calendar: calendar)
        let start = calendar.dateInterval(of: .weekOfYear, for: shown)?.start ?? shown
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        HStack(spacing: 0) {
            // By place, not by day: a swipe into another week only changes
            // what the seven cells say.
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                let isSelected = calendar.isDate(day, inSameDayAs: selected)
                let isToday = calendar.isDate(day, inSameDayAs: today)
                let isHovered = drop.active && drop.hover == day
                Button { selected = day } label: {
                    VStack(spacing: Tokens.space1) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.kore(.meta))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                        Text(day.formatted(.dateTime.day()))
                            .font(.kore(.row, isSelected || isToday ? .semibold : .regular))
                            .foregroundStyle(Color(token: isSelected || isHovered ? Tokens.textOnAccent : isToday ? Tokens.accent : Tokens.text))
                            .contentTransition(.identity)
                            .frame(width: 36, height: 36)
                            .overlay { TodayRing(isShown: isToday && !isSelected && !isHovered) }
                            .background {
                                // Awake under a held block: every day a soft disc
                                // to aim at; the day under the finger swells,
                                // filled with the accent, to catch it.
                                if drop.active, !isSelected || isHovered {
                                    Circle()
                                        .fill(Color(token: isHovered ? Tokens.accentFill : Tokens.surfaceHover))
                                        .transition(.opacity)
                                }
                            }
                            .background {
                                // One accent circle that slides from day to day. Not
                                // glass: inside a GlassEffectContainer the glass is
                                // drawn above the label and hid the day number.
                                if isSelected {
                                    Circle()
                                        .fill(Color(token: Tokens.accentFill))
                                        .matchedGeometryEffect(id: "selection", in: selection)
                                }
                            }
                        DayDot(day: day, isTodayAway: isToday && !isSelected, hasNote: hasNote)
                    }
                    .scaleEffect(isHovered && !reduceMotion ? 1.1 : 1)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { DayDrop.shared.cells[index] = $0 }
                    .zIndex(isHovered ? 1 : 0)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .onChange(of: start, initial: true) { DayDrop.shared.days = days }
        .animation(.koreSmooth, value: drop.hover)
        .animation(.koreFade, value: drop.active)
        // The circle slides however the day changed: a tap here, a page
        // swiped below, a jump from the month.
        .animation(.koreSnappy, value: selected)
        .gesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                withAnimation(.koreSnappy) { browsed += value.translation.width < 0 ? 1 : -1 }
            }
        )
    }
}

extension WeekStrip {
    /// The day whose week the strip shows: the selection moved by the weeks
    /// browsed and the weeks a held block has carried it.
    static func shown(selected: Date, browsed: Int, dropOffset: Int = 0, calendar: Calendar = DatePrefs.calendar) -> Date {
        calendar.date(byAdding: .weekOfYear, value: browsed + dropOffset, to: selected) ?? selected
    }

    /// What the title and the W pill name: the selection while its own week
    /// shows, else the middle day of the browsed week.
    static func visibleDay(selected: Date, browsed: Int, calendar: Calendar = DatePrefs.calendar) -> Date {
        guard browsed != 0,
              let start = calendar.dateInterval(of: .weekOfYear, for: shown(selected: selected, browsed: browsed, calendar: calendar))?.start
        else { return selected }
        return calendar.date(byAdding: .day, value: 3, to: start) ?? selected
    }
}

/// Settings on the Daily stack (Tauri's settings screen, with back).
struct SettingsRoute: Hashable {}

/// Settings pushed: its Close pops it.
private struct SettingsScreen: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsSheet(pushed: { dismiss() })
    }
}
