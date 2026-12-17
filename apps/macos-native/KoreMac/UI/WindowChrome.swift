import AppKit
import Observation

/// Whether the main window is in full screen, where macOS hides the traffic
/// lights: the chrome that clears them then takes the window's edge back
/// (Tauri's useMacosTrafficLightInset).
@MainActor @Observable
final class WindowChrome {
    static let shared = WindowChrome()

    private(set) var fullScreen = false
    @ObservationIgnored private var watchers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        for (name, value) in [(NSWindow.didEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, false)] {
            watchers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // Only the main window: a note window's full screen leaves this one's lights.
                guard (note.object as? NSWindow)?.identifier?.rawValue.hasPrefix("main") ?? true else { return }
                MainActor.assumeIsolated { self?.fullScreen = value }
            })
        }
    }
}
