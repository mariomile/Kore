import SwiftUI

/// Settings > Writing > Daily layout (Tauri's `dailyLayout`): one day per page,
/// or every day in one continuous page.
enum DailyLayoutPref: String, CaseIterable, Identifiable {
    case page, stream
    var id: String { rawValue }
    var label: String { self == .page ? "One day per page" : "Continuous" }
    var detail: String { self == .page ? "Move between days with ‹ ›" : "Every day in one scroll" }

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
    @Environment(\.pageVisibility) private var visibility
    @Environment(VaultStore.self) private var store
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
                    }
                }
                .padding(.top, MacTokens.space8)
                .padding(.bottom, 240)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.automatic)
            .onAppear {
                days = Self.window(around: Calendar.current.startOfDay(for: Date()))
                let target = Calendar.current.startOfDay(for: day)
                DispatchQueue.main.async { reader.scrollTo(target, anchor: .top) }
            }
            .onChange(of: day) { _, next in
                session.streamPath = nil
                withAnimation(MacTokens.smooth) { reader.scrollTo(Calendar.current.startOfDay(for: next), anchor: .top) }
            }
        }
        .safeAreaInset(edge: .top, alignment: .trailing, spacing: 0) {
            DatePill(day: day) { session.showsMonth = true }
                .frame(height: MacTokens.titleBar)
                .padding(.trailing, visibility.split ? MacTokens.space5 : PaneCorner.room)
        }
        .overlay { MonthOverlay(day: day) }
    }

    static func window(around today: Date) -> [Date] {
        (-past...ahead).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    /// One day of the stream: its date, then its note, as tall as its text.
    private struct DayRow: View {
        let day: Date
        @Environment(MacSession.self) private var session
        @Environment(VaultStore.self) private var store
        @State private var handle = EditorHandle()

        var body: some View {
            let path = store.daily.path(for: day)
            MacEditor(path: path, vault: store.vault, focus: false,
                      placeholder: Calendar.current.isDateInToday(day) ? "What's on your mind?" : "",
                      header: DayHeader(day: day).environment(session).environment(store),
                      onLink: { session.openLink($0) },
                      onSaved: { store.didSave(path: path, text: $0) },
                      onText: { text in session.setLive(path, text, handle) },
                      handle: handle,
                      types: store.types,
                      onCreated: { store.noteChangedOnDisk($0) },
                      onFocus: { session.streamPath = path },
                      embedded: true)
                .id(path)
                .frame(maxWidth: .infinity)
        }
    }
}
