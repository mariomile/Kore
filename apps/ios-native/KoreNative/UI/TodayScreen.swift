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
    /// The day the page has come to rest on.
    @State private var day = Calendar.current.startOfDay(for: .now)
    /// The pager's position, which runs ahead of `day` while a page slides.
    @State private var position = ScrollPosition(id: Calendar.current.startOfDay(for: .now))
    /// The day the pager is heading to while it moves: the strip's circle
    /// follows it at once, not when the page comes to rest.
    @State private var heading: Date?
    @State private var showMonth = false
    /// Zoomed out to the month (a pinch in on the day).
    @State private var zoomed = false
    @State private var calendar = DayCalendar()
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
            WeekStrip(selected: Binding(get: { heading ?? day }, set: go(to:)), browsed: $browsed) { store.exists(store.daily.path(for: $0)) }
                .id(store.revision)
                .padding(.horizontal, Tokens.space2)
                .padding(.top, Tokens.space2)
            // The day's meetings sit here, above the pages, as on Tauri:
            // they stay put while the note scrolls.
            DayEventsStrip(day: heading ?? day, calendar: calendar) { meeting in
                store.noteChangedOnDisk(meeting)
                if let note = store.vault.summary(of: meeting) { openNote(note) }
            }

            // The days as pages: a sideways drag anywhere on the page pulls
            // the day before or after in under the finger and snaps. Only the
            // days either side are built; the strip moves on once a page
            // comes to rest.
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(pages, id: \.self) { page in
                        DayPage(day: page)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(ReportingPaging(onTarget: follow))
            .scrollPosition($position)
            .scrollIndicators(.hidden)
            .onScrollPhaseChange { _, phase in
                guard phase == .idle, let shown = position.viewID(type: Date.self), shown != day else { return }
                settle(on: shown)
            }
            // Opens on the day, and stays on it when the window resizes.
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.containerSize.width }) { _, _ in settle(on: day) }
            // Past halfway under the finger, the circle moves on.
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x / max(1, $0.containerSize.width) }) { _, page in follow(page) }
            .onAppear { settle(on: day) }
        }
        .background(Color(token: Tokens.surfaceApp))
        // Pinch in through time: the day zooms out to its month.
        // A pinch in on the window over this screen (see PinchIn).
        .background(PinchIn(enabled: !zoomed) {
            Haptics.impact(.light)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.35)) { zoomed = true }
        })
        .overlay {
            if zoomed {
                MonthZoom(origin: heading ?? day, open: { target in
                    go(to: target)
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.35)) { zoomed = false }
                }, close: {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.35)) { zoomed = false }
                })
                .transition(reduceMotion ? .opacity : .scale(scale: 1.6).combined(with: .opacity))
            }
        }
        .pullToSearch()
        .toolbar(.hidden, for: .navigationBar)
        // Unseen: names the day in a note's back history.
        // A page swiped to rest moves the strip back to its own week.
        .onChange(of: heading ?? day) { browsed = 0 }
        .navigationTitle((heading ?? day).formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .navigationDestination(for: NoteSummary.self) { NoteDestination(note: $0).id($0.path) }
        .koreFeedback(.selection, trigger: day)
        .navigationDestination(for: SettingsRoute.self) { _ in SettingsScreen() }
        // Back from Settings: the pages repaint with any theme change.
        .onAppear { AppearanceSignal.shared.commit() }
        .sheet(isPresented: $showMonth) {
            MonthPicker(day: Binding(get: { day }, set: go(to:)), shown: heading ?? day)
        }
        .onChange(of: day) {
            // The page typed on is now beside the screen: its keyboard goes.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .onChange(of: jump) { _, request in
            guard let request else { return }
            go(to: request.day)
        }
        .onChange(of: toToday) { _, _ in go(to: .now) }
        // Left open across midnight: a page resting on the day that just
        // ended rolls over to the new today (Tauri's useToday).
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            let today = Calendar.current.startOfDay(for: .now)
            guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today), day == yesterday else { return }
            go(to: today)
        }
        // A task lifted on the page may go to a day of the strip.
        .onAppear {
            let drop = DayDrop.shared
            drop.enabled = true
            drop.source = day
            drop.move = { [store] block, day in await store.moveBlock(block, toDay: day) }
            drop.takeBack = { [store] block, path in await store.takeBack(block, from: path) }
        }
        .onDisappear { DayDrop.shared.enabled = false }
        .onChange(of: day) { _, now in DayDrop.shared.source = now }
        .overlay(alignment: .bottom) {
            if let moved = DayDrop.shared.moved {
                GlassToast(text: moved.text, icon: "Calendar", action: ("Undo", {
                    moved.undo()
                    withAnimation(.smooth) { DayDrop.shared.moved = nil }
                }))
                .id(moved.id)
                .task(id: moved.id) {
                    try? await Task.sleep(for: .seconds(5))
                    withAnimation(.smooth) { if DayDrop.shared.moved == moved { DayDrop.shared.moved = nil } }
                }
            }
        }
        .animation(.smooth(duration: 0.3), value: DayDrop.shared.moved)
        .onAppear { Perf.shared.end("today_open") }
    }

    /// The pager is at (or bound for) page `page` of `pages`.
    private func follow(_ page: CGFloat) {
        let index = Int(page.rounded())
        guard pages.indices.contains(index) else { return }
        let target = pages[index]
        if target != (heading ?? day) { heading = target }
    }

    /// The day either side of the one shown, ready under the finger.
    private var pages: [Date] {
        (-1...1).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: day) }
    }

    /// Shows `target`: the next or previous day slides in as a swipe would;
    /// a day further away (or any under Reduce Motion) takes the page's place.
    private func go(to target: Date) {
        let target = Calendar.current.startOfDay(for: target)
        // Picking a day, or Today, brings a browsed-away strip back.
        browsed = 0
        guard target != day else { return }
        if !reduceMotion, pages.contains(target) {
            heading = target
            withAnimation(.smooth(duration: 0.35)) { position.scrollTo(id: target) }
        } else {
            settle(on: target)
        }
    }

    /// Makes `target` the day and recentres the pager on it in the same
    /// frame, its neighbours either side, so nothing on screen moves.
    private func settle(on target: Date) {
        withTransaction(Transaction(animation: nil)) {
            day = target
            heading = nil
            position.scrollTo(id: target)
        }
    }

    /// The day the title and the W pill name: the selection's, or while the
    /// strip is browsed the middle of the week on show (Tauri's headerDate).
    private var visible: Date {
        WeekStrip.visibleDay(selected: heading ?? day, browsed: browsed)
    }

    private var header: some View {
        let week = IsoWeek(date: visible).week
        let onToday = Calendar.current.isDateInToday(day)
        // Tauri's three columns: the month centred in the room the settings
        // button and the pills leave, shrinking or truncating before it
        // ever runs under them.
        return HeaderColumns {
            // Pushed onto the Daily stack's path, so a rebuild of the page
            // under it never drops it.
            NavigationLink(value: SettingsRoute()) {
                KoreIcon(name: "Settings", size: 18)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(token: Tokens.surfaceHover)))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Settings")
            .opacity(DayDrop.shared.active ? 0 : 1)
            .allowsHitTesting(!DayDrop.shared.active)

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

            HStack(spacing: 6) {
                // Away from today, a pill brings you back. The month stays
                // centred either way (`HeaderColumns`), so it never moves.
                if !onToday || browsed != 0 {
                Button { go(to: .now) } label: {
                    Text("Today")
                        .font(.kore(.control, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, Tokens.space3)
                        .frame(minWidth: 32, minHeight: 32)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .transition(.opacity)
                }
                // The week, Kore's W pill: opens the weekly note of the week under the strip.
                Button { openNote(IsoWeek(date: visible).summary) } label: {
                    Text("W\(week)")
                        .font(.kore(.control, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                        .fixedSize()
                        .contentTransition(.numericText())
                        .padding(.horizontal, Tokens.space3)
                        .frame(minWidth: 32, minHeight: 32)
                        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Open week \(week)")
            }
            .opacity(DayDrop.shared.active ? 0 : 1)
            .allowsHitTesting(!DayDrop.shared.active)
        }
        .animation(.easeInOut(duration: 0.15), value: DayDrop.shared.active)
    }

    /// While a block is carried: "Drop on a day", "Move to Fri, Dec 11", or
    /// "Already here" over the page's own day.
    private var dropTitle: String? {
        let drop = DayDrop.shared
        guard drop.active else { return nil }
        guard let hover = drop.hover else { return "Drop on a day" }
        if let source = drop.source, Calendar.current.isDate(source, inSameDayAs: hover) { return "Already here" }
        return "Move to \(DayDrop.label(of: hover))"
    }

}

/// Three columns, Tauri's `grid-cols-[1fr_auto_1fr]`: the leading and
/// trailing views at their own size, the middle one always centred on the
/// row, shrinking before it runs under either side.
private struct HeaderColumns: Layout {
    var spacing: CGFloat = Tokens.space2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let heights = subviews.map { $0.sizeThatFits(.unspecified).height }
        return CGSize(width: proposal.width ?? 0, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let leading = subviews[0].sizeThatFits(.unspecified)
        let trailing = subviews[2].sizeThatFits(.unspecified)
        // The two `1fr` columns are equal, so the middle always sits on the
        // row's centre, as wide as the wider side leaves on both.
        let side = max(leading.width, trailing.width) + spacing
        let room = max(0, bounds.width - 2 * side)
        let width = min(subviews[1].sizeThatFits(ProposedViewSize(width: room, height: bounds.height)).width, room)
        let x = bounds.midX - width / 2
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
    }
}

/// Page-by-page paging that tells where a flick will land the moment the
/// finger lifts, so the week strip can move before the page does.
private struct ReportingPaging: ScrollTargetBehavior {
    let onTarget: (CGFloat) -> Void

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        PagingScrollTargetBehavior().updateTarget(&target, context: context)
        let width = context.containerSize.width
        guard width > 0 else { return }
        let page = target.rect.minX / width
        DispatchQueue.main.async { onTarget(page) }
    }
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
            Text(day.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US")).weekday(.wide).month(.wide).day()))
                .font(.kore(.title))
                .foregroundStyle(Color(token: Calendar.current.isDateInToday(day) ? Tokens.accent : Tokens.text))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KoreLayout.margin)
                .padding(.top, Tokens.space2)
                // Tauri's room under the day before the note's first block.
                .padding(.bottom, Tokens.space5)
            // What agents did since you last worked, opening today.
            if Calendar.current.isDateInToday(day) { AwayCard() }
        }
        .environment(store)
        VStack(spacing: 0) {
            NoteEditor(path: path, vault: store.vault, placeholder: "Write about your day", background: Tokens.surfaceApp, backlinks: backlinks, chrome: chrome, withBacklinks: true, pageHeader: AnyView(heading), onOpenLink: { openNote(link: $0, in: store) }, suggest: { store.suggestions(for: $0) }, suggestTags: { store.tagSuggestions(for: $0) }, typeOf: { store.types(of: $0).first }, resolve: { store.resolve($0) }, seed: { NoteTemplates.seed(forPath: path, dailyDate: day, vault: store.vault) }, onSaved: { text, _ in
                store.didSave(path: path, text: text)
            })
            // A new daily notes folder moves the day's file.
            .id(path)
        }
        .overlay(alignment: .bottom) {
            if chrome.clash { ClashBanner(chrome: chrome) }
        }
        // Again once the vault's notes have loaded (they may not have yet).
        .task(id: "\(path)|\(store.revision)|\(store.notes.count)") {
            chrome.onThisDayDate = day
            chrome.onThisDay = await store.onThisDay(day)
        }
        // The notes that link to this day sit under it, as on Kore's day slide.
        .task(id: path) {
            let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            chrome.path = path
            chrome.title = stem
            chrome.vault = store.vault
            chrome.store = store
            chrome.openSource = { source in
                if let linked = store.dailyDate(of: source.path) {
                    NotificationCenter.default.post(name: .koreOpenDay, object: linked)
                } else {
                    openNote(source)
                }
            }
            backlinks = nil
            let found = await store.backlinks(to: NoteSummary(path: path, title: stem, preview: "", modified: day, folder: (path as NSString).deletingLastPathComponent))
            withAnimation(.snappy) { backlinks = found }
        }
    }
}

