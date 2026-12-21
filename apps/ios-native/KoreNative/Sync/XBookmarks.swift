import Foundation
import Observation

/// The X bookmark sync, which runs on Kore Cloud (Worker 0.10.0,
/// apps/cloud/src/x-routes.ts): every 15 minutes it reads the bookmarks of
/// the connected X account and writes each new one as a note of the X type
/// in `Input/X`. This device only connects it, shows how it is doing, runs it
/// now and disconnects it, with its own device key. Mac and iPhone share it.
enum XBookmarks {
    /// What `GET /x/status` (and `POST /x/sync`) answer.
    struct Status: Decodable, Equatable, Sendable {
        var connected: Bool
        var username: String?
        /// The old bookmarks are all in.
        var backfilled: Bool?
        /// Posts written as notes so far.
        var imported: Int?
        /// Posts read from X this month, against the cap that keeps the bill small.
        var monthReads: Int?
        var monthReadCap: Int?
        /// ISO time of the last run, and what went wrong in it.
        var lastRunAt: String?
        var lastError: String?
        /// Kore Cloud has no X app of its own: the user makes one and pastes
        /// its Client ID. Nil (a Worker before it said) is the same as true.
        var needsClientId: Bool?

        static let off = Status(connected: false)

        var asksForClientId: Bool { needsClientId ?? true }

        var lastRun: Date? {
            guard let lastRunAt else { return nil }
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return fractional.date(from: lastRunAt) ?? ISO8601DateFormatter().date(from: lastRunAt)
        }

        /// "143 posts saved", or nil before the first.
        var savedLine: String? {
            guard let imported, imported > 0 else { return nil }
            return imported == 1 ? "1 post saved" : "\(imported) posts saved"
        }
    }

    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Where X sends the browser back: the address to register in the X developer app.
    static func callbackURL(_ access: CloudAccess) -> String { access.url + "/x/callback" }

    /// The developer portal page where the app and its Client ID live.
    static let developerPortal = URL(string: "https://developer.x.com/en/portal/dashboard")!

    /// Nil on a Worker older than 0.10.0, which has no X sync (404).
    static func status(_ client: CloudClient) async throws -> Status? {
        do {
            return try await client.request("/x/status") as Status
        } catch CloudError.http(404, _, _) { return nil }
    }

    /// Starts the sign-in: the page to open in the system browser, where the
    /// user allows Kore on X; X then returns to Kore Cloud, never to the app.
    /// An empty `clientId` uses Kore Cloud's own X app (`needsClientId` false).
    static func connect(_ client: CloudClient, clientId: String, clientSecret: String?) async throws -> URL {
        struct Body: Encodable { let clientId: String?; let clientSecret: String?; let timeZone: String }
        struct Answer: Decodable { let authorizeUrl: String }
        func given(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        let body = try JSONEncoder().encode(Body(clientId: given(clientId), clientSecret: given(clientSecret), timeZone: TimeZone.current.identifier))
        let answer: Answer = try await client.request("/x/connect", method: "POST", body: body)
        guard let url = URL(string: answer.authorizeUrl), url.scheme == "https" else { throw Problem(message: "Kore Cloud sent no X sign-in page. Try again.") }
        return url
    }

    /// Runs the sync now and answers how it went.
    static func syncNow(_ client: CloudClient) async throws -> Status {
        try await client.request("/x/sync", method: "POST")
    }

    /// Forgets the X account on Kore Cloud; the notes already written stay.
    static func disconnect(_ client: CloudClient) async throws {
        guard let status = await client.delete("/x/connect", timeout: 15), (200..<300).contains(status) else {
            throw CloudError.unreachable(client.access.host)
        }
    }
}

/// The X row of Integrations, as Mac and iPhone both draw it: what Kore Cloud
/// says about the sync and the four things the row can do.
@MainActor @Observable
final class XBookmarksModel {
    /// Nil until Kore Cloud answered; `.off` when it has no X account.
    private(set) var status: XBookmarks.Status?
    /// Kore Cloud is too old for X (a Worker before 0.10.0).
    private(set) var unsupported = false
    private(set) var busy = false
    private(set) var problem: String?

    /// This device's Kore Cloud, nil when it is not connected to one.
    var access: CloudAccess? {
        #if DEBUG
        if Self.fixture != nil { return CloudAccess(url: "https://kore-cloud.example.workers.dev", key: "", deviceId: "", deviceName: "") }
        #endif
        return CloudAccess.saved
    }
    var callbackURL: String? { access.map(XBookmarks.callbackURL) }
    /// Whether connecting needs the user's own X app (its Client ID and the callback URL).
    var asksForClientId: Bool { status?.asksForClientId ?? true }

    #if DEBUG
    /// A build started with `-KoreXFixture off`, `simple` (Kore Cloud has its
    /// own X app) or `connected` draws that
    /// state with no Kore Cloud, for the flow tests and their screenshots.
    static var fixture: XBookmarks.Status? {
        switch UserDefaults.standard.string(forKey: "KoreXFixture") {
        case "off": .off
        case "simple": .init(connected: false, needsClientId: false)
        case "connected": .init(connected: true, username: "mariomiletta", backfilled: true, imported: 143, monthReads: 212,
                                monthReadCap: 10_000, lastRunAt: Date.now.addingTimeInterval(-6 * 60).formatted(.iso8601), lastError: nil)
        default: nil
        }
    }
    #endif

    func refresh() async {
        #if DEBUG
        if let fixture = Self.fixture { status = fixture; return }
        #endif
        guard let access else { return }
        do {
            let answer = try await XBookmarks.status(CloudClient(access: access))
            unsupported = answer == nil
            status = answer ?? .off
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    /// The X page that asks the user to allow Kore, for the system browser.
    func connect(clientId: String, clientSecret: String) async -> URL? {
        await run { try await XBookmarks.connect(CloudClient(access: $0), clientId: clientId, clientSecret: clientSecret) }
    }

    func syncNow() async {
        if let answer = await run({ try await XBookmarks.syncNow(CloudClient(access: $0)) }) { status = answer }
    }

    func disconnect() async {
        if await run({ try await XBookmarks.disconnect(CloudClient(access: $0)) }) != nil { status = .off }
    }

    private func run<T>(_ work: (CloudAccess) async throws -> T) async -> T? {
        guard let access, !busy else { return nil }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            return try await work(access)
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }
}
