import Foundation
#if os(iOS)
import BackgroundTasks
import UIKit
#endif

/// Keeps an answer the user asked for going while they are in another app,
/// until `end`. On iPhone iOS runs it as long as it moves on, and shows it
/// with its progress in a Live Activity. Where iOS refuses that (turned off
/// in Settings, the simulator), the app has the half minute every app gets.
/// On the Mac it keeps App Nap off and the Mac awake.
@MainActor
final class BackgroundTime {
    #if os(iOS)
    /// What Info.plist permits, with `*` for the part that changes: iOS stops
    /// an app that registers the same identifier twice.
    static let identifiers = "app.kore.native.proto.answer."
    private static let beat: Duration = .seconds(2)

    private let title: String
    private var words: String
    private var ended = false
    private var short = UIBackgroundTaskIdentifier.invalid
    private var asked: String?
    private var running: BGContinuedProcessingTask?
    private var beats: Task<Void, Never>?
    private var returned: NSObjectProtocol?

    init(_ title: String, saying words: String) {
        self.title = title
        self.words = words
        ask()
        // iOS may take the time back early. Once the user is in Kore again the
        // answer goes on, and so it needs time for the next app they open.
        returned = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ask() }
        }
    }

    /// What the Live Activity says is happening.
    func say(_ words: String) { self.words = words }

    /// The answer is over; `done` is false when it ended on an error.
    func end(done: Bool) {
        ended = true
        if let returned { NotificationCenter.default.removeObserver(returned) }
        endShort()
        if let asked, running == nil { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: asked) }
        endRunning(done: done)
    }

    private func ask() {
        if short == .invalid {
            short = UIApplication.shared.beginBackgroundTask(withName: "kore.chat.answer") { [weak self] in
                MainActor.assumeIsolated { self?.endShort() }
            }
        }
        guard asked == nil else { return }
        let identifier = Self.identifiers + UUID().uuidString
        let permitted = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, !self.ended, let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: true) }
                self.run(task)
            }
        }
        guard permitted else { return }
        do {
            try BGTaskScheduler.shared.submit(BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: words))
            asked = identifier
        } catch {
            print("[kore-native] the answer has only a short time in the background: \(error.localizedDescription)")
        }
    }

    private func run(_ task: BGContinuedProcessingTask) {
        running = task
        // Also the stop button in the Live Activity: iOS doesn't say which.
        // The answer waits then, and goes on when the user is back.
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.endRunning(done: false) }
        }
        task.progress.totalUnitCount = AnswerProgress.total
        beats = Task { [weak self] in
            var said = ""
            // iOS takes the time back from work that stops reporting.
            while !Task.isCancelled, let self {
                task.progress.completedUnitCount = AnswerProgress.after(task.progress.completedUnitCount)
                if words != said {
                    said = words
                    task.updateTitle(title, subtitle: said)
                }
                try? await Task.sleep(for: Self.beat)
            }
        }
    }

    private func endRunning(done: Bool) {
        beats?.cancel()
        beats = nil
        asked = nil
        guard let running else { return }
        self.running = nil
        if done { running.progress.completedUnitCount = running.progress.totalUnitCount }
        running.setTaskCompleted(success: done)
    }

    private func endShort() {
        guard short != .invalid else { return }
        UIApplication.shared.endBackgroundTask(short)
        short = .invalid
    }
    #elseif os(macOS)
    private var activity: NSObjectProtocol?

    init(_ title: String, saying words: String) {
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: title)
    }

    func say(_ words: String) {}

    func end(done: Bool) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
    #else
    init(_ title: String, saying words: String) {}
    func say(_ words: String) {}
    func end(done: Bool) {}
    #endif
}

/// The bar of an answer whose length nobody knows: each beat covers a
/// hundredth of what is left, so it always moves and never fills by itself.
enum AnswerProgress {
    static let total: Int64 = 1_000_000

    static func after(_ done: Int64) -> Int64 {
        min(done + max(1, (total - done) / 100), total - 1)
    }
}
