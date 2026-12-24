import SwiftUI

/// Daily zoomed out to its month (Kore's MonthZoom, the pinch through
/// time): pinch in on a day and the month grows out of it, each day a tile
/// with what it holds. Pinch open on a tile, or tap it, to read that day;
/// pinch open anywhere else, or Close, to go back.
struct MonthZoom: View {
    /// The day it zoomed out from: its month opens and its tile is marked.
    let origin: Date
    let open: (Date) -> Void
    let close: () -> Void
    @Environment(VaultStore.self) private var store
    @State private var month: Date
    @State private var digests: [Date: DayDigest] = [:]
    /// The tile a pinch is opening over, grown a little under the fingers.
    @State private var opening: Date?

    init(origin: Date, open: @escaping (Date) -> Void, close: @escaping () -> Void) {
        self.origin = origin
        self.open = open
        self.close = close
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: origin)?.start ?? origin)
    }

    private var weeks: [[Date]] { MonthGrid.weeks(of: month) }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        let calendar = Calendar.current
        let inMonth = digests.values.filter { calendar.isDate($0.date, equalTo: month, toGranularity: .month) }
        VStack(alignment: .leading, spacing: Tokens.space3) {
            header
            HStack(spacing: 4) {
                ForEach(weekdays, id: \.self) { weekday in
                    Text(weekday).font(.inter(11, .medium)).foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(weeks.flatMap { $0 }, id: \.self) { day in
                    tile(day)
                }
            }
            HStack(alignment: .bottom, spacing: Tokens.space6) {
                stat(inMonth.filter { !$0.preview.isEmpty }.count, "days written")
                stat(inMonth.reduce(0) { $0 + $1.tasksDone }, "tasks done")
                stat(inMonth.reduce(0) { $0 + $1.notesMade }, "notes made")
            }
            .padding(.top, Tokens.space2)
            Text("Pinch open on a day to read it").font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space3)
        .padding(.top, Tokens.space2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(token: Tokens.surfaceApp))
        .contentShape(Rectangle())
        // Pinch open off the tiles: back to the day.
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
        return HStack(spacing: Tokens.space2) {
            Button(action: close) {
                KoreIcon(name: "Close", size: 18)
                    .foregroundStyle(Color(token: Tokens.text))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(token: Tokens.surfaceHover)))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Back to the day")
            .accessibilityIdentifier("month-zoom-close")
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.inter(22, .bold))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .contentTransition(.numericText())
            Spacer(minLength: Tokens.space2)
            HStack(spacing: 0) {
                step("ChevronLeft", label: "Previous month", by: -1)
                Button {
                    Haptics.selection()
                    withAnimation(.koreSnappy) { month = calendar.dateInterval(of: .month, for: .now)?.start ?? month }
                } label: {
                    Text(thisMonth ? "This month" : month.formatted(.dateTime.month(.abbreviated)))
                        .font(.inter(13, .semibold))
                        .foregroundStyle(Color(token: thisMonth ? Tokens.textMuted : Tokens.text))
                        .padding(.horizontal, Tokens.space1)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .disabled(thisMonth)
                step("ChevronRight", label: "Next month", by: 1)
            }
            .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
        }
    }

    private func step(_ icon: String, label: String, by delta: Int) -> some View {
        Button {
            Haptics.selection()
            withAnimation(.koreSnappy) { month = Calendar.current.date(byAdding: .month, value: delta, to: month) ?? month }
        } label: {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func tile(_ day: Date) -> some View {
        let calendar = Calendar.current
        let digest = digests[day]
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isOrigin = calendar.isDate(day, inSameDayAs: origin)
        let number = calendar.component(.day, from: day)
        let open = (digest?.tasksTotal ?? 0) - (digest?.tasksDone ?? 0)
        var marks: [(String, Int)] = []
        if let digest {
            if digest.tasksDone > 0 { marks.append(("CheckCircle", digest.tasksDone)) }
            if digest.tasksDue > 0 { marks.append(("CalendarClock", digest.tasksDue)) } else if open > 0 { marks.append(("CalendarClock", open)) }
            if digest.notesMade > 0 { marks.append(("NotePlus", digest.notesMade)) }
        }
        let filled = digest.map { !$0.isEmpty } ?? false
        return Button {
            Haptics.selection()
            self.open(day)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(number)")
                    .font(.inter(13, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: isToday ? Tokens.accent : Tokens.text))
                if let preview = digest?.preview, !preview.isEmpty {
                    Text(preview)
                        .font(.inter(9))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .lineLimit(marks.isEmpty ? 3 : 2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if !marks.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(marks.prefix(2), id: \.0) { mark in
                            KoreIcon(name: mark.0, size: 9)
                            Text("\(mark.1)").font(.inter(9, .medium)).monospacedDigit()
                        }
                    }
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: 72, maxHeight: 72, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(token: filled ? Tokens.surfaceHover : Tokens.surfaceApp)))
            .decoration {
                if isToday {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(token: Tokens.accent), lineWidth: 2)
                } else if isOrigin {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(token: Tokens.textMuted).opacity(0.4), lineWidth: 1)
                }
            }
            .opacity(inMonth ? 1 : 0.4)
            .scaleEffect(opening == day ? 1.08 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        // Pinch open over the tile: that day.
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in opening = value.magnification > 1.05 ? day : nil }
                .onEnded { value in
                    opening = nil
                    if value.magnification > 1.15 { self.open(day) }
                }
        )
        .accessibilityLabel(accessibility(day, digest, marks: marks))
        .accessibilityAddTraits(isToday ? .isSelected : [])
        .accessibilityIdentifier("month-day-\(TaskDates.iso.string(from: day))")
    }

    private func accessibility(_ day: Date, _ digest: DayDigest?, marks: [(String, Int)]) -> String {
        var parts = [day.formatted(.dateTime.weekday(.wide).day().month(.wide))]
        if let digest {
            if !digest.preview.isEmpty { parts.append(digest.preview) }
            if digest.tasksDone > 0 { parts.append("\(digest.tasksDone) done") }
            if digest.tasksDue > 0 { parts.append("\(digest.tasksDue) due") }
            if digest.notesMade > 0 { parts.append("\(digest.notesMade) \(digest.notesMade == 1 ? "note" : "notes") made") }
        }
        return parts.joined(separator: ", ")
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(value)").font(.inter(22, .bold)).monospacedDigit().foregroundStyle(Color(token: Tokens.text))
                .contentTransition(.numericText())
            Text(label).font(.inter(12)).foregroundStyle(Color(token: Tokens.textMuted))
        }
        .accessibilityElement(children: .combine)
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
