import Foundation

/// Wakes Kore after a share, so the app writes it, reads its whole content and
/// syncs it with nobody opening Kore. A background download the sheet starts
/// goes on without the sheet, waits for the network by itself, and when it
/// ends iOS launches the app: only that matters here, so it asks for an answer
/// of a few bytes. A share it wakes nobody for is taken when Kore next opens.
enum ShareWake {
    private static let prefix = "app.kore.native.share."
    private static let cloudKey = "share.wake.cloud"
    /// The sheet's process lives a few seconds after the sheet, and an answer
    /// that comes while it does goes to it: Kore Cloud holds its own this long.
    private static let hold = 6
    /// Without a network for this long, the share waits for Kore to open.
    private static let patience: TimeInterval = 24 * 3600

    /// Tells the sheet where Kore Cloud is, nil without one: the pairing
    /// itself is in the app's keychain, out of the sheet's reach.
    static func publish(cloud: String?) { Vault.shared?.set(cloud, forKey: cloudKey) }

    /// The sheet's half, while it is still on screen: iOS holds back what an
    /// app in the background starts, or what is set to start later.
    static func schedule(for content: ShareInbox.Item.Content) {
        guard let request = request(for: content, cloud: Vault.shared?.string(forKey: cloudKey)) else { return }
        ask(request)
    }

    private static func ask(_ request: URLRequest, after delay: TimeInterval? = nil) {
        let session = session(prefix + UUID().uuidString, delegate: StillHere(request: request, next: (delay ?? 2.5) * 2))
        let task = session.downloadTask(with: request)
        task.earliestBeginDate = delay.map { .now.addingTimeInterval($0) }
        task.countOfBytesClientExpectsToSend = 1024
        task.countOfBytesClientExpectsToReceive = 1024
        task.resume()
        session.finishTasksAndInvalidate()
    }

    /// Kore Cloud's public status, else the shared link, which the app reads
    /// next anyway. Nil for words or files with no Kore Cloud: nothing is left
    /// to fetch or send, and nobody else hears about them.
    static func request(for content: ShareInbox.Item.Content, cloud: String?) -> URLRequest? {
        if let cloud = cloud.flatMap(URL.init(string:)) {
            return URLRequest(url: cloud.appending(path: "info").appending(queryItems: [.init(name: "wait", value: "\(hold)")]))
        }
        guard case .link(let url, _, _, _, _) = content else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        return request
    }

    /// The app's half: whether `identifier` is a share's wake, now over.
    static func received(_ identifier: String) -> Bool {
        guard identifier.hasPrefix(prefix) else { return false }
        session(identifier).finishTasksAndInvalidate()
        return true
    }

    /// The sheet's process was still there and got the answer (a page's comes
    /// at once, as an older Kore Cloud's): asks again, a little later each time.
    private final class StillHere: NSObject, URLSessionDownloadDelegate {
        private let request: URLRequest
        private let next: TimeInterval

        init(request: URLRequest, next: TimeInterval) {
            self.request = request
            self.next = next
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            ProcessInfo.processInfo.performExpiringActivity(withReason: "Waking Kore") { [request, next] expired in
                if !expired { ShareWake.ask(request, after: next) }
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
