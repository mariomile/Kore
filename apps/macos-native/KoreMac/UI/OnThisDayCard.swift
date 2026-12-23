import SwiftUI

/// "On this day" at the bottom of the day, drawn like "Incoming backlinks"
/// (Mario 2026-12-20: "deve essere soltanto una riga, stile incoming
/// backlink... e poi sotto le varie on this day"): one muted header line
/// "On this day (N)" with the fold chevron, then one link-coloured row per
/// earlier year (its date, "N years ago" beside it) and per note made that
/// day. Folded: the header line alone (Mario 2026-12-20: "se chiuso il
/// toggle deve nascondere tutto"). Open: each year with its daily's words
/// and the notes made that year. Nothing when the vault has nothing for the
/// day. The fold lasts the session (`onThisDayOpen`). The rows fade in
/// where they stand, and the page brings them into view (`PageFold`).
struct OnThisDayCard: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var found = OnThisDay()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var open: Bool { session.onThisDayOpen }
    private var count: Int { found.made.count + found.years.count }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            if !found.isEmpty {
                head
                if open {
                VStack(alignment: .leading, spacing: MacTokens.space4) {
                    ForEach(found.years, id: \.year) { year($0) }
                    if !found.made.isEmpty {
                        VStack(alignment: .leading, spacing: MacTokens.space1) {
                            Text("Created this day")
                                .font(MacTokens.font(MacTokens.textSm))
                                .foregroundStyle(MacTokens.textMuted)
                            ForEach(found.made) { note in link(note.displayTitle) { session.newTab(.note(note.path)) } }
                        }
                    }
                }
                .padding(.leading, MacTokens.space5)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("onThisDay.content")
                .transition(.opacity)
                }
            }
        }
        .animation(MacTokens.fade, value: open)
        .padding(.top, found.isEmpty ? 0 : MacTokens.space8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(day.timeIntervalSince1970)-\(store.revision)") { found = await store.onThisDay(day) }
    }

    private var head: some View {
        Button { PageFold.perform { session.onThisDayOpen.toggle() } } label: {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "ChevronDown", size: 12)
                    .rotationEffect(.degrees(open ? 0 : -90))
                    .animation(reduceMotion ? nil : MacTokens.snappy, value: open)
                Text("On this day (\(count))")
                    .font(MacTokens.font(MacTokens.textSm))
            }
            .foregroundStyle(MacTokens.textMuted)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("onThisDay.toggle")
    }

    /// One earlier year: its date in the link colour (opens that day), how
    /// long ago muted beside it; open, the daily's words and that year's notes.
    private func year(_ entry: OnThisDay.Year) -> some View {
        let then = date(in: entry.year) ?? day
        return VStack(alignment: .leading, spacing: MacTokens.space1) {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                link(then.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().locale(Locale(identifier: "en_GB")))) {
                    session.newTab(.day(entry.daily.flatMap { store.daily.date(of: $0.path) } ?? then))
                }
                Text(Self.yearsAgo(Calendar.current.component(.year, from: day) - entry.year))
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(MacTokens.textMuted)
            }
            Group {
                if let daily = entry.daily {
                        // The words as a reader sees them: `[label](url)` by its label, no marks.
                        let words = LatestDecision.plainInline(entry.excerpt.isEmpty ? daily.preview : entry.excerpt)
                        if !words.isEmpty {
                            Text(words)
                                .font(MacTokens.font(MacTokens.textSm))
                                .foregroundStyle(MacTokens.text)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .accessibilityIdentifier("onThisDay.words")
                        }
                    }
                    ForEach(entry.made) { note in link(note.displayTitle) { session.newTab(.note(note.path)) } }
            }
        }
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.korePlain)
            .font(MacTokens.font(MacTokens.textSm))
            .foregroundStyle(MacTokens.accent)
            .lineLimit(1)
    }

    static func yearsAgo(_ years: Int) -> String { years == 1 ? "1 year ago" : "\(years) years ago" }

    private func date(in year: Int) -> Date? {
        var c = Calendar.current.dateComponents([.month, .day], from: day)
        c.year = year
        return Calendar.current.date(from: c)
    }
}
