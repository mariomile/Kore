import UIKit

/// UIKit's side of the app: the quick action a launch came from, and Kore
/// Cloud's silent push (the APNs token, and the wakes it sends).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BackgroundSync.listenForPushes()
        Task.detached(priority: .utility) { SentFile.clear() }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickActions.handle(item) }
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = QuickActionsScene.self
        return configuration
    }

    /// A share's wake: iOS launched the app, or brought it back, for it.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard ShareWake.received(identifier) else { return completionHandler() }
        Task {
            await BackgroundSync.takeShares()
            completionHandler()
        }
    }

    // MARK: Silent push

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        KoreCloudSync.pushToken = deviceToken
        BackgroundSync.session?.cloud.sendPushToken()
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // A simulator without push, or no network: BGAppRefresh still wakes the app.
        print("[kore-native] no APNs token: \(error.localizedDescription)")
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        // In front, the live channel already brings the change.
        guard application.applicationState != .active else {
            print("[kore-native] silent push: in front, the live channel has it")
            return .noData
        }
        return await BackgroundSync.wake(PushWake(userInfo: userInfo))
    }
}
