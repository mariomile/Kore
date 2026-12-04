import Foundation

/// "This note changed on disk", across processes: an intent run by the Today
/// widget or Siri writes a file outside the app, and the app must reload it
/// (the open editor, the Tasks list) instead of writing over it. The path
/// goes in the App Group's defaults, the ping as a Darwin notification.
enum VaultChangeSignal {
    private static let name = "app.kore.native.proto.note-changed" as CFString
    /// Also spelled out in `observe`: a C callback cannot capture it.
    private static let key = "lastChangedNote"

    static func post(_ path: String) {
        Vault.shared?.set(path, forKey: key)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name), nil, nil, true)
    }

    /// Calls `handler` on the main queue with the changed path, for the
    /// app's life.
    static func observe(_ handler: @escaping @MainActor (String) -> Void) {
        let box = Unmanaged.passRetained(Handler(handler)).toOpaque()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), box, { _, observer, _, _, _ in
            guard let observer, let path = Vault.shared?.string(forKey: "lastChangedNote") else { return }
            let handler = Unmanaged<Handler>.fromOpaque(observer).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { handler.run(path) } }
        }, name, nil, .deliverImmediately)
    }

    private final class Handler {
        let run: @MainActor (String) -> Void
        init(_ run: @escaping @MainActor (String) -> Void) { self.run = run }
    }
}
