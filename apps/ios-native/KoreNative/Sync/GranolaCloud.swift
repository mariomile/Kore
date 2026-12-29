import Foundation

/// Granola meetings, which Kore Cloud brings in (Worker 0.15.0,
/// apps/cloud/src/granola-sync.ts) with Kore's own Granola connector, so a
/// meeting lands while every device sleeps (Mario 2026-12-21: all connectors
/// on Kore Cloud). Once Kore Cloud holds Granola, this device's own Granola
/// connector stops: one writer, no meeting twice. Without Kore Cloud the
/// device connector (`ConnectorSync`) stays as it was.
enum GranolaCloud {
    /// What `GET /granola/status` (and connect and sync) answer.
    struct Status: ConnectorShapeStatus {
        var connected: Bool
        /// The first pass is still reading past meetings, a page a run.
        var importing: Bool?
        /// Meeting notes Kore Cloud wrote itself; `notes` also has the ones it found in the vault.
        var created: Int?
        /// The zone meeting dates and times are written in.
        var timeZone: String?
        var lastRunAt: String?
        var lastError: String?
        var settings: ConnectorShape?
        var offers: ConnectorOffers?
        var notes: Int?
        var applying: ApplyProgress?
        var lastApplied: ApplyResult?

        static let off = Status(connected: false)
        static let source = ConnectorSource(label: "Granola", idKey: "granola_id", example: ConnectorDef.granola.exampleFields,
                                            defaultPattern: ConnectorDef.granola.defaultPattern, dailyHeading: ConnectorDef.granola.dailyHeading)

        /// A connected account with no run yet has just started its first pass.
        var isImporting: Bool { importing == true || (connected && lastRunAt == nil) }

        /// The first pass goes through every past meeting and adds only the missing ones.
        static let firstPass = "Checking past meetings"
        var scheduleVerb: String { isImporting ? "is checking past meetings," : "checks" }

        /// The row's value once connected.
        var rowValue: String { isImporting ? "Checking…" : "Every 15 minutes" }

        /// "312 meetings in your vault, 4 new": as many as the type's page
        /// lists, whoever wrote them, and during the first pass how many of
        /// them Kore Cloud added. A device that has none of them yet says
        /// what Kore Cloud holds.
        @MainActor func meetingsLine(in store: VaultStore) -> String {
            let type = NoteType.fold(settings?.type ?? GranolaCloud.defaults.type)
            // An empty key would count the notes with no type.
            let here = type.isEmpty ? 0 : store.noteCount(ofType: type)
            let total = here > 0 ? here : notes ?? 0
            guard total > 0 else { return "No meeting notes yet" }
            let line = total == 1 ? "1 meeting in your vault" : "\(total.formatted()) meetings in your vault"
            let new = created ?? 0
            return isImporting && new > 0 && new < total ? "\(line), \(new.formatted()) new" : line
        }

        /// "Every 15 minutes · Granola", the folder new meeting notes go to.
        var scheduleLine: String { "Every 15 minutes · \(settings?.folder ?? ConnectorDef.granola.defaultFolder)" }
    }

    /// What the Worker offers (GRANOLA_NOTE_SHAPE), for the fixtures and tests.
    static let offers = ConnectorOffers(
        patternFields: ConnectorDef.granola.patternFields, daily: true,
        properties: [.init(key: "date", label: "Date"), .init(key: "time", label: "Time"), .init(key: "attendees", label: "Attendees"),
                     .init(key: "granola_folders", label: "Granola folders"), .init(key: "granola_url", label: "Granola link")],
        sections: [.init(id: "summary", label: "Summary", on: true), .init(id: "my_notes", label: "My notes", on: false),
                   .init(id: "transcript", label: "Transcript", on: false)])

    static let defaults = offers.defaults(folder: ConnectorDef.granola.defaultFolder, pattern: ConnectorDef.granola.defaultPattern,
                                          type: "Granola", tags: ConnectorDef.granola.defaultTags, daily: .key(ConnectorDef.granola.dailyHeading))

