import SwiftUI

/// "On this day" (on-this-day-section.tsx) as one folded card at the bottom
/// of the day (Mario 2026-12-18, the right sidebar's section moved into the
/// page): folded it names the earlier years' dates; opened in place it lists
/// the notes created that day, then each earlier year with its daily note as
/// a card (the words written, not just a date) and the notes made that day.
/// Nothing when the vault has nothing for the day: an empty card would only
/// advertise a gap. The fold lasts the session (`onThisDayOpen`).
struct OnThisDayCard: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var found = OnThisDay()
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !found.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    head
                    if session.onThisDayOpen {
                        content
                            .padding(.horizontal, MacTokens.space4)
                            .padding(.bottom, MacTokens.space4)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("onThisDay.content")
                            .transition(.opacity)
                    }
                }
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                    .fill(hovering && !session.onThisDayOpen ? MacTokens.surfaceActive : MacTokens.surfaceHover))
                .padding(.top, MacTokens.space6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(day.timeIntervalSince1970)-\(store.revision)") { found = await store.onThisDay(day) }
    }

    private var head: some View {
        Button { withAnimation(MacTokens.snappy) { session.onThisDayOpen.toggle() } } label: {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "History", size: 16).foregroundStyle(MacTokens.textMuted)
                Text("On this day").foregroundStyle(MacTokens.textSecondary)
                Spacer(minLength: MacTokens.space2)
                Text(dates).foregroundStyle(MacTokens.textMuted).monospacedDigit().lineLimit(1)
                KoreIcon(name: "ChevronRight", size: 12)
                    .foregroundStyle(MacTokens.textMuted)
                    .rotationEffect(.degrees(session.onThisDayOpen ? 90 : 0))
            }
            .font(MacTokens.font(MacTokens.textXs, .medium))
            .padding(.horizontal, MacTokens.space4)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
        .accessibilityValue(session.onThisDayOpen ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("onThisDay.toggle")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            if !found.made.isEmpty {
                group("Created this day", nil) { rows(found.made) }
            }
            ForEach(found.years, id: \.year) { entry in
                group(Self.yearsAgo(Calendar.current.component(.year, from: day) - entry.year), detail(entry.year)) {
                    if let daily = entry.daily {
                        DailyCard(text: entry.excerpt.isEmpty ? daily.preview : entry.excerpt) {
                            session.go(.day(store.daily.date(of: daily.path) ?? day))
                        }
                    }
                    rows(entry.made)
                }
            }
        }
    }

    /// The folded card's right side: the earlier years' dates, newest first.
    private var dates: String {
        found.years.prefix(3).compactMap { entry in
            date(in: entry.year)?.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB")))
        }.joined(separator: " · ")
    }

    static func yearsAgo(_ years: Int) -> String { years == 1 ? "1 year ago" : "\(years) years ago" }

    private func date(in year: Int) -> Date? {
        var c = Calendar.current.dateComponents([.month, .day], from: day)
        c.year = year
        return Calendar.current.date(from: c)
    }

    private func detail(_ year: Int) -> String? {
        date(in: year)?.formatted(.dateTime.weekday(.abbreviated).year().locale(Locale(identifier: "en_US")))
    }

    private func group<Content: View>(_ label: String, _ detail: String?, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer(minLength: MacTokens.space2)
                if let detail { Text(detail).monospacedDigit() }
            }
            .font(MacTokens.font(MacTokens.text2xs, .medium))
            .foregroundStyle(MacTokens.textMuted)
            .padding(.bottom, 2)
            content()
        }
    }

    private func rows(_ notes: [NoteSummary]) -> some View {
        ForEach(notes) { note in
            PickRow(title: note.displayTitle) { session.open(.note(note.path)) }
        }
    }

    /// An earlier year's daily note: its opening words on the page's tone.
    private struct DailyCard: View {
        let text: String
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Text(text)
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textSecondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, MacTokens.space3)
                    .padding(.vertical, MacTokens.space2)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                        .fill(hovering ? MacTokens.surfaceHover : MacTokens.surface))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
            .padding(.bottom, MacTokens.space1)
        }
    }
}
