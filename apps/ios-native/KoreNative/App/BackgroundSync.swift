#if os(iOS)
import BackgroundTasks
import Foundation

/// Kore Cloud while the app is closed (Mario, 2026-12-13): iOS wakes the
/// app now and then, at times it picks, and one sync cycle runs with what
/// changed on the Mac and what is still to send. It is the same engine with
/// the same guards, and it deletes nothing: deletions wait for the app.
/// No push from Kore Cloud wakes it; iOS decides when, at most every
/// `interval`.
enum BackgroundSync {
    static let identifier = "app.kore.native.sync"
    /// The soonest iOS may wake the app again.
    static let interval: TimeInterval = 15 * 60
    /// iOS grants about 30 s; the cycle stops itself before that.
    static let timeLimit: Duration = .seconds(25)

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

    /// Asks for the next wake, or takes the asked one back once Kore Cloud is off.
    @MainActor static func schedule() {
        guard let request = request(cloudOn: KoreCloudSync.isOn) else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        do { try BGTaskScheduler.shared.submit(request) } catch { print("[kore-native] background sync not scheduled: \(error.localizedDescription)") }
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