    /// This device's Granola settings (the vault's `.kore.json`), sent with
    /// the key so Kore Cloud keeps the vault's layout: folder, file name, tags,
    /// the daily link, and whether My notes and the transcript join the
    /// summary. The Worker checks them; a bad one connects nothing.
    static func layout(_ device: ConnectorSettings) -> ConnectorShapeChange {
        let def = ConnectorDef.granola
        let on = ["summary": true, "my_notes": device.options["privateNotes"] == true, "transcript": device.options["transcript"] == true]
        return ConnectorShapeChange(folder: device.folder ?? def.defaultFolder, pattern: device.pattern ?? def.defaultPattern,
                                    tags: device.tags ?? def.defaultTags,
                                    daily: device.dailyLink ? .key(device.dailyHeading ?? def.dailyHeading) : .off,
                                    body: offers.sections.map { NoteSection(id: $0.id, on: on[$0.id] ?? $0.on) })
    }

    struct ConnectBody: Encodable {
        let token: String
        let timeZone: String
        let settings: ConnectorShapeChange
    }

    /// Checks the key with Granola (on Kore Cloud), keeps it there and starts the first pass.
    static func connect(_ client: CloudClient, token: String, settings: ConnectorShapeChange) async throws -> Status {
        let body = try JSONEncoder().encode(ConnectBody(token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                                                        timeZone: TimeZone.current.identifier, settings: settings))
        do {
            return try await client.request("/granola/connect", method: "POST", body: body)
        } catch CloudError.http(400, let body, _) {
            throw ConnectorShapeRules.Problem(message: CloudError.reason(body) ?? "Granola rejected the API key")
        }
    }

    /// Whether Kore Cloud already holds Granola: then this device's own
    /// connector is retired (`ConnectorSync`), so no meeting lands twice.
    /// Nil when Kore Cloud can't say (none, too old, unreachable): the device
    /// connector goes on as before.
    static func held(_ access: CloudAccess?) async -> Bool? {
        guard let access else { return nil }
        let status: Status? = try? await CloudClient(access: access).request("/granola/status")
        return status?.connected
    }
}

/// The Granola row of Connected apps once Kore Cloud is there, as Mac and iPhone both draw it.
typealias GranolaCloudModel = CloudSyncModel<GranolaCloud.Status>

extension CloudSyncModel where Status == GranolaCloud.Status {
    /// `-KoreGranolaCloudFixture off|checking|connected` draws that state with no Kore Cloud.
    convenience init() {
        self.init(route: "/granola", fixtureKey: "KoreGranolaCloudFixture") {
            ["off": .off,
             "checking": .init(connected: true, importing: true, created: 4, timeZone: "Europe/Rome",
                               lastRunAt: Date.now.addingTimeInterval(-3 * 60).formatted(.iso8601),
                               settings: GranolaCloud.defaults, offers: GranolaCloud.offers, notes: 64),
             "connected": .init(connected: true, importing: false, created: 86, timeZone: "Europe/Rome",
                                lastRunAt: Date.now.addingTimeInterval(-3 * 60).formatted(.iso8601),
                                settings: GranolaCloud.defaults, offers: GranolaCloud.offers, notes: 86)]
        }
    }

    /// Hands the key and this vault's Granola layout to Kore Cloud, then
    /// retires the device connector; true once Kore Cloud has it.
    func connect(token: String, device: ConnectorSettings) async -> Bool {
        #if DEBUG
        if fixture != nil {
            if token.hasSuffix("bad-token") { fail("Granola rejected the API key"); return false }
            show(.init(connected: true, importing: false, created: 0, settings: GranolaCloud.defaults, offers: GranolaCloud.offers, notes: 0))
            return true
        }
        #endif
        let layout = GranolaCloud.layout(device)
        guard let answer = await run({ try await GranolaCloud.connect(CloudClient(access: $0), token: token, settings: layout) }) else { return false }
        show(answer)
        ConnectorSync.shared.retire(.granola)
        return true
    }
}
