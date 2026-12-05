import SwiftUI

@main
struct KoreNativeApp: App {
    @State private var store: VaultStore
    /// Kore Cloud sync, idle until this iPhone is connected.
    @State private var cloud: KoreCloudSync
    /// A `korenative://pair?…` link that opened the app.
    @State private var pairLink: PairLink?
    @State private var allPath: [NoteSummary] = []
    @State private var dailyPath: [NoteSummary] = []
    @State private var tasksPath: [NoteSummary] = []
    @State private var reportedLaunch = false
    /// Timings sheet, for the bench harness: `korenative://perf`.
    @State private var showPerf = false
    @State private var showCapture = false
    @State private var showChat = false
    @State private var tab = AppTab.daily
    /// Bumped by New, Daily: brings the Daily tab back to today.
    @State private var toToday = 0
    @State private var inbox = IntentInbox.shared
    @State private var keyboard = KeyboardWatch()

    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = VaultStore()
        _store = State(initialValue: store)
        _cloud = State(initialValue: KoreCloudSync(store: store))
        VaultChangeSignal.observe(Self.applyOutsideChanges)
    }

    struct PairLink: Identifiable { let url: String; var id: String { url } }

    /// An intent wrote notes, maybe in the widget's process: tell the open
    /// editor and the lists, as for a write made here.
    private static func applyOutsideChanges() {
        for path in VaultChangeSignal.drain() {
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        }
    }

    var body: some Scene {
        WindowGroup {
            // Kore's layout: three stacks kept alive under one floating bar,
            // so each tab keeps its place, as in the Kore iPhone app.
            ZStack {
                stack(.daily, path: $dailyPath) { TodayScreen(toToday: toToday) }
                stack(.all, path: $allPath) { NoteListScreen(path: $allPath) }
                stack(.tasks, path: $tasksPath) { TasksScreen() }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !keyboard.visible {
                    KoreTabBar(tab: $tab, reselect: popToRoot, chat: { showChat = true }, new: { showCapture = true })
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: keyboard.visible)
            .background(Color(token: Tokens.surfaceApp))
            .sheet(isPresented: $showPerf) {
                NavigationStack { PerfSheet(source: store.source, count: store.notes.count) }
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showCapture) {
                CaptureSheet(daily: {
                    tab = .daily
                    dailyPath = []
                    toToday += 1
                }, note: openNewNote)
            }
            .fullScreenCover(isPresented: $showChat) {
                ChatScreen(openNote: { path in
                    showChat = false
                    openNote(at: path)
                })
                .environment(store)
                .environment(cloud)
            }
            .sheet(item: $pairLink) { link in
                NavigationStack { CloudSettingsView(link: link.url) }
            }
            .tint(Color(token: Tokens.accent))
            .environment(store)
            .environment(cloud)
            .task {
                await store.load()
                store.onLocalChange = { [cloud] in cloud.localChanged() }
                cloud.resume()
                guard !reportedLaunch else { return }
                reportedLaunch = true
                // The list is on screen on the next runloop turn.
                DispatchQueue.main.async {
                    Perf.shared.record("launch_to_list", ms: Perf.msSinceProcessStart())
                    print(String(format: "[kore-native] footprint_mb %.1f", Perf.footprintMB()))
                }
            }
            .onOpenURL(perform: open)
            // Open Note: Siri, a Shortcut, or a Kore note tapped in Spotlight.
            .onChange(of: inbox.openPath) { _, target in
                guard let target, store.loaded else { return }
                inbox.openPath = nil
                openNote(at: target)
            }
            // The Add to Today control, or the widget's +: the sheet reads
            // and clears the flag when it opens.
            .onChange(of: inbox.captureTask) { _, pending in
                if pending { showCapture = true }
            }
            .onChange(of: inbox.search) { _, words in
                guard words != nil else { return }
                tab = .all
                allPath = []
            }
            // A "New Note" Shortcut opened the app: land on a fresh note.
            .onChange(of: inbox.newNote) { _, pending in
                guard pending, store.loaded else { return }
                openNewNote()
            }
            .onReceive(NotificationCenter.default.publisher(for: .koreNoteChangedOnDisk)) { note in
                if let path = note.object as? String { store.noteChangedOnDisk(path) }
            }

            // Pings miss a suspended app: catch up on what the widget did.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Self.applyOutsideChanges() }
                guard store.loaded else { return }
                if phase == .active { cloud.resume() } else if phase == .background { cloud.suspend() }
            }
            .onChange(of: store.loaded) { _, loaded in
                guard loaded else { return }
                if inbox.newNote { openNewNote() }
                if inbox.captureTask { showCapture = true }
                if let target = inbox.openPath { inbox.openPath = nil; openNote(at: target) }
            }
        }
    }

    /// One tab's navigation stack: on screen only while its tab is, alive always.
    private func stack(_ item: AppTab, path: Binding<[NoteSummary]>, @ViewBuilder root: () -> some View) -> some View {
        NavigationStack(path: path) { root() }
            .environment(\.openNote, OpenNoteAction { path.wrappedValue.append($0) })
            .opacity(tab == item ? 1 : 0)
            .allowsHitTesting(tab == item)
            .accessibilityHidden(tab != item)
    }

    /// Tapping the tab you are on goes back to its first screen.
    private func popToRoot(_ item: AppTab) {
        switch item {
        case .daily: dailyPath = []
        case .all: allPath = []
        case .tasks: tasksPath = []
        }
    }

    /// Opens a note by its vault path on the All notes tab, as a tap would.
    private func openNote(at target: String) {
        guard let note = store.notes.first(where: { $0.path == target }) ?? store.vault.summary(of: target) else { return }
        tab = .all
        allPath = []
        Perf.shared.begin("note_open")
        allPath.append(note)
    }

    private func openNewNote() {
        inbox.newNote = false
        guard let note = store.newNote() else { return }
        tab = .all
        allPath = [note]
    }

    /// Harness hooks: `korenative://open?path=<vault-relative path>` opens a note
    /// the way a tap does; `korenative://today`, `all`, `tasks` and `chat` show those screens; `korenative://pair?url=…&code=…` connects Kore Cloud; `korenative://report`
    /// prints the timing summary.
    private func open(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "open":
            guard let target = items.first(where: { $0.name == "path" })?.value else { return }
            openNote(at: target)
        case "today":
            Perf.shared.begin("today_open")
            tab = .daily
        case "tasks":
            Perf.shared.begin("tasks_open")
            tab = .tasks
        case "all":
            tab = .all
            allPath = []
        case "chat":
            showChat = true
        case "pair":
            // The same link twice (a double tap) must not restart a claim
            // whose one-time code is already spent.
            let link = PairLink(url: url.absoluteString)
            guard pairLink?.id != link.id else { return }
            // A sheet never shows over an open one: take down whatever is
            // presented (a note's sheets, Settings, Chat), then open Kore Cloud.
            let root = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
            if let root, root.presentedViewController != nil {
                root.dismiss(animated: true) { pairLink = link }
            } else {
                pairLink = link
            }
        case "capture":
            inbox.captureTask = true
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
