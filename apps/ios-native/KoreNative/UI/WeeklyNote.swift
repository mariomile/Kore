import SwiftUI

extension Notification.Name {
    /// object: a `Date`. Shows that day in the Daily tab.
    static let koreOpenDay = Notification.Name("koreOpenDay")
    /// object: a note's path. Its editor, if one is open, goes to the place
    /// waiting in `IntentInbox.anchor`; one that opens later takes it itself.
    static let koreLand = Notification.Name("koreLand")
    /// object: a tag. Shows All notes filtered by it.
    static let koreOpenTag = Notification.Name("koreOpenTag")
}

/// The top of a weekly note, in the daily subject's grammar: `Week 47` over
/// its dates with the previous and next week beside them, then the seven days
/// as Daily's own strip (a tap opens that day; a dot marks days that have a
/// note). The days are drawn from the week, never written into the file.
struct WeekHeader: View {
    let week: IsoWeek
    let model: NoteChromeModel

    var body: some View {
        let thisWeek = IsoWeek(date: .now)
        VStack(alignment: .leading, spacing: Tokens.space3) {
            HStack(alignment: .top, spacing: Tokens.space2) {
                VStack(alignment: .leading, spacing: Tokens.space1) {
                    Text(week.title)
                        .font(.kore(.title))
                        .foregroundStyle(Color(token: Tokens.text))
                    Text(week.range)
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                }
                Spacer(minLength: 0)
                PeriodPill(label: "This week", atCurrent: week == thisWeek, previous: "Previous week", next: "Next week") { delta in
                    model.openNote((delta == 0 ? thisWeek : week.adding(weeks: delta)).summary)
                }
            }
            .padding(.horizontal, KoreLayout.margin)
            HStack(spacing: 0) {
                ForEach(week.days, id: \.self) { dayCell($0) }
            }
            .padding(.horizontal, Tokens.space2)
        }
        .padding(.top, Tokens.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayCell(_ day: Date) -> some View {
        let noted = model.vault.map { FileManager.default.fileExists(atPath: $0.url(for: DailyLayout.load(root: $0.root).path(for: day)).path) } ?? false
        return Button {
            NotificationCenter.default.post(name: .koreOpenDay, object: day)
        } label: {
            VStack(spacing: Tokens.space1) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.kore(.meta))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                DayNumber(day: day, size: 36)
                Circle()
                    .fill(Color(token: noted ? Tokens.textMuted : .clear))
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (noted ? ", has a daily note" : ""))
    }
}

/// Today, while another day is the selected one: a grey accent has no hue to
/// say it with, so it wears a ring. A month picker's pill passes its own shape.
struct TodayRing<Outline: InsettableShape>: View {
    let isShown: Bool
    let outline: Outline

    init(isShown: Bool, outline: Outline = Circle()) {
        self.isShown = isShown
        self.outline = outline
    }

    var body: some View {
        if isShown, Appearance.isNeutral {
            outline.strokeBorder(Color(token: Tokens.accentMark), lineWidth: 1.5)
        }
    }
}

/// A day's number on a calendar; today's stands on the accent circle.
struct DayNumber: View {
    let day: Date
    let size: CGFloat
    var ink = Tokens.text

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        Text("\(Calendar.current.component(.day, from: day))")
            .font(.kore(.row, isToday ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(Color(token: isToday ? Tokens.textOnAccent : ink))
            .frame(width: size, height: size)
            .background(Circle().fill(Color(token: isToday ? Tokens.accentFill : .clear)))
    }
}
