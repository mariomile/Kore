import Foundation

/// A day a task's row can be dropped on when it is dragged aside, the nearest
/// first: tonight, tomorrow, Monday, or any other picked from the calendar.
struct TaskPostpone: Equatable, Identifiable, Sendable {
    enum Stop: Sendable { case tonight, tomorrow, monday, pick }

    let id: Stop
    let title: String
    /// Which day that is, or its time when it is today.
    let detail: String
    /// Nil until one is picked.
    let day: Date?
    /// Nil keeps the time the task has.
    var time: String?

    /// What is said once the task is there.
    var outcome: String {
        switch id {
        case .tonight: "Moved to tonight"
        case .tomorrow: "Moved to tomorrow"
        case .monday, .pick: "Moved to \(title)"
        }
    }

    static let evening = 19

    /// The stops for a task due on `due` at `time`: the day it already has is
    /// none, nor is an evening that is over, nor a Monday that is tomorrow.
    static func stops(due: Date?, time: String?, now: Date = .now, calendar: Calendar = .current) -> [TaskPostpone] {
        let today = calendar.startOfDay(for: now)
        let had = due.map { calendar.startOfDay(for: $0) }
        var stops: [TaskPostpone] = []
        let clock = "\(evening):00"
        if let start = calendar.date(bySettingHour: evening, minute: 0, second: 0, of: today), now < start, had != today || (time ?? "") < clock {
            stops.append(TaskPostpone(id: .tonight, title: "Tonight", detail: DatePrefs.time(start), day: today, time: clock))
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        if had != tomorrow { stops.append(TaskPostpone(id: .tomorrow, title: "Tomorrow", detail: DatePrefs.shortDate(tomorrow, now: now), day: tomorrow)) }
        if let monday = calendar.nextDate(after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime), monday != tomorrow, monday != had {
            stops.append(TaskPostpone(id: .monday, title: "Monday", detail: DatePrefs.shortDate(monday, now: now), day: monday))
        }
        return stops + [TaskPostpone(id: .pick, title: "Pick a day", detail: "Any day", day: nil)]
    }

    /// Where a task due on a day shows, seen from the view it is moved in.
    enum Home: Hashable {
        /// A group of this view, by its id (`TaskView.groups`).
        case group(String)
        /// Another view.
        case view(TaskView)
        /// This view does not go by days: the task stays where it is.
        case here
    }

    /// `working`: an agent's task already under way, which Today keeps
    /// whatever day it has.
    static func home(of day: Date, working: Bool = false, in view: TaskView, now: Date = .now, calendar: Calendar = .current) -> Home {
        let isToday = calendar.isDate(day, inSameDayAs: now)
        return switch view {
        case .today: isToday || working ? .group("today") : .view(.upcoming)
        case .upcoming: isToday ? .view(.today) : .group(TaskDates.iso.string(from: day))
        case .all: .group(isToday ? "current" : "upcoming")
        case .inbox: .view(isToday ? .today : .upcoming)
        case .projects, .done: .here
        }
    }

    // MARK: Under the finger

    /// How far the row slides to reach the first stop, and from one to the next.
    static let first: CGFloat = 64
    static let step: CGFloat = 66

    static func reach(_ index: Int) -> CGFloat { first + step * CGFloat(index) }

    /// How far the row is once the finger has gone `travel` with `room` ahead
    /// of it at the start: with it up to the first stop, then as much faster
    /// as the last one needs to come within reach. Past that it resists.
    static func slide(_ travel: CGFloat, room: CGFloat, stops: Int) -> CGFloat {
        guard travel > first else { return max(0, travel) }
        let last = reach(stops - 1) + step / 4
        let gain = min(1.8, max(1, (last - first) / max(1, room - first)))
        let slid = first + (travel - first) * gain
        return slid <= last ? slid : last + (slid - last) * 0.2
    }

    /// The stop a row slid by `offset` is on.
    static func index(at offset: CGFloat, of stops: Int) -> Int? {
        (0..<stops).last { offset >= reach($0) }
    }
}
