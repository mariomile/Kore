#if os(iOS)
import BackgroundTasks
import UIKit

/// Kore Cloud while the app is closed (Mario, 2026-12-13): one sync cycle
/// runs with what changed on the Mac and what is still to send. It is the
/// same engine with the same guards, and it deletes nothing: deletions wait
/// for the app. Three things wake the app: Kore Cloud's silent push, right
/// after another device or an agent writes; a share (`ShareWake`); and iOS's
/// own BGAppRefresh, at times it picks and at most every `interval`, for a
/// Worker that sends no push or a push iOS held back.
enum BackgroundSync {
    static let identifier = "app.kore.native.sync"
    /// The soonest iOS may wake the app again.
    static let interval: TimeInterval = 15 * 60
    /// iOS grants about 30 s; the cycle stops itself before that.
    static let timeLimit: Duration = .seconds(25)
    /// The part of it a share's wake gives to reading what was shared.
    private static let readLimit: Duration = .seconds(15)

    /// The open vault's session, which a wake syncs.
    @MainActor static weak var session: VaultSession?

    /// Before the app finishes launching (iOS's rule for BGTaskScheduler).
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { return task.setTaskCompleted(success: false) }
            handle(task)
        }
    }

    /// The next wake, or nil when there is no Kore Cloud to sync with.
    static func request(now: Date = .now, cloudOn: Bool) -> BGAppRefreshTaskRequest? {
        guard cloudOn else { return nil }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = now.addingTimeInterval(interval)
        return request
    }

    /// Whether Kore Cloud is on, going by the paired vault and not by its key:
    /// the Keychain can refuse the key while the iPhone is locked, which ends
    /// no pairing.
    @MainActor static var cloudOn: Bool { KoreCloudSync.pairedVaultID != nil }

    /// Asks for the next wake, or takes the asked one back once Kore Cloud is off.
    @MainActor static func schedule() {
        listenForPushes()
        guard let request = request(cloudOn: cloudOn) else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        do { try BGTaskScheduler.shared.submit(request) } catch { print("[kore-native] background sync not scheduled: \(error.localizedDescription)") }
    }

    /// Asks iOS for the APNs token while Kore Cloud is on. A silent push
    /// needs no permission from the user: it shows nothing. iOS answers in
    /// AppDelegate, with the same token most launches (sent only once).
    @MainActor static func listenForPushes() {
        guard cloudOn else { return }
        UIApplication.shared.registerForRemoteNotifications()
        AgentIsland.listen()
    }

    /// A silent push from Kore Cloud: one pull and flush in the time iOS
    /// gives a push (about 30 s), the same cycle as a BGAppRefresh wake.
    @MainActor static func wake(_ push: PushWake) async -> UIBackgroundFetchResult {
        var result = KoreCloudSync.WakeResult.failed
        let finished = await run(limit: timeLimit) {
            result = await session?.cloud.wake(push) ?? .failed
            return true
        }
        if !finished { result = .failed }
        print("[kore-native] silent push: \(result)")
        return fetchResult(result)
    }

    /// After a share, with Kore closed: what was shared goes into the vault
    /// with its whole content, then up to Kore Cloud.
    @MainActor static func takeShares() async {
        guard let session else { return }
        let finished = await run(limit: timeLimit) {
            await session.opening?.value
            guard session.phase == .ready else { return false }
            // A page slow to answer must not keep the share off Kore Cloud:
            // what is left of it comes with the next pass.
            _ = await run(limit: readLimit) { await ShareArrivals.take(into: session.store.vault); return true }
            return await session.cloud.refreshInBackground()
        }
        print("[kore-native] share wake: \(finished ? "synced" : "not synced")")
    }

    /// What iOS is told a wake came to: it weighs future pushes by it.
    static func fetchResult(_ result: KoreCloudSync.WakeResult) -> UIBackgroundFetchResult {
        switch result {
        case .nothingNew: .noData
        case .synced: .newData
        case .failed: .failed
        }
    }

    private static func handle(_ task: BGAppRefreshTask) {
        let work = Task { @MainActor in
            schedule()
            let finished = await run(limit: timeLimit) { await session?.cloud.refreshInBackground() ?? false }
            task.setTaskCompleted(success: finished)
        }
        task.expirationHandler = { work.cancel() }
    }

    /// `body`, cancelled once `limit` has passed or when the caller is
    /// cancelled (iOS took the time back): false unless it finished in time.
    static func run(limit: Duration, _ body: @escaping @MainActor () async -> Bool) async -> Bool {
        let work = Task { @MainActor in await body() }
        let timer = Task {
            try? await Task.sleep(for: limit)
            work.cancel()
        }
        let finished = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        timer.cancel()
        return finished && !work.isCancelled
    }
}
#endif
