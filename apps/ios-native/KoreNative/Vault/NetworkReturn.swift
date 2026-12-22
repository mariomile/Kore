import Foundation
import Network

/// When a read the network failed is worth another try. Nothing polls: the
/// system says when the connection is back. Where it was never gone (a name
/// server that does not answer), a few tries further and further apart, then
/// only the next time the connection returns.
enum NetworkReturn {
    static let delays: [Duration] = [.seconds(5), .seconds(30), .seconds(120), .seconds(600)]

    /// Whether `error` is the connection's, not the site's answer.
    static func isNetwork(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost,
                .timedOut, .dataNotAllowed, .internationalRoamingOff, .callIsActive].contains(code)
    }

    /// Waits for the moment to try again after `tries` retries that failed;
    /// without `tries`, for the connection alone. True when it is the
    /// connection that came back: the count starts over. Ends at once,
    /// false, when the task is cancelled.
    static func wait(after tries: Int? = nil) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var gone = false
                for await path in NWPathMonitor() {
                    if path.status != .satisfied { gone = true } else if gone { return true }
                }
                return false
            }
            if let tries, tries < delays.count {
                group.addTask {
                    try? await Task.sleep(for: delays[tries])
                    return false
                }
            }
            let back = await group.next() ?? false
            group.cancelAll()
            return back
        }
    }
}
