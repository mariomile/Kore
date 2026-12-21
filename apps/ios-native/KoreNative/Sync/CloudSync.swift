import Foundation
import Observation

/// What a sync that runs on Kore Cloud answers about itself (`GET
/// /<route>/status`, and `POST /<route>/sync` after a run): X bookmarks
/// (`XBookmarks`) and Readwise highlights (`ReadwiseCloud`).
protocol CloudSyncStatus: Decodable, Equatable, Sendable {
    var connected: Bool { get }
    /// ISO time of the last run, and what went wrong in it.
    var lastRunAt: String? { get }
    var lastError: String? { get }
    /// What the Worker says when nothing is connected.
    static var off: Self { get }
}

extension CloudSyncStatus {
    var lastRun: Date? {
        guard let lastRunAt else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: lastRunAt) ?? ISO8601DateFormatter().date(from: lastRunAt)
    }

    /// "Kore Cloud checks every 15 minutes. Last run 21 Dec 12:04.", the line under Sync now.
    var runLine: String {
        guard let last = lastRun else { return "Kore Cloud checks every 15 minutes." }
        return "Kore Cloud checks every 15 minutes. Last run \(DatePrefs.dateTime(last))."
    }
}

/// One Integrations row whose sync runs on Kore Cloud, as Mac and iPhone both
/// draw it: what Kore Cloud says about the sync, and Sync now and Disconnect.
/// This device only asks, with its own device key; each source adds its own
/// way to connect on top (`XBookmarksModel`, `ReadwiseCloudModel`).
@MainActor @Observable
final class CloudSyncModel<Status: CloudSyncStatus> {
    /// The Worker's routes for this source, as `/x` or `/readwise`.
    let route: String
    /// Nil until Kore Cloud answered; `.off` when the source is not connected.
    private(set) var status: Status?
    /// Kore Cloud is too old for this source (its Worker answers 404).
    private(set) var unsupported = false
    private(set) var busy = false
    /// The call under way is Sync now: a settings edit must not read as one.
    private(set) var syncing = false
    private(set) var problem: String?
    /// The calls waiting for the one under way, first come first served.
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    /// The settings block's edits on their way to Kore Cloud (`ConnectorShape.swift`).
    var shapeEdits = ShapeEdits()

    /// A Debug build started with `-<fixtureKey> <state>` draws `fixtures[state]`
    /// with no Kore Cloud, for the flow tests and their screenshots.
    private let fixtureKey: String
    private let fixtures: () -> [String: Status]

    init(route: String, fixtureKey: String, fixtures: @escaping () -> [String: Status]) {
        self.route = route
        self.fixtureKey = fixtureKey
        self.fixtures = fixtures
    }

    /// There is a Kore Cloud and it serves this source (an old one answers 404).
    var reachable: Bool { access != nil && !unsupported }

    /// Kore Cloud answered for this source: `status` says whether it runs
    /// there. False before the first answer and while it can't be reached.
    var answered: Bool { reachable && status != nil }

    #if DEBUG
    var fixture: Status? { UserDefaults.standard.string(forKey: fixtureKey).flatMap { fixtures()[$0] } }
    #endif

    /// This device's Kore Cloud, nil when it is not connected to one.
    var access: CloudAccess? {
        #if DEBUG
        if fixture != nil { return CloudAccess(url: "https://kore-cloud.example.workers.dev", key: "", deviceId: "", deviceName: "") }
        #endif
        return CloudAccess.saved
    }

    func refresh() async {
        #if DEBUG
        if let fixture { status = fixture; problem = nil; return }
        #endif
        guard let access else { return }
        do {
            let answer: Status = try await CloudClient(access: access).request("\(route)/status")
            unsupported = false
            status = answer
            problem = nil
        } catch CloudError.http(404, _, _) {
            unsupported = true
            status = .off
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Runs the sync now and shows how it went.
    func syncNow() async {
        #if DEBUG
        if fixture != nil { return }
        #endif
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        let route = route
        if let answer = await run({ try await CloudClient(access: $0).request("\(route)/sync", method: "POST") as Status }) { status = answer }
    }

    /// Forgets the account on Kore Cloud; the notes already written stay.
    func disconnect() async {
        #if DEBUG
        if fixture != nil { status = .off; return }
        #endif
        let route = route
        let done: Void? = await run { access in
            let client = CloudClient(access: access)
            guard let code = await client.delete("\(route)/connect", timeout: 15), (200..<300).contains(code) else {
                throw CloudError.unreachable(access.host)
            }
        }
        if done != nil { status = .off }
    }

    /// One call to Kore Cloud at a time, in the order asked: a second edit
    /// waits for the first, it is never dropped. The error shows on the row.
    func run<T>(_ work: (CloudAccess) async throws -> T) async -> T? {
        guard let access else { return nil }
        if busy { await withCheckedContinuation { waiting.append($0) } } else { busy = true }
        // `busy` stays true while the turn passes to the next in line.
        defer { if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() } }
        problem = nil
        do {
            return try await work(access)
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    /// For a source's own connect call, which answers the new status or why not.
    func show(_ answer: Status) { status = answer; problem = nil }
    func fail(_ message: String) { problem = message }
    func clearProblem() { problem = nil }
}
