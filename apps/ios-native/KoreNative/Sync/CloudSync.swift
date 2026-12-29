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
    /// The first import still runs: its counts move without anyone asking.
    var isImporting: Bool { get }
    /// What that first import is called while it runs.
    static var firstPass: String { get }
    /// What Kore Cloud does every 15 minutes, in the line under Sync now.
    var scheduleVerb: String { get }
    /// What the Worker says when nothing is connected.
    static var off: Self { get }
}

extension CloudSyncStatus {
    var isImporting: Bool { false }
    static var firstPass: String { "Importing" }
    var scheduleVerb: String { "checks" }

    var lastRun: Date? {
        guard let lastRunAt else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: lastRunAt) ?? ISO8601DateFormatter().date(from: lastRunAt)
    }

    /// "Kore Cloud checks every 15 minutes. Last run 21 Dec 12:04.", the line under Sync now.
    var runLine: String {
        let schedule = "Kore Cloud \(scheduleVerb) every 15 minutes."
        guard let last = lastRun else { return schedule }
        return "\(schedule) Last run \(DatePrefs.dateTime(last))."
    }
}

/// Where a source stands, for its row and its page alike. Not knowing yet and
/// not reaching Kore Cloud are their own cases, so nobody who is connected is
/// told "Not connected" or asked for the account again.
enum CloudSyncPhase<Status: CloudSyncStatus>: Equatable {
    /// This device is not connected to a Kore Cloud.
    case noCloud
    /// Kore Cloud is too old for this source.
    case outdated
    /// Asked, no answer yet.
    case checking
    /// Never answered, and why.
    case unreachable(String)
    case off
    case on(Status)

    init(hasCloud: Bool, unsupported: Bool, status: Status?, problem: String?) {
        if !hasCloud {
            self = .noCloud
        } else if unsupported {
            self = .outdated
        } else if let status {
            self = status.connected ? .on(status) : .off
        } else {
            self = problem.map { .unreachable($0) } ?? .checking
        }
    }

    /// The row's value, empty until Kore Cloud answers; `on` words a source that is connected.
    func label(on: (Status) -> String) -> String {
        switch self {
        case .noCloud: "Needs Kore Cloud"
        case .outdated: "Update Kore Cloud"
        case .checking: ""
        case .unreachable: "Can’t check now"
        case .off: "Not connected"
        case .on(let status): on(status)
        }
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
    /// Refreshes are numbered as they are asked; an answer older than the last
    /// one shown, or than the last call that changed something, is dropped.
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var shown = 0
    /// Calls waiting for the one under way, first come first served.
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

    var phase: CloudSyncPhase<Status> {
        CloudSyncPhase(hasCloud: access != nil, unsupported: unsupported, status: status, problem: problem)
    }

    /// There is a Kore Cloud and it serves this source (an old one answers 404).
    var reachable: Bool { access != nil && !unsupported }

    /// Kore Cloud answered for this source: `status` says whether it runs
    /// there. False before the first answer and while it can't be reached.
    var answered: Bool { reachable && status != nil }

    #if DEBUG
    private var fixtureName: String? { UserDefaults.standard.string(forKey: fixtureKey) }
    var fixture: Status? { fixtureName.flatMap { fixtures()[$0] } }
    /// `-<fixtureKey> unreachable`: a Kore Cloud that never answers.
    private var fixtureUnreachable: Bool { fixtureName == "unreachable" }
    #endif

    /// This device's Kore Cloud, nil when it is not connected to one.
    var access: CloudAccess? {
        #if DEBUG
        if fixture != nil || fixtureUnreachable { return CloudAccess(url: "https://kore-cloud.example.workers.dev", key: "", deviceId: "", deviceName: "") }
        #endif
        return CloudAccess.saved
    }

    func refresh() async {
        #if DEBUG
        if let fixture { status = fixture; problem = nil; return }
        if fixtureUnreachable { problem = CloudError.unreachable("kore-cloud.example.workers.dev").localizedDescription; return }
        #endif
        guard let access, !busy else { return }
        // Asking again after no answer: back to checking.
        if status == nil { problem = nil }
        asked += 1
        let turn = asked
        do {
            let answer: Status = try await CloudClient(access: access).request("\(route)/status")
            guard turn > shown else { return }
            shown = turn
            unsupported = false
            status = answer
            problem = nil
        } catch CloudError.http(404, _, _) {
            guard turn > shown else { return }
            shown = turn
            unsupported = true
            status = .off
        } catch {
            // The page closed before the answer: nothing went wrong.
            guard !Task.isCancelled, turn > shown else { return }
            problem = error.localizedDescription
        }
    }

    /// Keeps an open page current while the first import runs on Kore Cloud.
    func followImport() async {
        #if DEBUG
        if fixture != nil { return }
        #endif
        while status?.isImporting == true {
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            await refresh()
        }
    }

    /// Runs the sync now and shows how it went. Kore Cloud answers when the run
    /// is over, which takes longer than an ordinary call.
    func syncNow() async {
        #if DEBUG
        if fixture != nil { return }
        #endif
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        let route = route
        if let answer = await run({ try await CloudClient(access: $0).request("\(route)/sync", method: "POST", timeout: 180) as Status }) { status = answer }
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

    /// One call to Kore Cloud at a time: a setting saved during a sync waits
    /// for it and then goes out. Its error shows on the row.
    func run<T>(_ work: (CloudAccess) async throws -> T) async -> T? {
        guard let access else { return nil }
        if busy { await withCheckedContinuation { waiting.append($0) } }
        busy = true
        shown = asked
        problem = nil
        // `busy` stays true when the turn passes to a waiting call, so nothing gets in between.
        defer { if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() } }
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
