import Foundation
import Sparkle

/// Updates arrive on their own, as Tauri's updater does (Settings > About >
/// "Install updates automatically", on by default): Sparkle checks the
/// appcast the DMG workflow publishes, downloads in the background and
/// installs when the app quits, so the next launch opens the new version.
///
/// Only a signed DMG build carries the EdDSA public key (the workflow writes
/// `SUPublicEDKey` into Info.plist), so CI and local builds never start the
/// updater.
@MainActor
@Observable
final class Updates {
    static let shared = Updates()

    private let controller: SPUStandardUpdaterController?

    private init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        controller = key.isEmpty ? nil : SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    /// Whether this build can update itself at all.
    var available: Bool { controller != nil }

    /// Download and install without asking; off means Kore asks first.
    var installsAutomatically: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set {
            controller?.updater.automaticallyChecksForUpdates = true
            controller?.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    func check() { controller?.checkForUpdates(nil) }
}
