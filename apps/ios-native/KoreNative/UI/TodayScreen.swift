import SwiftUI

/// Today: the day's daily note, in the same file the Mac app and Obsidian
/// use. The file is born with the first keystroke, never on open, so browsing
/// days leaves no empty notes behind (Kore's rule).
struct TodayScreen: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        let path = store.daily.path(for: day)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Tokens.space3) {
                Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.inter(Tokens.subjectSize, .bold))
                    .kerning(-0.02 * Tokens.subjectSize)
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    // Snaps: numericText or a crossfade between two different
                    // dates left both titles overlapping mid-way.
                    .contentTransition(.identity)
                WeekStrip(selected: $day) { store.exists(store.daily.path(for: $0)) }
                    .id(store.revision)
            }
            .padding(.horizontal, Tokens.space5)
            .padding(.bottom, Tokens.space2)

            NoteEditor(path: path, vault: store.vault, placeholder: "Write about your day", onOpenLink: { openNote(link: $0, in: store) }, suggest: { store.suggestions(for: $0) }, onSaved: { text, _ in
                store.didSave(path: path, text: text)
            })
            .id(path)
            // The page swaps at once while the day selection slides: a
            // crossfade between two days' text read as a smudge.
            .transition(.identity)
        }
        .background(Color(token: Tokens.surface))
        .toolbar {
            let onToday = Calendar.current.isDateInToday(day)
            // Always present, hidden on today: adding the bar only when away
            // from today pushed the whole page down by its height.
            ToolbarItem(placement: .topBarTrailing) {
                Button("Today") {
                    withAnimation(.snappy) { day = Calendar.current.startOfDay(for: .now) }
                }
                .font(.inter(15, .semibold))
                .opacity(onToday ? 0 : 1)
                .disabled(onToday)
                .accessibilityHidden(onToday)
            }
            // No empty glass pill while the button is hidden.
            .sharedBackgroundVisibility(onToday ? .hidden : .automatic)
        }
        .navigationDestination(for: NoteSummary.self) { NoteEditorScreen(note: $0).id($0.path) }
        .sensoryFeedback(.selection, trigger: day)
        .onAppear { Perf.shared.end("today_open") }
    }
}

/// Seven days around the selected one; swipe for the previous or next week.
/// Selected is a solid accent circle that slides between days, today the accent ink,
/// a dot marks a day with a note.
struct WeekStrip: View {
    @Binding var selected: Date
    let hasNote: (Date) -> Bool
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .weekOfYear, for: selected)?.start ?? selected
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                let isSelected = calendar.isDate(day, inSameDayAs: selected)
                let isToday = calendar.isDateInToday(day)
                Button {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy) { selected = day }
                } label: {
                    VStack(spacing: Tokens.space1) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.inter(12, .medium))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                        Text(day.formatted(.dateTime.day()))
                            .font(.inter(16, isSelected || isToday ? .semibold : .regular))
                            .foregroundStyle(Color(token: isSelected ? Tokens.textOnAccent : isToday ? Tokens.accent : Tokens.text))
                            .contentTransition(.numericText())
                            .frame(width: 36, height: 36)
                            .background {
                                // One accent circle that slides from day to day. Not
                                // glass: inside a GlassEffectContainer the glass is
                                // drawn above the label and hid the day number.
                                if isSelected {
                                    Circle()
                                        .fill(Color(token: Tokens.accentFill))
                                        .matchedGeometryEffect(id: "selection", in: selection)
                                }
                            }
                        Circle()
                            .fill(Color(token: hasNote(day) ? Tokens.textMuted : .clear))
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .gesture(
            DragGesture(minimumDistance: 24).onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let weeks = value.translation.width < 0 ? 1 : -1
                if let next = calendar.date(byAdding: .weekOfYear, value: weeks, to: selected) {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy) { selected = next }
                }
            }
        )
    }
}
