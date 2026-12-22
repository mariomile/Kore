import Foundation

/// Wakes Kore after a share, so the app writes it, reads its whole content and
/// syncs it with nobody opening Kore. A background download the sheet starts
/// goes on without the sheet, waits for the network by itself, and when it
/// ends iOS launches the app: only that matters here, so it asks for an answer
/// of a few bytes. A share it wakes nobody for is taken when Kore next opens.
enum ShareWake {
    private static let prefix = "app.kore.native.share."
    private static let cloudKey = "share.wake.cloud"
    /// Long enough for the sheet to leave, mostly.
    private static let delay: TimeInterval = 2
    /// Without a network for this long, the share waits for Kore to open.
    private static let patience: TimeInterval = 24 * 3600

    /// Tells the sheet where Kore Cloud is, nil without one: the pairing
    /// itself is in the app's keychain, out of the sheet's reach.
    static func publish(cloud: String?) { Vault.shared?.set(cloud, forKey: cloudKey) }

    /// The sheet's half, while it is still on screen: iOS holds back what an
    /// app in the background starts.
    static func schedule(for content: ShareInbox.Item.Content) {
        guard let address = address(for: content, cloud: Vault.shared?.string(forKey: cloudKey)) else { return }
        ask(address, after: delay)
    }

    private static func ask(_ address: URL, after delay: TimeInterval) {
        let session = session(prefix + UUID().uuidString, delegate: StillHere(address: address, delay: delay))
        var request = URLRequest(url: address)
        request.httpMethod = "HEAD"
        let task = session.downloadTask(with: request)
        task.earliestBeginDate = .now.addingTimeInterval(delay)
        task.countOfBytesClientExpectsToSend = 1024
        task.countOfBytesClientExpectsToReceive = 1024
        task.resume()
        session.finishTasksAndInvalidate()
    }

    /// Kore Cloud's public status, else the shared link, which the app reads
    /// next anyway. Nil for words or files with no Kore Cloud: nothing is left
    /// to fetch or send, and nobody else hears about them.
    static func address(for content: ShareInbox.Item.Content, cloud: String?) -> URL? {
        if let cloud = cloud.flatMap(URL.init(string:)) { return cloud.appending(path: "info") }
        if case .link(let url, _, _, _, _) = content { return url }
        return nil
    }

    /// The app's half: whether `identifier` is a share's wake, now over.
    static func received(_ identifier: String) -> Bool {
        guard identifier.hasPrefix(prefix) else { return false }
        session(identifier).finishTasksAndInvalidate()
        return true
    }

    /// iOS tells the sheet instead of the app while the sheet's process still
    /// runs, which it may for seconds after the sheet is gone: ask again, a
    /// little later, until nobody but the app is left to tell.
    private final class StillHere: NSObject, URLSessionDownloadDelegate {
        private let address: URL
        private let delay: TimeInterval

        init(address: URL, delay: TimeInterval) {
            self.address = address
            self.delay = delay
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            ProcessInfo.processInfo.performExpiringActivity(withReason: "Waking Kore") { [address, delay] expired in
                if !expired { ShareWake.ask(address, after: delay * 2) }
            }
        }
    }

    private static func session(_ identifier: String, delegate: URLSessionDelegate? = nil) -> URLSession {
        let settings = URLSessionConfiguration.background(withIdentifier: identifier)
        settings.sharedContainerIdentifier = Vault.appGroup
        settings.timeoutIntervalForResource = patience
        return URLSession(configuration: settings, delegate: delegate, delegateQueue: nil)
    }
}
