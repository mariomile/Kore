import SwiftUI

/// The daily note (Tauri's daily page, one day per page on the Mac): the
/// day as its title, a pill to step back and forward and back to Today, and
/// the day's note, written to the vault's daily folder on the first key.
struct DailyPage: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let path = store.daily.path(for: day)
        MacEditor(path: path, vault: store.vault, focus: Calendar.current.isDateInToday(day),
                  placeholder: "What's on your mind?",
                  header: DayHeader(day: day).environment(session),
                  onLink: { session.openLink($0) },
                  onSaved: { store.didSave(path: path, text: $0) },
                  onText: { text in session.livePath = path; session.liveText = text })
            .id(path)
            .navigationTitle(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
    }
}

struct DayHeader: View {
    let day: Date
    @Environment(MacSession.self) private var session

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.wide)))
                    .font(MacTokens.font(MacTokens.textSm, .medium))
                    .foregroundStyle(Calendar.current.isDateInToday(day) ? MacTokens.accent : MacTokens.textMuted)
                Text(day.formatted(.dateTime.month(.wide).day().year()))
                    .font(MacTokens.font(MacTokens.textSubject, .semibold))
                    .kerning(-0.02 * MacTokens.textSubject)
                    .foregroundStyle(MacTokens.text)
            }
            Spacer()
            HStack(spacing: 2) {
                step("ChevronLeft", "Previous day  ⌥⌘←", by: -1)
                Button("Today") { session.go(.today) }
                    .buttonStyle(.plain)
                    .font(MacTokens.font(MacTokens.textXs, .medium))
                    .foregroundStyle(Calendar.current.isDateInToday(day) ? MacTokens.textMuted : MacTokens.text)
                    .padding(.horizontal, MacTokens.space2)
                    .disabled(Calendar.current.isDateInToday(day))
                step("ChevronRight", "Next day  ⌥⌘→", by: 1)
            }
            .padding(2)
            .background(Capsule().fill(MacTokens.surfaceHover))
        }
        // The day's first heading sits a block below the date, not on it.
        .padding(.bottom, MacTokens.space5)
    }

    private func step(_ icon: String, _ help: String, by days: Int) -> some View {
        Button {
            let next = Calendar.current.date(byAdding: .day, value: days, to: day) ?? day
            session.go(Calendar.current.isDateInToday(next) ? .today : .day(next))
        } label: {
            KoreIcon(name: icon, size: 14)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 26, height: 24)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
