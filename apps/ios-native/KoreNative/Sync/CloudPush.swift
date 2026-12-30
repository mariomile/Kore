import Foundation

// Silent push from Kore Cloud: the Worker wakes this device through APNs
// right after another device or an agent writes, so the notes are already
// here when the app opens. The app asks for no alert permission (a
// background push shows nothing) and keeps BGAppRefresh as the fallback.
// Foundation only: the Mac app compiles this file too.

/// This device's APNs address as Kore Cloud keeps it
/// (`POST /devices/push-token`, apps/cloud/src/devices.ts). Disconnecting
/// takes it back, and the device's row with it.
struct PushRegistration: Encodable, Equatable, Sendable {
    enum Environment: String, Encodable, Sendable { case sandbox, production }

    /// The APNs device token, lowercase hex.
    let token: String
    let env: Environment
    /// The app's bundle id: the topic APNs addresses the push to.
    let topic: String

    init(deviceToken: Data, env: Environment, topic: String) {
        token = deviceToken.map { String(format: "%02x", $0) }.joined()
        self.env = env
        self.topic = topic
    }

    /// The APNs environment this build is signed for: a debug build talks to
    /// APNs' sandbox, TestFlight and release builds to production.
    static var buildEnvironment: Environment {
        #if DEBUG
        .sandbox
        #else
        .production
        #endif
    }
}

/// What one silent push says: the change feed's position after the write
/// that sent it (`kore.seq`), when the Worker names one.
struct PushWake: Equatable, Sendable {
    let seq: Int?

    init(seq: Int?) { self.seq = seq }

    init(userInfo: [AnyHashable: Any]) {
        let kore = userInfo["kore"] as? [String: Any]
        seq = (kore?["seq"] as? NSNumber)?.intValue
    }

    /// False when this device already has everything up to the push's seq
    /// (the live channel brought it, or an earlier wake did).
    func isNews(after cursor: Int) -> Bool {
        guard let seq else { return true }
        return seq > cursor
    }
}

extension CloudClient {
    /// What Kore Cloud answered to a push-token call.
    enum PushAnswer: Equatable, Sendable {
        case accepted
        /// A Worker without silent push: the app stays on BGAppRefresh.
        case unsupported
    }

    /// Gives Kore Cloud this device's APNs token. A 404 is a Worker from
    /// before silent push: not an error, the app keeps waking on its own.
    func registerPush(_ registration: PushRegistration) async throws -> PushAnswer {
        let body = try JSONEncoder().encode(registration)
        let (data, response) = try await raw("/devices/push-token", method: "POST", body: body, type: "application/json")
        switch response.statusCode {
        case 200..<300: return .accepted
        case 404: return .unsupported
        default: throw CloudError.http(response.statusCode, String(decoding: data, as: UTF8.self), path: "/devices/push-token")
        }
    }

    /// Asks Kore Cloud to stop waking this device (sync turned off). Best
    /// effort: the token also goes with the device's row when it revokes
    /// itself, and an older Worker answers 403 or 404.
    @discardableResult
    func unregisterPush(timeout: TimeInterval = 4) async -> Int? {
        await delete("/devices/push-token", timeout: timeout)
    }
}

/// Where Kore Cloud sends the Live Activity of an agent at work
/// (`POST /devices/activity-token`): the token that starts one on this
/// device, or the one of the activity it now has.
struct ActivityTarget: Encodable, Equatable, Sendable {
    enum Kind: String, Encodable, CaseIterable, Sendable { case start, update }

    let kind: Kind
    /// Lowercase hex.
    let token: String
    let env: PushRegistration.Environment
    let topic: String
}

extension CloudClient {
    /// Gives Kore Cloud a Live Activity token. A 404 is a Worker from before
    /// it: agents at work show only in the app.
    func registerActivity(_ target: ActivityTarget) async throws -> PushAnswer {
        let (data, response) = try await raw("/devices/activity-token", method: "POST", body: JSONEncoder().encode(target), type: "application/json")
        switch response.statusCode {
        case 200..<300: return .accepted
        case 404: return .unsupported
        default: throw CloudError.http(response.statusCode, String(decoding: data, as: UTF8.self), path: "/devices/activity-token")
        }
    }

    /// Asks Kore Cloud to start no more of them here. Best effort, as `unregisterPush`.
    @discardableResult
    func unregisterActivity(timeout: TimeInterval = 4) async -> Int? {
        await delete("/devices/activity-token", timeout: timeout)
    }
}
