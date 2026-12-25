import SwiftUI

/// Daily zoomed out to its month (Kore's MonthZoom, the pinch through
/// time): pinch in on a day and the month grows out of it, a calendar with a
/// dot on every day that holds something, and under it those days with what
/// they hold. Pinch open on a day, or tap it, to read it; pinch open
/// anywhere else, or Close, to go back.
struct MonthZoom: View {
    /// The day it zoomed out from: its month opens and its number is marked.
    let origin: Date
    let open: (Date) -> Void
    let close: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.tabBarClearance) private var tabBarClearance
    @State private var month: Date
    @State private var digests: [Date: DayDigest] = [:]
    /// The day a pinch is opening over, grown a little under the fingers.
    @State private var opening: Date?

    init(origin: Date, open: @escaping (Date) -> Void, close: @escaping () -> Void) {
        self.origin = origin
        self.open = open
        self.close = close
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: origin)?.start ?? origin)
    }

    private var weeks: [[Date]] { MonthGrid.weeks(of: month) }

    var body: some View {
        let held = digests.values
            .filter { !$0.isEmpty && Calendar.current.isDate($0.date, equalTo: month, toGranularity: .month) }
            .sorted { $0.date > $1.date }
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, KoreLayout.margin)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(Array(weekdays.enumerated()), id: \.offset) { _, weekday in
                        Text(weekday).font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textSecondary))
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.bottom, Tokens.space1)
                .accessibilityHidden(true)
                ForEach(weeks, id: \.first) { week in
                    HStack(spacing: 0) { ForEach(week, id: \.self) { cell($0) } }
                }
            }
            .padding(.horizontal, Tokens.space2)
            .padding(.top, Tokens.space3)
            PageScroll {
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    Text(held.monthSentence)
                        .font(.kore(.secondary))
                        .monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .contentTransition(.numericText())
                        .padding(.horizontal, KoreLayout.cardContent)
                        .accessibilityIdentifier("month-sentence")
                    if !held.isEmpty {
                        KoreCard { ForEach(held, id: \.date) { row($0) } }
                    }
                }
                .padding(.horizontal, KoreLayout.margin)
                .padding(.top, Tokens.space3)
                .padding(.bottom, tabBarClearance + Tokens.space4)
            }
            // The calendar stays; its days start again from the top.
            .id(month)
            .scrollEdgeEffectStyle(.soft, for: .all)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(token: Tokens.surfaceApp))
        .contentShape(Rectangle())
        // Pinch open off the days: back to the day.
        .gesture(MagnifyGesture().onEnded { value in if value.magnification > 1.15 { close() } })
        .task(id: month) { await load() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(month.formatted(.dateTime.month(.wide).year())), month view")
        .accessibilityIdentifier("month-zoom")
    }

    private var weekdays: [String] {
        let calendar = DatePrefs.calendar
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { symbols[($0 + calendar.firstWeekday - 1) % 7] }
    }

    private var header: some View {
        let calendar = Calendar.current
        let thisMonth = calendar.isDate(month, equalTo: .now, toGranularity: .month)
        return HStack(spacing: 6) {
            Button(action: close) {
                KoreIcon(name: "Close", size: 18)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(token: Tokens.surfaceHover)))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            // The disc, not its target, stands on the margin.
            .padding(.leading, -4)
            .accessibilityLabel("Back to the day")
            .accessibilityIdentifier("month-zoom-close")
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.kore(.headline))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
                .contentTransition(.numericText())
            Spacer(minLength: 0)
            PeriodPill(label: thisMonth ? "This month" : month.formatted(.dateTime.month(.abbreviated)), atCurrent: thisMonth,
                       previous: "Previous month", next: "Next month") { delta in
                Haptics.selection()
                withAnimation(.koreSnappy) {
                    let from = delta == 0 ? calendar.dateInterval(of: .month, for: .now)?.start : calendar.date(byAdding: .month, value: delta, to: month)
                    month = from ?? month
                }
            }
        }
    }

    /// A day of the calendar: its number, today the filled circle, and a dot
    /// when it holds something.
    private func cell(_ day: Date) -> some View {
        let calendar = Calendar.current
        let digest = digests[day]
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isOrigin = calendar.isDate(day, inSameDayAs: origin)
        let holds = digest.map { !$0.isEmpty } ?? false
        return Button { read(day) } label: {
            VStack(spacing: 2) {
                DayNumber(day: day, size: 32, ink: inMonth ? Tokens.text : Tokens.textSecondary)
                    .decoration {
                        if isOrigin, !isToday { Circle().strokeBorder(Color(token: Tokens.text).opacity(0.25), lineWidth: 1.5) }
                    }
                Circle().fill(Color(token: holds ? Tokens.textMuted : .clear)).frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .opensByPinch(day, opening: $opening, open: open)
        .accessibilityLabel(words(day, digest))
        .accessibilityAddTraits(isToday ? .isSelected : [])
        .accessibilityIdentifier("month-day-\(TaskDates.iso.string(from: day))")
    }

    /// A day under the calendar: what it opens with and its counts in words.
    private func row(_ digest: DayDigest) -> some View {
        let day = digest.date
        return Button { read(day) } label: {
            HStack(spacing: Tokens.space3) {
                VStack(spacing: 0) {
                    Text("\(Calendar.current.component(.day, from: day))")
                        .font(.kore(.headline, .medium)).monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.text))
                    Text(day.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.kore(.meta))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                }
                .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    if !digest.preview.isEmpty {
                        Text(digest.preview).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    }
                    if !digest.marks.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(digest.marks, id: \.icon) { mark in
                                HStack(spacing: Tokens.space1) {
                                    KoreIcon(name: mark.icon, size: 14)
                                    Text(mark.words).monospacedDigit()
                                }
                            }
                        }
                        .font(.kore(.secondary))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, Tokens.space2)
            .padding(.trailing, Tokens.space3)
            .frame(minHeight: KoreLayout.rowDouble)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .opensByPinch(day, opening: $opening, open: open)
        .accessibilityLabel(words(day, digest))
        .accessibilityIdentifier("month-row-\(TaskDates.iso.string(from: day))")
    }

    private func read(_ day: Date) {
        Haptics.selection()
        open(day)
    }

    private func words(_ day: Date, _ digest: DayDigest?) -> String {
        let held = digest.map { [$0.preview] + $0.marks.map(\.words) } ?? []
        return ([day.formatted(.dateTime.weekday(.wide).day().month(.wide))] + held).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func load() async {
        let days = weeks.flatMap { $0 }
        let vault = store.vault, layout = store.daily, tasks = store.tasks ?? [], notes = store.notes
        let loaded = await Task.detached(priority: .userInitiated) {
            vault.dayDigests(days, layout: layout, openTasks: tasks, notes: notes)
        }.value
        withAnimation(.koreSmooth) { digests = loaded }
    }
}

