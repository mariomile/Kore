import SwiftUI

/// The daily note (Tauri's daily page): the day as its subject over a
/// hairline, accent when it is today, the day's note below, written to the
/// vault's daily folder on the first key. The date pill floats at the card's
/// top right to step through days.
struct DailyPage: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var handle = EditorHandle()

    var body: some View {
        let path = store.daily.path(for: day)
        MacEditor(path: path, vault: store.vault, focus: Calendar.current.isDateInToday(day),
                  placeholder: "What's on your mind?",
                  header: DayHeader(day: day),
                  onLink: { session.openLink($0) },
                  onSaved: { store.didSave(path: path, text: $0) },
                  onText: { text in session.livePath = path; session.liveText = text },
                  handle: handle,
                  types: store.types,
                  onCreated: { store.noteChangedOnDisk($0) })
            .id(path)
            .overlay(alignment: .topTrailing) {
                DatePill(day: day) { session.showsMonth = true }
                    .padding(.top, MacTokens.space3)
                    .padding(.trailing, MacTokens.space5)
            }
            // Pinch in (or the month button): the month grows out of the day.
            .background(Pinch { opened in if !opened { session.showsMonth = true } })
            .overlay {
                if session.showsMonth {
                    MonthZoom(origin: day) { session.showsMonth = false }
                        .transition(.scale(scale: 1.04).combined(with: .opacity))
                }
            }
            .animation(MacTokens.swift, value: session.showsMonth)
            .overlay {
                if let preview = session.versionPreview, preview.path == path {
                    NoteVersionView(preview: preview) { text in handle.rewrite { _ in text } }
                }
            }
    }
}

/// The day's subject (daily-day-heading.tsx): `Sat, December 12th, 2026`,
/// bold at the note-subject size, accent on today, a hairline under it.
struct DayHeader: View {
    let day: Date

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            Text(Self.label(day))
                .font(MacTokens.font(MacTokens.textSubject, .bold))
                .kerning(-0.02 * MacTokens.textSubject)
                .foregroundStyle(Calendar.current.isDateInToday(day) ? MacTokens.accent : MacTokens.text)
            Rectangle().fill(MacTokens.border).frame(height: 1)
        }
        .padding(.top, MacTokens.space4)
        .padding(.bottom, MacTokens.space4)
    }

    /// Kore's default day label (`formatDayLabel`): weekday, month, ordinal day, year.
    static func label(_ day: Date) -> String {
        let n = Calendar.current.component(.day, from: day)
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        let english = Locale(identifier: "en_US")
        return "\(day.formatted(.dateTime.weekday(.abbreviated).locale(english))), \(day.formatted(.dateTime.month(.wide).locale(english))) \(n)\(suffix), \(day.formatted(.dateTime.year().locale(english)))"
    }
}

/// The floating date pill (daily-date-pill.tsx): the month view's way in
/// for a mouse (a trackpad pinches in), then previous day, the day, next day.
private struct DatePill: View {
    let day: Date
    let openMonth: () -> Void
    @Environment(MacSession.self) private var session

    var body: some View {
        HStack(spacing: 6) {
            Button(action: openMonth) {
                KoreIcon(name: "Calendar", size: 14)
                    .foregroundStyle(MacTokens.textMuted)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Month view · pinch in")
            .padding(2)
            .background(Capsule().fill(MacTokens.surface))
            .overlay(Capsule().strokeBorder(MacTokens.border))
            .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
            PeriodPill(label: day.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))),
                       labelHelp: "Jump to today  ⌘D", onLabel: { session.go(.today) },
                       previousHelp: "Previous day  ⌥⌘←", nextHelp: "Next day  ⌥⌘→",
                       onPrevious: { step(-1) }, onNext: { step(1) })
        }
    }

    private func step(_ days: Int) {
        let next = Calendar.current.date(byAdding: .day, value: days, to: day) ?? day
        session.go(Calendar.current.isDateInToday(next) ? .today : .day(next))
    }
}
