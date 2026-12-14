import SwiftUI

/// Settings > Writing > Daily layout (Tauri's `dailyLayout`): one day per page,
/// or every day in one continuous page.
enum DailyLayoutPref: String, CaseIterable, Identifiable {
    case page, stream
    var id: String { rawValue }
    var label: String { self == .page ? "One day per page" : "Continuous" }
    var detail: String { self == .page ? "Each day opens on its own page." : "Scroll through every day on one page." }

    static let key = "kore.mac.dailyLayout"
    static var current: DailyLayoutPref { DailyLayoutPref(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .page }
}

/// The continuous daily page (daily-stream.tsx): days run past above, future
/// below, each one its own note under its date. A day becomes a file only on
/// its first key. Rows build as they scroll in, so a year of days costs
/// what is on screen.
struct DailyStream: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var focused: Date?
    @State private var days: [Date] = []

    /// Days back and ahead of today in the window.
    private static let past = 120
    private static let ahead = 14

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(days, id: \.self) { date in
                        DayRow(day: date)
                            .id(date)
                            .onAppear { if Calendar.current.isDate(date, inSameDayAs: day) { focused = date } }
                    }
                }
                .padding(.top, MacTokens.space8)
                .padding(.bottom, 240)
            }
            .scrollIndicators(.automatic)
            .onAppear {
                days = Self.window(around: Calendar.current.startOfDay(for: Date()))
                let target = Calendar.current.startOfDay(for: day)
                DispatchQueue.main.async { reader.scrollTo(target, anchor: .top) }
            }
            .onChange(of: day) { _, next in
                withAnimation(MacTokens.swift) { reader.scrollTo(Calendar.current.startOfDay(for: next), anchor: .top) }
            }
        }
        .overlay(alignment: .topTrailing) {
            DatePill(day: day) { session.showsMonth = true }
                .padding(.top, MacTokens.space3)
                .padding(.trailing, MacTokens.space5)
        }
        .overlay {
            if session.showsMonth {
                MonthZoom(origin: day) { session.showsMonth = false }
                    .transition(.scale(scale: 1.04).combined(with: .opacity))
            }
        }
        .animation(MacTokens.swift, value: session.showsMonth)
    }

    static func window(around today: Date) -> [Date] {
        (-past...ahead).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    /// One day of the stream: its date, then its note, as tall as its text.
    private struct DayRow: View {
        let day: Date
        @Environment(MacSession.self) private var session
        @Environment(VaultStore.self) private var store

        var body: some View {
            let path = store.daily.path(for: day)
            MacEditor(path: path, vault: store.vault, focus: false,
                      placeholder: Calendar.current.isDateInToday(day) ? "What's on your mind?" : "",
                      header: DayHeader(day: day),
                      onLink: { session.openLink($0) },
                      onSaved: { store.didSave(path: path, text: $0) },
                      onText: { text in session.livePath = path; session.liveText = text },
                      types: store.types,
                      onCreated: { store.noteChangedOnDisk($0) },
                      embedded: true)
                .id(path)
                .frame(maxWidth: .infinity)
        }
    }
}