private extension View {
    /// Pinch open over a day: that day, grown a little under the fingers.
    func opensByPinch(_ day: Date, opening: Binding<Date?>, open: @escaping (Date) -> Void) -> some View {
        scaleEffect(opening.wrappedValue == day ? 1.08 : 1)
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in opening.wrappedValue = value.magnification > 1.05 ? day : nil }
                    .onEnded { value in
                        opening.wrappedValue = nil
                        if value.magnification > 1.15 { open(day) }
                    }
            )
    }
}

/// Two fingers closing over Daily. The recognizer sits on the window, so it
/// hears a pinch over the page's text views too (UIKit views that keep a
/// gesture on the SwiftUI view above them from ever seeing it); it begins
/// only while this view is on screen and the pinch is inside it.
struct PinchIn: UIViewRepresentable {
    /// When a pinch last moved: a pull to search that overlaps it is no pull.
    @MainActor static var last = Date.distantPast
    @MainActor static var recent: Bool { Date.now.timeIntervalSince(last) < 0.6 }
    var enabled = true
    let action: () -> Void

    func makeUIView(context: Context) -> Host { Host() }

    func updateUIView(_ host: Host, context: Context) {
        host.enabled = enabled
        host.action = action
    }

    final class Host: UIView {
        var enabled = true
        var action: () -> Void = {}
        private let gate = Gate()
        private lazy var pinch: UIPinchGestureRecognizer = {
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
            gate.host = self
            pinch.delegate = gate
            pinch.cancelsTouchesInView = false
            return pinch
        }()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            pinch.view?.removeGestureRecognizer(pinch)
            window?.addGestureRecognizer(pinch)
        }

        @objc private func pinched(_ g: UIPinchGestureRecognizer) {
            PinchIn.last = .now
            if g.state == .ended, g.scale < 0.8 { action() }
        }

        /// Daily is the screen in front and the pinch is over it.
        fileprivate func accepts(_ g: UIGestureRecognizer) -> Bool {
            guard enabled, let window, !isHiddenOnScreen else { return false }
            let point = g.location(in: window)
            guard convert(bounds, to: window).contains(point), window.rootViewController?.presentedViewController == nil else { return false }
            // The tabs sit stacked, the others see-through and untouchable:
            // Daily is in front only when what the fingers are on is its own.
            guard let page = owner?.view, let front = window.hitTest(point, with: nil) else { return false }
            return front.isDescendant(of: page)
        }

        /// The screen this view is part of.
        private var owner: UIViewController? {
            var responder: UIResponder? = self
            while let r = responder {
                if let vc = r as? UIViewController { return vc }
                responder = r.next
            }
            return nil
        }

        /// Hidden or see-through. (Another tab, or a screen pushed over
        /// Daily, takes this view out of the window, and the pinch with it.)
        private var isHiddenOnScreen: Bool {
            var view: UIView? = self
            while let v = view {
                if v.isHidden || v.alpha < 0.01 { return true }
                view = v.superview
            }
            return false
        }
    }

    /// The pinch's delegate (a UIView can't be: its own
    /// `gestureRecognizerShouldBegin` shadows the delegate's).
    private final class Gate: NSObject, UIGestureRecognizerDelegate {
        weak var host: Host?
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            host?.accepts(g) ?? false
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
