import AppKit
import SwiftUI

/// The month a day is picked on, in a card (Tauri's task-schedule-calendar.tsx):
/// a click or Return picks and closes, the arrows walk the days, Esc closes.
/// Its days are marked as on the Month page: today filled, the held one ringed.
struct DateField: View {
    let day: Date?
    let pick: (Date) -> Void
    let clear: () -> Void
    let close: () -> Void
    /// The day a Return picks: the one held or today, then where the arrows
    /// or the pointer went.
    @State private var lit: Date
    @State private var month: Date
    /// The arrows moved last: the lit day wears the keyboard's ring.
    @State private var walks = false
    @State private var rest = PointerRest()
    @State private var overClear = false

    private static let cell: CGFloat = 32
    private static let gap: CGFloat = 2
    private static let english = Locale(identifier: "en_US")

    init(day: Date?, pick: @escaping (Date) -> Void, clear: @escaping () -> Void, close: @escaping () -> Void) {
        self.day = day
        self.pick = pick
        self.clear = clear
        self.close = close
        let start = DateDisplay.calendar.startOfDay(for: day ?? .now)
        _lit = State(initialValue: start)
        _month = State(initialValue: start)
    }

    var body: some View {
        let calendar = DateDisplay.calendar, weeks = Self.weeks(of: month, calendar: calendar)
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            header
            HStack(spacing: Self.gap) {
                ForEach(weeks.first ?? [], id: \.self) { date in
                    Text(Self.weekday(date)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                        .frame(width: Self.cell, height: MacTokens.space6)
                }
            }
            VStack(spacing: Self.gap) {
                ForEach(weeks, id: \.first) { week in
                    HStack(spacing: Self.gap) {
                        ForEach(week, id: \.self) { date in
                            DayCell(date: date, size: Self.cell,
                                    inMonth: calendar.isDate(date, equalTo: month, toGranularity: .month),
                                    isToday: calendar.isDateInToday(date),
                                    isHeld: day.map { calendar.isDate($0, inSameDayAs: date) } ?? false,
                                    isLit: date == lit, ring: walks,
                                    pick: { choose(date) }, point: { point(at: date) })
                        }
                    }
                }
            }
            if day != nil {
                let choice = PickerChoice(id: "clear", title: "Clear date", face: .icon("Close")) { clear(); close() }
                Button(action: choice.run) { ChoiceRow(choice: choice, lit: overClear) }
                .buttonStyle(.korePlain)
                .onPointer { overClear = $0 }
                // Its icon stands under the first day of each week.
                .padding(.horizontal, -MacTokens.space1)
            }
        }
        .fixedSize()
        .padding(MacTokens.space2)
        // Its keys are its own (`press`): the system's ring, which macOS 27
        // draws on the first arrow as the card opens, says nothing here.
        .focusEffectDisabled()
        .cardKeys(press: press, close: close)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text(month.formatted(.dateTime.month(.wide).year().locale(Self.english)))
                .font(MacTokens.headline).foregroundStyle(MacTokens.text)
                .accessibilityIdentifier("calendar.month")
            Spacer(minLength: MacTokens.space2)
            StripButton(icon: "ChevronLeft", muted: true, help: "Previous month") { turn(-1) }
            StripButton(icon: "ChevronRight", muted: true, help: "Next month") { turn(1) }
        }
        .padding(.leading, MacTokens.space2)
        // The last arrow stands over the last day of each week.
        .padding(.trailing, (Self.cell - 28) / 2)
    }

    /// The lit day goes along, so Return never picks a day out of sight.
    private func turn(_ months: Int) {
        let calendar = DateDisplay.calendar
        let from = calendar.isDate(lit, equalTo: month, toGranularity: .month) ? lit : month
        guard let next = calendar.date(byAdding: .month, value: months, to: from) else { return }
        lit = next
        month = next
    }

    private func choose(_ date: Date) {
        pick(date)
        close()
    }

    private func press(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        // The days are all there is to go through: Tab would move a focus nobody sees.
        if event.specialKey == .tab || event.specialKey == .backTab { return true }
        guard !event.modifierFlags.contains(.shift) else { return false }
        switch event.specialKey {
        case .leftArrow?: walk(-1)
        case .rightArrow?: walk(1)
        case .upArrow?: walk(-7)
        case .downArrow?: walk(7)
        case .carriageReturn?, .enter?: choose(lit)
        default:
            guard event.characters == " " else { return false }
            // Held since it opened the card, it picks nothing (as Return in `CardKeys`).
            if !event.isARepeat { choose(lit) }
        }
        return true
    }

    private func walk(_ days: Int) {
        guard let next = DateDisplay.calendar.date(byAdding: .day, value: days, to: lit) else { return }
        lit = next
        month = next
        walks = true
        rest = PointerRest()
    }

    private func point(at date: Date) {
        guard lit != date || walks, rest.moved() else { return }
        lit = date
        walks = false
    }

    /// Always six weeks: the card keeps its size from month to month.
    static func weeks(of month: Date, calendar: Calendar) -> [[Date]] {
        var weeks = MonthGrid.weeks(of: month, calendar: calendar)
        while weeks.count < 6, let last = weeks.last {
            weeks.append(last.compactMap { calendar.date(byAdding: .day, value: 7, to: $0) })
        }
        return weeks
    }

    /// The name over a column, read from a date in it: the two can't disagree,
    /// whatever day the week starts on.
    static func weekday(_ date: Date) -> String {
        String(date.formatted(.dateTime.weekday(.abbreviated).locale(english)).prefix(2))
    }
}

/// One day: today on the accent's fill, the held one in a quiet ring, the lit
/// one toned as a picker's lit row.
private struct DayCell: View {
    let date: Date
    let size: CGFloat
    let inMonth: Bool
    let isToday: Bool
    let isHeld: Bool
    let isLit: Bool
    let ring: Bool
    let pick: () -> Void
    let point: () -> Void

    private static let mark: CGFloat = 28
    private static let spoken: Date.FormatStyle = .dateTime.weekday(.wide).month(.wide).day().year().locale(Locale(identifier: "en_US"))

    var body: some View {
        Button(action: pick) {
            Text("\(DateDisplay.calendar.component(.day, from: date))")
                .font(MacTokens.font(MacTokens.textXs, isToday ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isToday ? MacTokens.textOnAccent : inMonth ? MacTokens.text : MacTokens.textMuted)
                .frame(width: Self.mark, height: Self.mark)
                .background(Circle().fill(isToday ? MacTokens.accentFill : isLit ? MacTokens.surfaceActive : .clear))
                .decoration {
                    if isLit, ring {
                        // Inside today's fill the accent would not show.
                        Circle().inset(by: isToday ? 2 : 0).strokeBorder(isToday ? MacTokens.textOnAccent : MacTokens.accent, lineWidth: 2)
                    } else if isHeld, !isToday {
                        Circle().strokeBorder(MacTokens.text.opacity(0.2), lineWidth: 1)
                    }
                }
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointerMove { if $0 != nil { point() } }
        .accessibilityLabel(date.formatted(Self.spoken))
        .accessibilityIdentifier(isLit ? "calendar.lit" : "calendar.day")
        .accessibilityAddTraits(isHeld ? .isSelected : [])
    }
}
