import AppKit
import SwiftUI

/// A block carried to a day (Tauri's use-day-drop.ts, the iPhone's DayDrop):
/// while a grip drags one, the days on screen take it, and letting go moves
/// it into that day's note. The editor's drag and the calendars meet here.
@MainActor @Observable
final class MacDayDrop {
    static let shared = MacDayDrop()

    /// A block is carried: the calendars wake up. (`-KoreDayDrop` shows the
    /// sidebar's from the start: a flow can't look while it drags.)
    private(set) var active = ProcessInfo.processInfo.arguments.contains("-KoreDayDrop")
    /// The day under the pointer.
    private(set) var hover: Date?
    /// The day the block's own note is: over it the block stays where it is.
    private(set) var source: Date?
    /// The day the block was let go on, for the note it left (`end`).
    @ObservationIgnored private var landed: Date?

    func begin(from source: Date?) {
        self.source = source.map { Calendar.current.startOfDay(for: $0) }
        landed = nil
        active = true
    }

    /// The pointer is over `day` (nil: over none). True when it takes the block.
    @discardableResult
    func aim(at day: Date?) -> Bool {
        if day != hover {
            hover = day
            if day != nil { MacAppearance.knock(.alignment) }
        }
        return takes(day)
    }

    /// Let go over the day under the pointer; false when it takes nothing.
    func land() -> Bool {
        guard active, takes(hover) else { return false }
        landed = hover
        MacAppearance.knock(.alignment)
        return true
    }

    /// The drag ended: the day the block was let go on, if any.
    @discardableResult
    func end() -> Date? {
        defer { landed = nil }
        active = false
        hover = nil
        source = nil
        return landed
    }

    func takes(_ day: Date?) -> Bool { day != nil && day != source }

    /// "Drop on a day", "Move to Fri, Dec 11", or "Already here".
    var heading: String {
        guard let hover else { return "Drop on a day" }
        return takes(hover) ? "Move to \(DayMove.label(of: hover))" : "Already here"
    }
}

/// While a block is carried, the sidebar's calendar of the coming weeks over
/// its shelves (sidebar-day-drop.tsx): hovering a day swells it, letting go
/// moves the block there. Gone once the drag ends.
struct SidebarDayDrop: View {
    private var drop: MacDayDrop { .shared }

    var body: some View {
        ZStack(alignment: .top) {
            if drop.active {
                card.transition(.scale(scale: 0.95).combined(with: .opacity))
            }
        }
        .animation(MacTokens.snappy, value: drop.active)
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
        let weeks = Self.comingWeeks(from: .now, calendar: DateDisplay.calendar)
        return VStack(alignment: .leading, spacing: 0) {
            Text(drop.heading)
                .font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, MacTokens.space1)
                .padding(.bottom, MacTokens.space2)
                .accessibilityIdentifier("daydrop.heading")
            HStack(spacing: 0) {
                ForEach(weeks.first ?? [], id: \.self) { day in
                    Text(day.formatted(.dateTime.weekday(.short).locale(Self.english)))
                        .font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textMuted)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, MacTokens.space1)
            VStack(spacing: 0) {
                ForEach(weeks, id: \.first) { week in
                    HStack(spacing: 0) {
                        ForEach(week, id: \.self) { DayCell(day: $0, hot: drop.takes($0) && drop.hover == $0).frame(maxWidth: .infinity) }
                    }
                    .frame(height: MacTokens.space8)
                }
            }
            .overlay { DayCatcher(weeks: weeks) }
        }
        .padding(MacTokens.space3)
        .background(shape.fill(MacTokens.surface).shadow(color: .black.opacity(0.10), radius: 12, y: 4))
        .overlay { shape.strokeBorder(MacTokens.border).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Move to a day")
        .accessibilityIdentifier("daydrop")
    }

    fileprivate static let english = Locale(identifier: "en_US")

    /// This week and the four after it.
    static func comingWeeks(from now: Date, calendar: Calendar) -> [[Date]] {
        guard let first = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (0..<5).map { week in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: week * 7 + $0, to: first) }
        }
    }
}

private struct DayCell: View {
    let day: Date
    /// The block would land here.
    let hot: Bool

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.isDateInToday(day), number = calendar.component(.day, from: day)
        Text(number == 1 ? day.formatted(.dateTime.month(.abbreviated).locale(SidebarDayDrop.english)) : "\(number)")
            .font(MacTokens.font(MacTokens.textXs, hot || today ? .semibold : .regular)).monospacedDigit()
            .foregroundStyle(hot ? MacTokens.textOnAccent : today ? MacTokens.accent : day < .now ? MacTokens.textMuted : MacTokens.text)
            .lineLimit(1).fixedSize()
            .frame(width: MacTokens.rowSingle, height: MacTokens.rowSingle)
            .background(Circle().fill(hot ? MacTokens.accentFill : .clear))
            .scaleEffect(hot ? 1.1 : 1)
            .animation(MacTokens.snappy, value: hot)
            .accessibilityLabel(DayMove.label(of: day))
            .accessibilityIdentifier("daydrop.day")
    }
}

/// Lies over an even grid of days while a block is carried, and takes it on
/// the one under the pointer.
struct DayCatcher: NSViewRepresentable {
    let weeks: [[Date]]

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher()
        view.registerForDraggedTypes([.koreBlock])
        return view
    }

    func updateNSView(_ view: Catcher, context: Context) { view.weeks = weeks }

    final class Catcher: NSView {
        var weeks: [[Date]] = []
        override var isFlipped: Bool { true }

        /// The day whose even share of the grid holds `point`.
        func day(at point: NSPoint) -> Date? {
            guard bounds.contains(point), bounds.width > 0, bounds.height > 0 else { return nil }
            let row = Int(point.y / bounds.height * CGFloat(weeks.count)), column = Int(point.x / bounds.width * 7)
            guard weeks.indices.contains(row), weeks[row].indices.contains(column) else { return nil }
            return weeks[row][column]
        }

        private func aim(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard MacDayDrop.shared.aim(at: day(at: convert(sender.draggingLocation, from: nil))) else { return [] }
            return NSEvent.modifierFlags.contains(.option) ? .copy : .move
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { aim(sender) }
        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { aim(sender) }
        override func draggingExited(_ sender: (any NSDraggingInfo)?) { MacDayDrop.shared.aim(at: nil) }
        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { MacDayDrop.shared.land() }
    }
}
