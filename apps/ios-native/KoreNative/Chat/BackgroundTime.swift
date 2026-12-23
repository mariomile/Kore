import Foundation
#if os(iOS)
import UIKit
#endif

/// The short time iOS grants work that is under way when the app leaves the
/// screen, held until `end`. A Mac app goes on by itself.
@MainActor
final class BackgroundTime {
    #if os(iOS)
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        // Out of time: iOS stops the app here unless this is given back now.
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
    #else
    init(_ name: String) {}
    func end() {}
    #endif
}
