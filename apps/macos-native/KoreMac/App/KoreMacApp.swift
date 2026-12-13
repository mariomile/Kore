import AppKit
import CoreText
import SwiftUI

/// Kore Native for Mac. One window per vault, a sidebar, the page in tabs,
/// and the context rail, as the Tauri Mac app lays them out; the menu bar carries
/// every command with the Tauri shortcuts.
@main
struct KoreMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var session = MacSession()

    var body: some Scene {
        WindowGroup("Kore", id: "main") {
            RootView()
                .environment(session)
                .frame(minWidth: 760, minHeight: 480)
                .onOpenURL { session.handle($0) }
        }
        .windowStyle(.hiddenTitleBar)
        // The sunken ground drags the window, as Tauri's drag regions do.
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 1280, height: 820)
        .commands { KoreCommands(session: session) }

        Settings {
            MacSettings()
                .environment(session)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        Fonts.register()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = Updates.shared
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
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

    var body: some View {
        Group {
            if let store = session.store {
                MainWindow()
                    .environment(store)
                    .id(store.vaultID)
            } else {
                VaultChooser()
            }
        }
        .background(MacTokens.surface)
        .task { await session.snapshotIfAsked() }
        .task { await Bench.runIfAsked(session) }
    }
}
