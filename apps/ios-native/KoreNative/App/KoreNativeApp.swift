import CoreSpotlight
import SwiftUI

@main
struct KoreNativeApp: App {
    @State private var store = VaultStore()
    @State private var path: [NoteSummary] = []
    @State private var todayPath: [NoteSummary] = []
    @State private var tasksPath: [NoteSummary] = []
    @State private var searchPath: [NoteSummary] = []
    @State private var searchQuery = ""
    @State private var reportedLaunch = false
    /// Timings sheet, for the bench harness: `korenative://perf`.
    @State private var showPerf = false
    @State private var tab = AppTab.today
    @State private var inbox = IntentInbox.shared

    enum AppTab: Hashable { case today, tasks, notes, search }

    var body: some Scene {
        WindowGroup {
            // iOS 26+ tab bar on Liquid Glass; it shrinks away while scrolling a note.
            TabView(selection: $tab) {
                Tab("Today", systemImage: "sun.max", value: AppTab.today) {
                    NavigationStack(path: $todayPath) { TodayScreen() }
                        .environment(\.openNote, OpenNoteAction { todayPath.append($0) })
                }
                Tab("Tasks", systemImage: "checklist", value: AppTab.tasks) {
                    NavigationStack(path: $tasksPath) { TasksScreen() }
                        .environment(\.openNote, OpenNoteAction { tasksPath.append($0) })
                }
                Tab("Notes", systemImage: "doc.text", value: AppTab.notes) {
                    NavigationStack(path: $path) { NoteListScreen(path: $path) }
                        .environment(\.openNote, OpenNoteAction { path.append($0) })
                }
                // iOS 26+: the search role sets it apart as a glass button at the bar's end.
                Tab(value: AppTab.search, role: .search) {
                    NavigationStack(path: $searchPath) { SearchScreen(path: $searchPath, query: $searchQuery) }
                        .environment(\.openNote, OpenNoteAction { searchPath.append($0) })
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .sheet(isPresented: $showPerf) { PerfSheet(source: store.source, count: store.notes.count) }
            .tint(Color(token: Tokens.accent))
            .environment(store)
            .task {
                await store.load()
                guard !reportedLaunch else { return }
                reportedLaunch = true
                // The list is on screen on the next runloop turn.
                DispatchQueue.main.async {
                    Perf.shared.record("launch_to_list", ms: Perf.msSinceProcessStart())
                    print(String(format: "[kore-native] footprint_mb %.1f", Perf.footprintMB()))
                }
            }
            .onOpenURL(perform: open)
            // A Kore note tapped in the iPhone's Spotlight search.
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                if let target = SpotlightIndex.path(from: activity) { openNote(at: target) }
            }
            // A "New Note" Shortcut opened the app: land on a fresh note.
            .onChange(of: inbox.newNote) { _, pending in
                guard pending, store.loaded else { return }
                openNewNote()
            }
            .onReceive(NotificationCenter.default.publisher(for: .koreNoteChangedOnDisk)) { note in
                if let path = note.object as? String { store.noteChangedOnDisk(path) }
            }
            .onChange(of: store.loaded) { _, loaded in
                if loaded, inbox.newNote { openNewNote() }
            }
        }
    }

    /// Opens a note by its vault path on the Notes tab, as a tap would.
    private func openNote(at target: String) {
        guard let note = store.notes.first(where: { $0.path == target }) else { return }
        tab = .notes
        path = []
        Perf.shared.begin("note_open")
        path.append(note)
    }

    private func openNewNote() {
        inbox.newNote = false
        guard let note = store.newNote() else { return }
        tab = .notes
        path = [note]
    }

    /// Harness hooks: `korenative://open?path=<vault-relative path>` opens a note
    /// the way a tap does; `korenative://today` shows Today; `korenative://tasks` shows Tasks; `korenative://report`
    /// prints the timing summary.
    private func open(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "open":
            guard let target = items.first(where: { $0.name == "path" })?.value else { return }
            openNote(at: target)
        case "today":
            Perf.shared.begin("today_open")
            tab = .today
        case "tasks":
            Perf.shared.begin("tasks_open")
            tab = .tasks
        case "perf":
            showPerf = true
        case "report":
            for row in Perf.shared.summary() {
                print(String(format: "[kore-native] summary %@ n=%d median=%.2f p95=%.2f", row.name, row.count, row.median, row.p95))
            }
            print(String(format: "[kore-native] footprint_mb %.1f", Perf.footprintMB()))
        default:
            break
        }
    }
}
