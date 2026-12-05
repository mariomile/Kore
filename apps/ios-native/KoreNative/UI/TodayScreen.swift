import SwiftUI

/// Daily: the day's daily note, in the same file the Mac app and Obsidian
/// use, laid out like Kore's iPhone Daily (mobile/screens/daily.tsx): the
/// month as the title, settings on the left, the week number on the right,
/// the week strip, then the day in the accent above its page. The file is
/// born with the first keystroke, never on open, so browsing days leaves no
/// empty notes behind (Kore's rule).
/// A request from outside (the Daily tab's long-press menu) to show a day.
struct DayJump: Equatable {
    let id = UUID()
    let day: Date
}

struct TodayScreen: View {
    /// Bumped from outside (New, Daily) to come back to today.
    var toToday = 0
    var jump: DayJump? = nil
    @Environment(VaultStore.self) private var store
    @Environment(\.openNote) private var openNote
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var showSettings = false
    @State private var showMonth = false
    @State private var calendar = DayCalendar()

    var body: some View {
        let path = store.daily.path(for: day)
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Tokens.space4)
            WeekStrip(selected: $day) { store.exists(store.daily.path(for: $0)) }
                .id(store.revision)
                .padding(.horizontal, Tokens.space3)
                .padding(.top, Tokens.space2)

            Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(.inter(30, .bold))
                .kerning(-0.02 * 30)
                .foregroundStyle(Color(token: Tokens.accent))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // Snaps: a crossfade between two dates left both titles
                // overlapping mid-way.
                .contentTransition(.identity)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Tokens.space5)
                .padding(.top, Tokens.space6)
                .padding(.bottom, Tokens.space2)
                .contentShape(Rectangle())
                // Swipe the day's title for the day before or after, as
                // Kore's day carousel does.
                .gesture(DragGesture(minimumDistance: 24).onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    move(days: value.translation.width < 0 ? 1 : -1)
                })

            DayEventsStrip(day: day, calendar: calendar) { meeting in
                store.noteChangedOnDisk(meeting)
                if let note = store.vault.summary(of: meeting) { openNote(note) }
            }
            .padding(.bottom, Tokens.space1)

            NoteEditor(path: path, vault: store.vault, placeholder: "Write about your day", background: Tokens.surfaceApp, onOpenLink: { openNote(link: $0, in: store) }, suggest: { store.suggestions(for: $0) }, onSwipe: { move(days: $0) }, onSaved: { text, _ in
                store.didSave(path: path, text: text)
            })
            .id(path)
            // The page swaps at once while the day selection slides: a
            // crossfade between two days' text read as a smudge.
            .transition(.identity)
        }
        .background(Color(token: Tokens.surfaceApp))
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: NoteSummary.self) { NoteEditorScreen(note: $0).id($0.path) }
        .sensoryFeedback(.selection, trigger: day)
        .sheet(isPresented: $showSettings) { SettingsSheet() }
        .sheet(isPresented: $showMonth) {
            MonthPicker(day: $day)
        }
        .onChange(of: jump) { _, request in
            guard let request else { return }
            withAnimation(.snappy) { day = Calendar.current.startOfDay(for: request.day) }
        }
        .onChange(of: toToday) { _, _ in
            withAnimation(.snappy) { day = Calendar.current.startOfDay(for: .now) }
        }
        .onAppear { Perf.shared.end("today_open") }
    }

    private var header: some View {
        let week = Calendar(identifier: .iso8601).component(.weekOfYear, from: day)
        let onToday = Calendar.current.isDateInToday(day)
        return ZStack {
            Button { showMonth = true } label: {
                HStack(spacing: Tokens.space1) {
                    Text(day.formatted(.dateTime.month(.wide).year()))
                        .font(.inter(19, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                        .contentTransition(.identity)
                    KoreIcon(name: "ChevronDown", size: 16)
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pick a day, \(day.formatted(.dateTime.month(.wide).year()))")

            HStack {
                Button { showSettings = true } label: {
                    KoreIcon(name: "Settings", size: 22)
                        .foregroundStyle(Color(token: Tokens.text))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color(token: Tokens.surfaceActive)))
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Settings")
                Spacer()
                // The week, Kore's W pill; away from today it brings you back.
                Button {
                    withAnimation(.snappy) { day = Calendar.current.startOfDay(for: .now) }
                } label: {
                    Text(onToday ? "W\(week)" : "Today")
                        .font(.inter(15, .semibold))
                        .foregroundStyle(Color(token: onToday ? Tokens.text : Tokens.accent))
                        .contentTransition(.opacity)
                        .padding(.horizontal, Tokens.space3)
                        .frame(minWidth: 44, minHeight: 36)
                        .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .disabled(onToday)
                .accessibilityLabel(onToday ? "Week \(week)" : "Back to today")
            }
        }
    }

    private func move(days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day) else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy) { day = next }
    }
}

/// The month title's picker: Apple's calendar in Kore's accent.
private struct MonthPicker: View {
    @Binding var day: Date
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DatePicker("Day", selection: Binding(get: { day }, set: { picked in
            day = Calendar.current.startOfDay(for: picked)
            dismiss()
        }), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .tint(Color(token: Tokens.accent))
            .padding(Tokens.space4)
            .presentationDetents([.medium])
            .presentationBackground(Color(token: Tokens.surfaceApp))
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
