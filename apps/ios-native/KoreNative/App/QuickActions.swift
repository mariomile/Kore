import UIKit

/// The Home Screen quick actions on the app icon (Info.plist's
/// `UIApplicationShortcutItems`): New note and Record audio memo. They ask the
/// app through the same flags the intents use, which the app reads once its
/// vault is open, so a cold launch from the icon works too.
final class QuickActions: NSObject, UIApplicationDelegate {
    static let newNote = "app.kore.native.proto.new-note"
    static let record = "app.kore.native.proto.record"

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { Self.handle(item) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = QuickActionsScene.self
        return configuration
    }

    @discardableResult
    static func handle(_ item: UIApplicationShortcutItem) -> Bool {
        MainActor.assumeIsolated {
            switch item.type {
            case newNote: IntentInbox.shared.newNote = true
            case record: IntentInbox.shared.record = true
            default: return false
            }
            return true
        }
    }
}

/// Receives the quick action when the app was already running.
final class QuickActionsScene: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(QuickActions.handle(shortcutItem))
    }
}