/// The month title's picker, as Kore's month drawer
/// (mobile/month-picker-drawer.tsx): a year pager over the twelve months.
/// Browsing years goes nowhere; tapping a month does.
struct MonthPicker: View {
    @Binding var day: Date
    /// The month the strip shows now: the year the sheet opens on.
    let shown: Date
    @Environment(\.dismiss) private var dismiss
    @State private var year: Int

    init(day: Binding<Date>, shown: Date) {
        _day = day
        self.shown = shown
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
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(calendar.monthSymbols[month - 1] + " \(year)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(Tokens.space4)
        .presentationDetents([.height(340)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(token: Tokens.surfaceApp))
    }

    private func step(_ icon: String, label: String, by delta: Int) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.snappy) { year += delta }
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

/// Seven days around the selected one; swipe for the previous or next week.
/// Selected is a solid accent circle that slides between days, today the accent ink,
/// a dot marks a day with a note.
struct WeekStrip: View {
    @Binding var selected: Date
    /// Weeks swiped away from the selected day's week; the selection stays.
    @Binding var browsed: Int
    let hasNote: (Date) -> Bool
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let calendar = Calendar.current
        let drop = DayDrop.shared
        // A held block over the month moves the strip on, a week at a time.
        let shown = Self.shown(selected: selected, browsed: browsed, dropOffset: drop.active ? drop.weekOffset : 0, calendar: calendar)
        let start = calendar.dateInterval(of: .weekOfYear, for: shown)?.start ?? shown
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        HStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element) { index, day in
                let isSelected = calendar.isDate(day, inSameDayAs: selected)
                let isToday = calendar.isDateInToday(day)
                let isHovered = drop.active && drop.hover == day
                Button { selected = day } label: {
                    VStack(spacing: Tokens.space1) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.kore(.meta, .medium))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                        Text(day.formatted(.dateTime.day()))
                            .font(.kore(.row, isSelected || isToday ? .semibold : .regular))
                            .foregroundStyle(Color(token: isSelected || isHovered ? Tokens.textOnAccent : isToday ? Tokens.accent : Tokens.text))
                            .contentTransition(.numericText())
                            .frame(width: 36, height: 36)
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
                        // A daily note takes the marker; otherwise today keeps
                        // its accent dot while another day is selected (Tauri's week row).
                        Circle()
                            .fill(Color(token: hasNote(day) ? Tokens.textMuted : (isToday && !isSelected) ? Tokens.accent : .clear))
                            .opacity(hasNote(day) ? 0.5 : 1)
                            .frame(width: 4, height: 4)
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
        .animation(reduceMotion ? .easeInOut(duration: 0.12) : .smooth(duration: 0.18), value: drop.hover)
        .animation(.easeInOut(duration: 0.2), value: drop.active)
        // The circle slides however the day changed: a tap here, a page
        // swiped below, a jump from the month.
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.78), value: selected)
        .gesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                withAnimation(.snappy) { browsed += value.translation.width < 0 ? 1 : -1 }
            }
        )
    }
}

extension WeekStrip {
    /// The day whose week the strip shows: the selection moved by the weeks
    /// browsed and the weeks a held block has carried it.
    static func shown(selected: Date, browsed: Int, dropOffset: Int = 0, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .weekOfYear, value: browsed + dropOffset, to: selected) ?? selected
    }

    /// What the title and the W pill name: the selection while its own week
    /// shows, else the middle day of the browsed week.
    static func visibleDay(selected: Date, browsed: Int, calendar: Calendar = .current) -> Date {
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
