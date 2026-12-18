import Foundation

// Silent push from Kore Cloud: the Worker wakes this device through APNs
// right after another device or an agent writes, so the notes are already
// here when the app opens. The app asks for no alert permission (a
// background push shows nothing) and keeps BGAppRefresh as the fallback.
// Foundation only: the Mac app compiles this file too.

/// This device's APNs address as Kore Cloud keeps it
/// (`POST /devices/push-token`, apps/cloud/src/devices.ts). It goes when
/// the device leaves Kore Cloud's list (disconnect revokes it).
struct PushRegistration: Codable, Equatable, Sendable {
    enum Environment: String, Codable, Sendable { case sandbox, production }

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

    /// What Kore Cloud last accepted for each device key, so a launch with
    /// the same token sends nothing.
    private static let sentKey = "cloud.push.sent"

    static func sent(for deviceId: String, in defaults: UserDefaults = .standard) -> PushRegistration? {
        guard let data = (defaults.dictionary(forKey: sentKey) as? [String: Data])?[deviceId] else { return nil }
        return try? JSONDecoder().decode(PushRegistration.self, from: data)
    }

    static func remember(_ registration: PushRegistration?, for deviceId: String, in defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: sentKey) as? [String: Data] ?? [:]
        all[deviceId] = registration.flatMap { try? JSONEncoder().encode($0) }
        defaults.set(all, forKey: sentKey)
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
}
