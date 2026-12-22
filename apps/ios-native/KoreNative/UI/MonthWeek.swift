import SwiftUI

/// One week of the month (MonthZoom): seven tiles, each a day with what it
/// holds. Drawn again only when one of its own days changes.
struct MonthWeek: View, Equatable {
    static let height: CGFloat = 72

    let days: [Date]
    /// What each of `days` holds, nil until it is read.
    let digests: [DayDigest?]
    let month: Date
    /// The day the month was opened from: its tile is marked.
    let origin: Date
    let open: (Date) -> Void
    /// The tile a pinch is opening over, grown a little under the fingers.
    @State private var opening: Date?

    nonisolated static func == (a: MonthWeek, b: MonthWeek) -> Bool {
        a.days == b.days && a.digests == b.digests && a.month == b.month && a.origin == b.origin
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(zip(days, digests)), id: \.0) { day, digest in tile(day, digest) }
        }
        // Pinch open over a tile: that day. One gesture for the week, which
        // finds its tile, and not one more on every tile.
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in opening = value.magnification > 1.05 ? day(under: value) : nil }
                .onEnded { value in
                    opening = nil
                    if value.magnification > 1.15, let day = day(under: value) { open(day) }
                }
        )
    }

    private func day(under pinch: MagnifyGesture.Value) -> Date? {
        let column = Int(pinch.startAnchor.x * CGFloat(days.count))
        return days.indices.contains(column) ? days[column] : nil
    }

    private func tile(_ day: Date, _ digest: DayDigest?) -> some View {
        let calendar = Calendar.current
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
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(token: filled ? Tokens.surfaceHover : Tokens.surfaceApp)))
            .overlay {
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
}
