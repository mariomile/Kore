import SwiftUI

@main
struct KoreNativeApp: App {
    @StateObject private var store = VaultStore()
    @State private var path: [NoteSummary] = []
    @State private var reportedLaunch = false

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                NoteListScreen(path: $path)
                    .navigationDestination(for: NoteSummary.self) { note in
                        NoteEditorScreen(note: note)
                    }
            }
            .tint(Color(token: Tokens.accent))
            .environmentObject(store)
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
        }
    }

    /// Harness hooks: `korenative://open?path=<vault-relative path>` opens a note
    /// the way a tap does; `korenative://report` prints the timing summary.
    private func open(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "open":
            guard let target = items.first(where: { $0.name == "path" })?.value,
                  let note = store.notes.first(where: { $0.path == target }) else { return }
            path = []
            Perf.shared.begin("note_open")
            path.append(note)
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
