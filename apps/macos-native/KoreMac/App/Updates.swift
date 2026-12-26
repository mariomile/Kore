import Foundation
import Sparkle

/// Updates arrive on their own, as Tauri's updater does (Settings > About >
/// "Install updates automatically", on by default): Sparkle checks the
/// appcast the DMG workflow publishes and downloads in the background. No
/// window ever opens for it: the sidebar's update card shows the version that
/// is ready, What's new tells its story and restarts into it; untouched, it
/// installs when the app quits, so the next launch opens the new version.
///
/// Only a signed DMG build carries the EdDSA public key (the workflow writes
/// `SUPublicEDKey` into Info.plist), so CI and local builds never start the
/// updater.
@MainActor
@Observable
final class Updates {
    static let shared = Updates()

    enum Phase: Equatable {
        case idle
        /// A check the person asked for (Check now) is running.
        case checking
        /// The person's check found nothing newer.
        case upToDate
        case downloading(version: String, progress: Double?)
        /// Downloaded and waiting: restart now or it installs on quit.
        case ready(version: String)
        case installing
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// The coming version for the sidebar's card, and with the versions
    /// before it for What's new: the appcast item carries the changelog's
    /// newest sections and their pictures (scripts/whats-new.py writes them).
    private(set) var story: ReleaseStory?
    private(set) var coming: [Changelog.Release] = []

    private let updater: SPUUpdater?
    private let driver = Driver()

    private init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        guard !key.isEmpty else { updater = nil; return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: driver)
        self.updater = updater
        driver.owner = self
        do { try updater.start() } catch { phase = .failed(error.localizedDescription) }
    }

    /// Whether this build can update itself at all.
    var available: Bool { updater != nil }

    /// Download and install without asking; off means Kore checks but waits
    /// for Check now to download.
    var installsAutomatically: Bool {
        get { updater?.automaticallyDownloadsUpdates ?? false }
        set {
            updater?.automaticallyChecksForUpdates = true
            updater?.automaticallyDownloadsUpdates = newValue
        }
    }

    /// The version on its way, while it downloads or waits.
    var pendingVersion: String? {
        switch phase {
        case .downloading(let version, _), .ready(let version): version
        default: nil
        }
    }

    func check() {
        guard let updater, updater.canCheckForUpdates else { return }
        updater.checkForUpdates()
    }

    /// Install the downloaded version and open it now.
    func restart() {
        guard case .ready = phase else { return }
        if let install = driver.immediate {
            phase = .installing
            install()
        } else if let reply = driver.takeReply() {
            phase = .installing
            reply(.install)
        } else {
            // The choice went back to Sparkle (a later check): ask again and
            // answer at once.
            driver.installWhenReady = true
            check()
        }
    }

    // MARK: Sparkle's side

    fileprivate func set(_ next: Phase) { phase = next }

    fileprivate func found(_ item: SUAppcastItem) {
        let notes = item.itemDescription ?? ""
        story = ReleaseStory.parse(notes).first
        coming = Changelog.parse(notes)
    }

    /// Whether `version` is downloaded and waiting for a restart.
    func isReady(_ version: String) -> Bool { phase == .ready(version: version) }

    /// Sparkle's user driver with no window of its own: every step lands in
    /// `phase`, and the one choice (install now) waits for Restart now.
    @MainActor
    private final class Driver: NSObject, SPUUserDriver, SPUUpdaterDelegate {
        weak var owner: Updates?
        var installWhenReady = false
        /// Sparkle's own "install and relaunch now" for an update it
        /// downloaded on its own and would otherwise install on quit.
        private(set) var immediate: (() -> Void)?
        private var reply: ((SPUUserUpdateChoice) -> Void)?
        private var version = ""
        private var expected: UInt64 = 0
        private var received: UInt64 = 0
        private var userCheck = false

        func takeReply() -> ((SPUUserUpdateChoice) -> Void)? {
            defer { reply = nil }
            return reply
        }

        private func set(_ phase: Phase) { owner?.set(phase) }

        /// The first-run question is Settings' switch: checks are on, and
        /// downloads follow it (on by default).
        func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
            reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, automaticUpdateDownloading: NSNumber(value: true), sendSystemProfile: false))
        }

        func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
            userCheck = true
            set(.checking)
        }

        func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
            userCheck = false
            version = appcastItem.displayVersionString
            owner?.found(appcastItem)
            switch state.stage {
            case .notDownloaded:
                // Fetch it quietly; the button shows the download.
                set(.downloading(version: version, progress: nil))
                reply(.install)
            case .downloaded, .installing:
                if installWhenReady {
                    installWhenReady = false
                    set(.installing)
                    reply(.install)
                } else {
                    self.reply = reply
                    set(.ready(version: version))
                }
            @unknown default:
                self.reply = reply
                set(.ready(version: version))
            }
        }

        /// A background download finished: it installs on quit, and the
        /// sidebar button can install it now.
        func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
            version = item.displayVersionString
            owner?.found(item)
            immediate = immediateInstallHandler
            set(.ready(version: version))
            return true
        }

        func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
        func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

        func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
            set(userCheck ? .upToDate : .idle)
            userCheck = false
            acknowledgement()
        }

        func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
            // A quiet check that fails (offline) says nothing; one the
            // person asked for says why.
            set(userCheck ? .failed(error.localizedDescription) : .idle)
            userCheck = false
            acknowledgement()
        }

        func showDownloadInitiated(cancellation: @escaping () -> Void) {
            expected = 0
            received = 0
            set(.downloading(version: version, progress: nil))
        }

        func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
            expected = expectedContentLength
        }

        func showDownloadDidReceiveData(ofLength length: UInt64) {
            received += length
            guard expected > 0 else { return }
            set(.downloading(version: version, progress: min(1, Double(received) / Double(expected))))
        }

        func showDownloadDidStartExtractingUpdate() {
            set(.downloading(version: version, progress: 1))
        }

        func showExtractionReceivedProgress(_ progress: Double) {}

        func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
            if installWhenReady {
                installWhenReady = false
                set(.installing)
                reply(.install)
            } else {
                self.reply = reply
                set(.ready(version: version))
            }
        }

        func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
            set(.installing)
        }

        func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
            set(.idle)
            acknowledgement()
        }

        func showUpdateInFocus() {}

        func dismissUpdateInstallation() {
            reply = nil
            guard let owner else { return }
            // Ready stays ready (it installs on quit); a check's answer stays
            // for Settings to show; anything else ends.
            switch owner.phase {
            case .ready, .upToDate, .failed: return
            default: owner.set(.idle)
            }
        }
    }
}
