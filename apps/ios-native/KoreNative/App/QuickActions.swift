import UIKit

/// The Home Screen quick actions on the app icon (Info.plist's
/// `UIApplicationShortcutItems`): New note and Record audio memo. They ask the
/// app through the same flags the intents use, which the app reads once its
/// vault is open, so a cold launch from the icon works too.
enum QuickActions {
    static let newNote = "app.kore.native.proto.new-note"
    static let record = "app.kore.native.proto.record"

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
