import Foundation

/// The X bookmark sync, which runs on Kore Cloud (Worker 0.10.0,
/// apps/cloud/src/x-routes.ts): every 15 minutes it reads the bookmarks of
/// the connected X account and writes each new one as a note of the X type
/// in `Input/X`. This device only connects it, shows how it is doing, runs it
/// now and disconnects it, with its own device key. Mac and iPhone share it.
enum XBookmarks {
    /// What `GET /x/status` (and `POST /x/sync`) answer.
    struct Status: ConnectorShapeStatus {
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
        /// Where and how the posts are written, and Apply; only while connected.
        var settings: ConnectorShape?
        var offers: ConnectorOffers?
        var notes: Int?
        var applying: ApplyProgress?
        var lastApplied: ApplyResult?

        static let off = Status(connected: false)
        static let source = ConnectorSource(label: "X", idKey: "id",
                                            example: ["title": "Naval - Seek wealth, not money", "author": "Naval", "handle": "naval", "date": "2026-12-20"],
                                            defaultPattern: "{title}", dailyHeading: "Links")

        /// "143 posts saved", or nil before the first.
        var savedLine: String? {
            guard let imported, imported > 0 else { return nil }
            return imported == 1 ? "1 post saved" : "\(imported) posts saved"
        }
    }

    /// What the Worker offers (X_NOTE_SHAPE), for the fixtures and tests.
    static let offers = ConnectorOffers(
        patternFields: ["title", "author", "handle", "date"], daily: true,
        properties: [.init(key: "url", label: "URL"), .init(key: "author", label: "Author"), .init(key: "handle", label: "Handle"),
                     .init(key: "published", label: "Published"), .init(key: "raccolta", label: "Folder on X"),
                     .init(key: "source", label: "Saved from"), .init(key: "captured", label: "Saved on")],
        sections: [.init(id: "card", label: "Post", on: true), .init(id: "own_notes", label: "My notes", on: true)])

    /// The posts Kore Cloud writes when nothing is changed.
    static let defaults = offers.defaults(folder: "Input/X", pattern: "{title}", type: "X", tags: [], daily: .key("Links"))

    struct Problem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Where X sends the browser back: the address to register in the X developer app.
    static func callbackURL(_ access: CloudAccess) -> String { access.url + "/x/callback" }

    /// The developer portal page where the app and its Client ID live.
    static let developerPortal = URL(string: "https://developer.x.com/en/portal/dashboard")!

    /// Starts the sign-in: the page to open in the system browser, where the
    /// user allows Kore on X; X then returns to Kore Cloud, never to the app.
    static func connect(_ client: CloudClient, clientId: String, clientSecret: String?) async throws -> URL {
        struct Body: Encodable { let clientId: String; let clientSecret: String?; let timeZone: String }
        struct Answer: Decodable { let authorizeUrl: String }
        let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = try JSONEncoder().encode(Body(clientId: clientId.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 clientSecret: secret?.isEmpty == false ? secret : nil, timeZone: TimeZone.current.identifier))
        let answer: Answer = try await client.request("/x/connect", method: "POST", body: body)
        guard let url = URL(string: answer.authorizeUrl), url.scheme == "https" else { throw Problem(message: "Kore Cloud sent no X sign-in page. Try again.") }
        return url
    }
}

/// The X row of Integrations, as Mac and iPhone both draw it.
typealias XBookmarksModel = CloudSyncModel<XBookmarks.Status>

extension CloudSyncModel where Status == XBookmarks.Status {
    /// `-KoreXFixture off|connected` draws that state with no Kore Cloud.
    convenience init() {
        self.init(route: "/x", fixtureKey: "KoreXFixture") {
            ["off": .off,
             "connected": .init(connected: true, username: "mariomiletta", backfilled: true, imported: 143, monthReads: 212,
                                monthReadCap: 10_000, lastRunAt: Date.now.addingTimeInterval(-6 * 60).formatted(.iso8601), lastError: nil,
                                settings: XBookmarks.defaults, offers: XBookmarks.offers, notes: 143)]
        }
    }

    var callbackURL: String? { access.map(XBookmarks.callbackURL) }

    /// The X page that asks the user to allow Kore, for the system browser.
    func connect(clientId: String, clientSecret: String) async -> URL? {
        await run { try await XBookmarks.connect(CloudClient(access: $0), clientId: clientId, clientSecret: clientSecret) }
    }
}
