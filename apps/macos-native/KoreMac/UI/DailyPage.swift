import SwiftUI

/// The daily note (Tauri's daily page): the day as its subject,
/// accent when it is today, its meetings as pills under it, the
/// day's note below, written to the vault's daily folder on the first key,
/// and On this day folded at the bottom. The date pill floats at the card's
/// top right to step through days.
struct DailyPage: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var handle = EditorHandle()

    var body: some View {
        let path = store.daily.path(for: day)
        MacEditor(path: path, vault: store.vault, focus: Calendar.current.isDateInToday(day),
                  placeholder: "What’s on your mind?",
                  header: DayHeader(day: day).environment(session).environment(store),
                  footer: AnyView(OnThisDayCard(day: day).environment(session).environment(store)),
                  onLink: { session.openLink($0) },
                  onSaved: { store.didSave(path: path, text: $0) },
                  onText: { text in if visibility.inUse { session.setLive(path, text, handle) } },
                  handle: handle,
                  types: store.types,
                  onCreated: { store.noteChangedOnDisk($0) })
            .id(path)
            .opensNote(path, in: handle)
            .safeAreaInset(edge: .top, alignment: .trailing, spacing: 0) {
                CornerLine { DatePill(day: day) { session.showsMonth = true } }
            }
            // Pinch in (or the month button): the month grows out of the day.
            .background(Pinch { opened in if !opened { session.showsMonth = true } })
            .modifier(AsksWhichVersion(path: path, title: DayHeader.label(day), handle: handle))
            .overlay { MonthOverlay(day: day) }
            .overlay {
                if session.historyPath == path {
                    VersionHistoryView(path: path) { text in handle.rewrite { NoteVersions.restored(text, over: $0) } }
                        .transition(.opacity)
                }
            }
            .animation(MacTokens.smooth, value: session.historyPath == path)
    }
}

/// The day's subject (daily-day-heading.tsx): `Sat, December 12th, 2026`,
/// the note title's role, accent on today, space (not a line) before the text.
struct DayHeader: View {
    let day: Date
    @Environment(MacSession.self) private var session

    var body: some View {
        let isToday = Calendar.current.isDate(day, inSameDayAs: session.clock.today)
        VStack(alignment: .leading, spacing: 0) {
            // Each week opens from its first day: a quiet eyebrow over
            // Monday's subject, the only week marker (daily-day-heading.tsx).
            if Calendar(identifier: .iso8601).component(.weekday, from: day) == 2 {
                WeekEyebrow(week: IsoWeek(date: day))
                    .padding(.bottom, MacTokens.space2)
            }
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
                Text(Self.label(day))
                    .font(MacTokens.title)
                    .kerning(-0.02 * MacTokens.titleSize)
                    .foregroundStyle(isToday ? MacTokens.accent : MacTokens.text)
                // A grey accent can't tell today's title from another day's.
                if isToday, MacTokens.isNeutral {
                    Text("Today").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary).fixedSize()
                }
            }
            .padding(.bottom, MacTokens.space3)
            // The day's meetings, under the date and before the text.
            // No divider under the pills (design system): space separates
            // the heading from the text.
            DayEventPills(day: day)
            // What agents did since you last wrote, over today's text only.
            if isToday { MacAwayCard().padding(.top, MacTokens.space3) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, MacTokens.space4)
        .padding(.bottom, MacTokens.space4)
    }

    /// Kore's day label: the weekday, then the date per Settings > Writing.
    static func label(_ day: Date) -> String {
        DateDisplay.dailyTitle(day)
    }
}

/// `Week 51 · Dec 14 – 20, 2026 ›` over Monday's date: opens the week's note.
private struct WeekEyebrow: View {
    let week: IsoWeek
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button { session.go(.note(week.path)) } label: {
            HStack(spacing: 6) {
                Text(week.title).foregroundStyle(hovering ? MacTokens.text : MacTokens.textSecondary)
                Text("·")
                Text(week.range)
                KoreIcon(name: "ChevronRight", size: 12).opacity(0.6)
            }
            .font(MacTokens.font(MacTokens.text2xs, .medium))
            .foregroundStyle(hovering ? MacTokens.text : MacTokens.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? MacTokens.surfaceHover : .clear))
            .padding(.horizontal, -6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .help("Open week \(week.week)")
    }
}

/// The floating date pill (daily-date-pill.tsx): the month view's way in
/// for a mouse (a trackpad pinches in), then previous day, the day, next day.
struct DatePill: View {
    let day: Date
    let openMonth: () -> Void
    @Environment(MacSession.self) private var session

    var body: some View {
        let isToday = Calendar.current.isDate(day, inSameDayAs: session.clock.today)
        HStack(spacing: 6) {
            Button(action: openMonth) {
                KoreIcon(name: "Calendar", size: 16)
                    .foregroundStyle(MacTokens.textSecondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.korePlain)
            .iconHelp("Month view · pinch in")
            PeriodPill(label: isToday ? "Today" : day.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))),
                       labelHelp: "Jump to today  ⌘D", labelDisabled: isToday, onLabel: { session.go(.today) },
                       previousHelp: "Previous day  ⌥⌘←", nextHelp: "Next day  ⌥⌘→",
                       onPrevious: { step(-1) }, onNext: { step(1) })
        }
    }

    private func step(_ days: Int) {
        let next = Calendar.current.date(byAdding: .day, value: days, to: day) ?? day
        session.go(.on(next))
    }
}
