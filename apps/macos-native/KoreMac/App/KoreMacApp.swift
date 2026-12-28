import AppKit
import CoreText
import SwiftUI

@main
enum KoreMacLaunch {
    @MainActor static func main() {
        // AppKit selects its update cycle before SwiftUI creates the app.
        // Registered defaults don't persist or override an explicit choice.
        UserDefaults.standard.register(defaults: defaults(for: ProcessInfo.processInfo.operatingSystemVersion))
        KoreMacApp.main()
    }

    // On 27.0 the update cycle delayed queued wheel events by most of a
    // refresh interval. Recheck before extending this undocumented workaround.
    static func defaults(for version: OperatingSystemVersion) -> [String: Bool] {
        guard version.majorVersion == 27, version.minorVersion == 0 else { return [:] }
        return ["NSApplicationUpdateCycleEnabled": false]
    }
}

/// Kore Native for Mac. One window per vault, a sidebar, the page in tabs
/// and split panes, as the Tauri Mac app lays them out; the menu bar carries
/// every command with the Tauri shortcuts.
struct KoreMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var session: MacSession

    init() {
        SpeedRecorder.shared.launched()
        // Before anything reads a setting: older builds' choices move to
        // today's keys first, so the Kore app's never take their place.
        MacAppearance.migrateDateKeys()
        MacLook.migrate()
        let imported = TauriSettingsImport.runOnce()
        let session = MacSession()
        if let imported, imported.total > 0 { session.notify(TauriSettingsImport.notice(imported), seconds: 10) }
        _session = State(initialValue: session)
    }

    var body: some Scene {
        WindowGroup("Kore", id: "main") {
            RootView()
                .environment(session)
                .frame(minWidth: 760, minHeight: 480)
                .onOpenURL { session.handle($0) }
                // A link or a file opened in Kore comes to the window there
                // is: left alone, macOS makes a second one for it.
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .windowStyle(.hiddenTitleBar)
        // The sunken ground drags the window, as Tauri's drag regions do.
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 1280, height: 820)
        .commands { KoreCommands(session: session) }

        // A note in a window of its own (note-action-commands' open in new window).
        WindowGroup("Note", id: "note", for: String.self) { $path in
            NoteWindow(path: $path).environment(session)
                .handlesExternalEvents(preferring: [], allowing: [])
        }
        .handlesExternalEvents(matching: [])
        .defaultSize(width: 760, height: 820)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        print("[kore-mac] start \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] ?? "?")) macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        Fonts.register()
        MacAppearance.applyTheme()
        MacReminders.install()
        SpellingGuesses.hold()
        _ = McpServers.shared
    }

    private let services = KoreServices()
    private var statusItem: NSStatusItem?

    // Keep the template image stable. With MenuBarExtra, drawing the status
    // item for another appearance can set the image again during that draw.
    @MainActor static func makeStatusItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // A copy, since the named image is shared: `-s` art is drawn for less than 20 points.
        let icon = NSImage(named: "NotePlus-s")?.copy() as? NSImage
        icon?.size = NSSize(width: 18, height: 18)
        item.button?.image = icon
        item.button?.setAccessibilityLabel("Kore")
        item.menu = NSMenu([
            .button("Quick Entry") { QuickEntry.shared.show() },
            .button("New Note") { MacSession.current?.newNote(); NSApp.activate() },
            .button("Today") { MacSession.current?.go(.today); NSApp.activate() },
            .divider,
            .button("Open Kore") { NSApp.activate() },
        ])
        return item
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        sizeWindowIfAsked()
        _ = Updates.shared
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        statusItem = Self.makeStatusItem()
        QuickEntry.shared.registerHotKey()
        SwipeNavigation.install()
        CloseKey.install()
        FrameMeter.shared.install()
        MainThreadWatch.shared.install()
        MotionProbe.start()
        SystemReports.shared.start()
        KoreLinks.claimOnce()
        Task.detached(priority: .utility) { SentFile.clear() }
    }

    private var sizing: NSObjectProtocol?

    /// `-KoreWindowSize 760x520` (the layout flow): the main window at that
    /// size, once, whatever size it was left at. Never on in normal use.
    private func sizeWindowIfAsked() {
        let sides = (UserDefaults.standard.string(forKey: "KoreWindowSize") ?? "").split(separator: "x").compactMap { Double($0) }
        guard sides.count == 2 else { return }
        let size = CGSize(width: sides[0], height: sides[1])
        sizing = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let sizing = self.sizing, let window = note.object as? NSWindow,
                      window.identifier?.rawValue.hasPrefix("main") == true, let screen = window.screen?.visibleFrame else { return }
                NotificationCenter.default.removeObserver(sizing)
                self.sizing = nil
                window.setFrame(CGRect(x: screen.minX, y: screen.maxY - size.height, width: size.width, height: size.height), display: true)
            }
        }
    }

    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        SpotlightOpen.handle(userActivity)
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Into its note first, whose save this then waits for.
        PropertyDraft.open?.write()
        EditorSession.saveAll()
        SpeedRecorder.shared.flush()
        MacSession.current?.flushTabs()
        SentFile.clear()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The launch's two times, once each: the first window drawn, and its notes listed.
