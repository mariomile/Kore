import SwiftUI

/// The timeline's day axis (timeline-header.tsx): month names that stay in
/// view while their month is on screen, day numbers under them (every day by
/// week, every week's first day otherwise), and today's date as a pill.
struct CollectionTimelineHeader: View {
    let start: Date
    let days: Int
    let zoom: SavedView.Zoom
    /// Where today's line stands.
    let todayX: CGFloat

    static let height: CGFloat = 48
    /// How close a number may sit to today's pill before it gives way.
    private static let clearance: CGFloat = 22
    private let calendar = Calendar.current

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(months, id: \.start) { month in band(month) }
            }
            HStack(spacing: 0) {
                ForEach(ticks, id: \.self) { offset in tick(offset) }
            }
        }
        .overlay(alignment: .bottomLeading) {
            Text(Date.now.formatted(.dateTime.day()))
                .font(MacTokens.font(MacTokens.text2xs, .semibold)).monospacedDigit()
                .foregroundStyle(MacTokens.textOnAccent)
                .frame(width: 26, height: 18)
                .background(Capsule().fill(MacTokens.accentFill))
                .offset(x: todayX - 13, y: -3)
        }
        .accessibilityHidden(true)
    }

    private func band(_ month: Month) -> some View {
        let width = CGFloat(month.days) * dayWidth
        let inset = MacTokens.space2
        return Text(month.start.formatted(.dateTime.month(.wide).year()))
            .font(MacTokens.font(MacTokens.text2xs, .semibold)).foregroundStyle(MacTokens.text)
            .fixedSize()
            // The name rides along its month without a redraw per frame.
            .visualEffect { name, place in
                let behind = inset - place.frame(in: .scrollView).minX
                let room = width - place.size.width - 2 * inset
                return name.offset(x: min(max(0, behind), max(0, room)))
            }
            .padding(.leading, inset)
            .frame(width: width, height: Self.height / 2, alignment: .leading)
            .clipped()
            .decoration(alignment: .leading) { Rectangle().fill(MacTokens.border).frame(width: 1) }
    }

    private func tick(_ offset: Int) -> some View {
        let width = CGFloat(step) * dayWidth
        let day = calendar.date(byAdding: .day, value: offset, to: start) ?? start
        let byDay = zoom == .week
        let middle = CGFloat(offset) * dayWidth + (byDay ? dayWidth / 2 : MacTokens.space2 + 6)
        return Text(byDay ? "\(day.formatted(.dateTime.weekday(.narrow))) \(calendar.component(.day, from: day))" : "\(calendar.component(.day, from: day))")
            .font(MacTokens.font(MacTokens.text2xs)).monospacedDigit()
            .foregroundStyle(MacTokens.textMuted)
            .fixedSize()
            .opacity(abs(middle - todayX) < Self.clearance ? 0 : 1)
            .padding(.leading, byDay ? 0 : MacTokens.space2)
            .frame(width: width, height: Self.height / 2, alignment: byDay ? .center : .leading)
    }

    private var dayWidth: CGFloat { CGFloat(zoom.dayWidth) }
    private var step: Int { zoom == .week ? 1 : 7 }
    private var ticks: [Int] { Array(stride(from: 0, to: days, by: step)) }

    /// A month's days inside the window: the first and last ones are cut by its edges.
    private struct Month {
        let start: Date
        let days: Int
    }

    private var months: [Month] {
        var months: [Month] = []
        var day = start, left = days
        while left > 0, let month = calendar.dateInterval(of: .month, for: day) {
            let span = min(left, calendar.dateComponents([.day], from: day, to: month.end).day ?? left)
            guard span > 0 else { break }
            months.append(Month(start: month.start, days: span))
            day = month.end
            left -= span
        }
        return months
    }
}
