import Foundation

/// "These notes changed on disk", across processes: an intent run by the
/// Today widget or Siri writes a file outside the app, and the app must
/// reload it (the open editor, the Tasks list) instead of writing over it.
/// The paths queue up in the App Group's defaults; a Darwin notification
/// pings an app that is running. A suspended app gets no ping, so it also
/// drains the queue when it comes back to the front.
enum VaultChangeSignal {
    private static let name = "app.kore.native.proto.note-changed" as CFString
    private static let key = "changedNotes"

    static func post(_ path: String) {
        let pending = Vault.shared?.stringArray(forKey: key) ?? []
        Vault.shared?.set(pending + [path], forKey: key)
        ping()
    }

    /// Wakes the app's handler, if the app runs.
    static func ping() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name), nil, nil, true)
    }

    /// The paths changed since the last call, each once.
    static func drain() -> [String] {
        let pending = Vault.shared?.stringArray(forKey: key) ?? []
        Vault.shared?.removeObject(forKey: key)
        var seen = Set<String>()
        return pending.filter { seen.insert($0).inserted }
    }

    /// Calls `handler` on the main queue on every ping, for the app's life.
    static func observe(_ handler: @escaping @MainActor () -> Void) {
        let box = Unmanaged.passRetained(Handler(handler)).toOpaque()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), box, { _, observer, _, _, _ in
            guard let observer else { return }
            let handler = Unmanaged<Handler>.fromOpaque(observer).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { handler.run() } }
        }, name, nil, .deliverImmediately)
    }

    private final class Handler {
        let run: @MainActor () -> Void
        init(_ run: @escaping @MainActor () -> Void) { self.run = run }
    }
}
