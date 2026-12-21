import Foundation

/// Readwise highlights, which Kore Cloud brings in (Worker 0.11.0,
/// apps/cloud/src/readwise-sync.ts) with Kore's own Readwise connector: every
/// 15 minutes it reads what changed in Readwise and writes one note per book,
/// article or podcast into `Input/Readwise/<Category>/<Title>.md`, appending
/// only new highlights. Nothing syncs on this device: it hands over the access
/// token, shows how the sync is doing, runs it now and disconnects it.
enum ReadwiseCloud {
    /// What `GET /readwise/status` (and connect and sync) answer.
    struct Status: ConnectorShapeStatus {
        var connected: Bool
        /// Where the notes land, `Input/Readwise`.
        var folder: String?
        /// The first import is still reading the whole library, a page a run.
        var importing: Bool?
        /// Notes written, and notes that got new highlights, so far.
        var created: Int?
        var updated: Int?
        var lastRunAt: String?
        var lastError: String?
        /// Where and how the notes are written, and Apply; only while connected.
        var settings: ConnectorShape?
        var offers: ConnectorOffers?
        var notes: Int?
        var applying: ApplyProgress?
        var lastApplied: ApplyResult?

        static let off = Status(connected: false)
        static let source = ConnectorSource(label: "Readwise", idKey: "readwise_id",
                                            example: ["title": "Atomic Habits", "category": "Books", "author": "James Clear"],
                                            defaultPattern: "{category}/{title}", dailyHeading: nil)

        /// Kore Cloud says `importing` from the first run's end; before that,
        /// a connected account with no run yet is one it has just started.
        var isImporting: Bool { importing == true || (connected && lastRunAt == nil) }

        /// "Importing… 42 notes", "120 notes · 8 updated", or nil before the first.
        var notesLine: String? {
            let created = created ?? 0, updated = updated ?? 0
            let notes = created == 1 ? "1 note" : "\(created) notes"
            if isImporting { return created == 0 ? "Importing…" : "Importing… \(notes)" }
            guard created + updated > 0 else { return nil }
            return updated > 0 ? "\(notes) · \(updated) updated" : notes
        }

        /// "Every 15 minutes · Input/Readwise", the folder new notes go to.
        var scheduleLine: String {
            let folder = settings?.folder ?? folder ?? ReadwiseCloud.folder
            return "Every 15 minutes · \(folder.isEmpty ? "Vault root" : folder)"
        }

        /// The row's value once connected.
        var rowValue: String { isImporting ? "Importing…" : "Every 15 minutes" }
    }

    static let folder = "Input/Readwise"
    static let tokenPage = URL(string: "https://readwise.io/access_token")!

    /// What the Worker offers (READWISE_NOTE_SHAPE), for the fixtures and tests.
    static let offers = ConnectorOffers(
        patternFields: ["title", "category", "author"], daily: false,
        properties: [.init(key: "category", label: "Category"), .init(key: "author", label: "Author"), .init(key: "cover", label: "Cover"),
                     .init(key: "url", label: "URL"), .init(key: "last_highlighted", label: "Last highlighted")],
        sections: [.init(id: "cover", label: "Cover", on: true), .init(id: "highlights", label: "Highlights", on: true),
                   .init(id: "summary", label: "Summary", on: false)])

    /// The notes Kore Cloud writes when nothing is changed: the 698 the plugin wrote.
    static let defaults = offers.defaults(folder: folder, pattern: "{category}/{title}", type: "Readwise", tags: [], daily: .off)

    /// The error a refused connect shows: Readwise's own words when Kore Cloud
    /// passed them on (a 400 with `{ error }`), else the usual Kore Cloud line.
    static func connectProblem(_ error: Error) -> String {
        if case let CloudError.http(400, body, _) = error { return CloudError.reason(body) ?? "Readwise rejected the access token" }
        return error.localizedDescription
    }

    /// Checks the token with Readwise (on Kore Cloud), keeps it there and starts the first import.
    static func connect(_ client: CloudClient, token: String) async throws -> Status {
        let body = try JSONEncoder().encode(["token": token.trimmingCharacters(in: .whitespacesAndNewlines)])
        do {
            return try await client.request("/readwise/connect", method: "POST", body: body)
        } catch {
            throw Problem(message: connectProblem(error))
        }
    }

    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}

/// The Readwise row of Connected apps, as Mac and iPhone both draw it.
typealias ReadwiseCloudModel = CloudSyncModel<ReadwiseCloud.Status>

extension CloudSyncModel where Status == ReadwiseCloud.Status {
    /// `-KoreReadwiseFixture off|importing|connected|unreachable` draws that state with no Kore Cloud.
    convenience init() {
        self.init(route: "/readwise", fixtureKey: "KoreReadwiseFixture") {
            let ago = Date.now.addingTimeInterval(-4 * 60).formatted(.iso8601)
            return ["off": .off,
                    "importing": .init(connected: true, folder: ReadwiseCloud.folder, importing: true, created: 42, updated: 0, lastRunAt: ago,
                                       settings: ReadwiseCloud.defaults, offers: ReadwiseCloud.offers, notes: 42),
                    "connected": .init(connected: true, folder: ReadwiseCloud.folder, importing: false, created: 318, updated: 12, lastRunAt: ago,
                                       settings: ReadwiseCloud.defaults, offers: ReadwiseCloud.offers, notes: 318)]
        }
    }

    /// Hands the token to Kore Cloud; true once it is connected.
    func connect(token: String) async -> Bool {
        #if DEBUG
        if fixture != nil {
            if token.hasSuffix("bad-token") { fail("Readwise rejected the access token"); return false }
            show(.init(connected: true, folder: ReadwiseCloud.folder, importing: false, created: 0, updated: 0,
                       settings: ReadwiseCloud.defaults, offers: ReadwiseCloud.offers, notes: 0))
            return true
        }
        #endif
        guard let answer = await run({ try await ReadwiseCloud.connect(CloudClient(access: $0), token: token) }) else { return false }
        show(answer)
        return true
    }
}