@MainActor
enum LaunchTimes {
    private static var done: Set<String> = []

    static func window() { record("launch_first_frame") }
    static func list() { record("launch_to_list") }

    private static func record(_ name: String) {
        guard done.insert(name).inserted else { return }
        ActionSignpost.afterCommit { Perf.shared.record(name, ms: ProcessInfo.msSinceStart()) }
    }
}

/// The Inter cuts ship in the bundle's Fonts folder (the iPhone's own files).
enum Fonts {
    static func register() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }
}

/// What the window shows: the vault, or the first-run chooser.
struct RootView: View {
    @Environment(MacSession.self) private var session
    /// Bumped when the accent, note size or width changes, so every page
    /// draws again with it.
    @State private var look = 0

    var body: some View {
        Group {
            if let store = session.store {
                MainWindow()
                    .environment(store)
                    .id("\(store.vaultID)#\(look)")
                    // Settings sits outside the tree a look change rebuilds:
                    // changing a setting redraws its page in place, never
                    // makes the card appear again (Mario 2026-12-15, "bounce").
                    .overlay {
                        if session.settingsBuilt {
                            SettingsSheet(look: look)
                                .environment(store)
                        }
                    }
                    // Dialogs over everything, Settings included (Add iPhone opens from it).
                    .overlay {
                        if let dialog = session.dialog {
                            KoreDialogLayer(item: dialog).id(dialog.id).transition(KoreDialogTransition())
                                .environment(store)
                        }
                    }
                    .animation(MacTokens.smooth, value: session.dialog?.id)
            } else {
                VaultChooser()
            }
        }
        .background(MacTokens.surface)
        .onAppear { LaunchTimes.window() }
        .onChange(of: session.keysAreCovered) { _, covered in
            // Escape closed nothing while the note under Settings still had the keys.
            MacSession.find(PaneArea.self, in: NSApp.mainWindow?.contentView)?.holdKeys(covered)
        }
        .onChange(of: session.store?.loaded, initial: true) { _, loaded in if loaded == true { LaunchTimes.list() } }
        .task { await session.snapshotIfAsked() }
        .task { await Bench.runIfAsked(session) }
        .onReceive(NotificationCenter.default.publisher(for: .koreAppearanceChanged)) { _ in ActionSignpost.begin("lookChange"); look += 1 }
    }
}


/// Due-task reminders on the Mac: the shared scheduler, off until Settings
/// > Writing > Tasks turns it on (Tauri's `taskReminders`, false by default).
enum MacReminders {
    /// Kore's own setting name, the one the shared DatePrefs reads.
    static let key = DatePrefs.taskRemindersKey

    static func install() {
        let d = UserDefaults.standard
        if d.object(forKey: "kore.mac.taskReminders") != nil {
            if d.object(forKey: key) == nil { d.set(d.bool(forKey: "kore.mac.taskReminders"), forKey: key) }
            d.removeObject(forKey: "kore.mac.taskReminders")
        }
        TaskReminders.install()
    }
}

/// A note on its own: the editor, nothing around it. Links still open in
/// the main window, where the vault's pages are.
struct NoteWindow: View {
    /// The window's own value, which goes on with the note when it moves.
    @Binding var path: String?
    @Environment(MacSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var visibility = PageVisibility(front: true)

    var body: some View {
        if let store = session.store, let path, !path.isEmpty {
            NotePage(path: path)
                // An editor is of one path for good.
                .id(path)
                .onChange(of: session.departures) { before, now in
                    guard let page = MacRoute.note(path).after(now.dropFirst(before.count)) else { return dismiss() }
                    if page.path != path { self.path = page.path }
                }
                .overlay(alignment: .topTrailing) { NoteFindCorner() }
                .environment(\.pageVisibility, visibility)
                .environment(store)
                .frame(minWidth: 480, minHeight: 360)
                .background(MacTokens.surface)
                .navigationTitle(store.note(at: path)?.displayTitle ?? (path as NSString).lastPathComponent)
        } else {
            EmptyState(icon: "Note", title: "No note", detail: "Open a vault first.")
        }
    }
}
