import Foundation

/// Where a meeting stands in its day: the past ones go quiet, the one on now
/// is the only one in the accent.
enum DayMoment: Equatable, Sendable {
    case past, now, ahead

    init(start: Date, end: Date, at now: Date = .now) {
        self = end <= now ? .past : start <= now ? .now : .ahead
    }
}
