import Foundation

/// Readwise highlights, which Kore Cloud brings in (Worker 0.11.0,
/// apps/cloud/src/readwise-sync.ts) with Kore's own Readwise connector: every
/// 15 minutes it reads what changed in Readwise and writes one note per book,
/// article or podcast into `Input/Readwise/<Category>/<Title>.md`, appending
/// only new highlights. Nothing syncs on this device: it hands over the access
/// token, shows how the sync is doing, runs it now and disconnects it.
enum ReadwiseCloud {
    /// What `GET /readwise/status` (and connect and sync) answer.
    struct Status: CloudSyncStatus {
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
        /// Where and how the notes are written; only while connected.
        var settings: Settings?

        static let off = Status(connected: false)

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

    /// Where Kore Cloud writes the notes and how it marks them (`settings` in
    /// the status, `PUT /readwise/settings`). A change only reaches notes
    /// written from then on: the Worker never moves or retags a note.
    struct Settings: Codable, Equatable, Sendable {
        var folder: String
        /// The file name, `{title}`, `{category}` and `{author}` in it.
        var pattern: String
        /// The note type: the notes carry it as their first tag, and its page is tags/<type>.md.
        var type: String
        /// More tags after the type's.
        var tags: [String]

        static let defaults = Settings(folder: ReadwiseCloud.folder, pattern: "{category}/{title}", type: "Readwise", tags: [])
    }

    /// The fields a settings edit sends; the rest stay as they are.
    struct SettingsChange: Encodable, Equatable {
        var folder: String?
        var pattern: String?
        var type: String?
        var tags: [String]?
    }

    /// The file name fields, and the item the preview shows.
    static let patternSpec = PatternSpec(label: "Readwise", fields: ["title", "category", "author"],
                                         example: ["title": "Atomic Habits", "category": "Books", "author": "James Clear"],
                                         defaultPattern: Settings.defaults.pattern)

    /// `change` in the form Kore Cloud keeps, checked with the Worker's own
    /// rules (ConnectorPlacement for folder and pattern; a type is a name with
    /// no "/" or "#"), so a bad value is said here before any call.
    static func checked(_ change: SettingsChange) throws -> SettingsChange {
        var out = change
        if let folder = change.folder { out.folder = try ConnectorPlacement.normalizeFolder(folder) }
        if let pattern = change.pattern { out.pattern = try ConnectorPlacement.normalizePattern(pattern, for: patternSpec) }
        if let type = change.type {
            let name = type.trimmingCharacters(in: .whitespaces)
            if name.isEmpty || name.contains("/") || name.contains("#") {
                throw Problem(message: "A type is a name, without / or #")
            }
            out.type = name
        }
        return out
    }

    /// Whether `change` sets anything `current` does not already have.
    static func changes(_ change: SettingsChange, _ current: Settings) -> Bool {
        (change.folder.map { $0 != current.folder } ?? false) || (change.pattern.map { $0 != current.pattern } ?? false)
            || (change.type.map { $0 != current.type } ?? false) || (change.tags.map { $0 != current.tags } ?? false)
    }

    /// Where a typical item lands with these settings: the preview under the fields.
    static func preview(_ settings: Settings) -> String {
        ConnectorPlacement.preview(patternSpec, folder: settings.folder, pattern: settings.pattern)
    }

    static func save(_ client: CloudClient, _ change: SettingsChange) async throws -> Status {
        do {
            return try await client.request("/readwise/settings", method: "PUT", body: try JSONEncoder().encode(change))
        } catch CloudError.http(400, let body, _) {
            throw Problem(message: CloudError.reason(body) ?? "Kore Cloud refused that setting")
        }
    }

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
                                       settings: .defaults),
                    "connected": .init(connected: true, folder: ReadwiseCloud.folder, importing: false, created: 318, updated: 12, lastRunAt: ago,
                                       settings: .defaults)]
        }
    }

    /// Hands the token to Kore Cloud; true once it is connected.
    func connect(token: String) async -> Bool {
        #if DEBUG
        if fixture != nil {
            if token.hasSuffix("bad-token") { fail("Readwise rejected the access token"); return false }
            show(.init(connected: true, folder: ReadwiseCloud.folder, importing: false, created: 0, updated: 0, settings: .defaults))
            return true
        }
        #endif
        guard let answer = await run({ try await ReadwiseCloud.connect(CloudClient(access: $0), token: token) }) else { return false }
        show(answer)
        return true
    }

    /// Checks the change, sends it, and shows the settings Kore Cloud kept.
    func save(_ change: ReadwiseCloud.SettingsChange) async {
        let checked: ReadwiseCloud.SettingsChange
        do { checked = try ReadwiseCloud.checked(change) } catch { fail(error.localizedDescription); return }
        // A field left as it was (the field lost focus) sends nothing, unless an
        // earlier change is still on its way: this may be the one undoing it.
        guard let current = status?.settings, busy || ReadwiseCloud.changes(checked, current) else { return }
        #if DEBUG
        if fixture != nil, var answer = status {
            var kept = current
            if let v = checked.folder { kept.folder = v }
            if let v = checked.pattern { kept.pattern = v }
            if let v = checked.type { kept.type = v }
            if let v = checked.tags { kept.tags = v }
            answer.settings = kept
            show(answer)
            return
        }
        #endif
        if let answer = await run({ try await ReadwiseCloud.save(CloudClient(access: $0), checked) }) { show(answer) }
    }
}
