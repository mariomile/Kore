import Foundation

// Kore Cloud's sync API as the Mac uses it (packages/core/src/cloud/client.ts,
// apps/cloud/src/sync.ts and devices.ts): a change feed, compare-and-swap
// pushes, and the pairing claim that gives this iPhone its own device key.

/// This iPhone's place in one Kore Cloud: the Worker and its device key,
/// kept in the Keychain (service "kore"), never in the vault.
struct CloudAccess: Codable, Equatable, Sendable {
    let url: String
    let key: String
    let deviceId: String
    let deviceName: String

    var host: String { URL(string: url)?.host ?? url }

    init(url: String, key: String, deviceId: String, deviceName: String) {
        self.url = url
        self.key = key
        self.deviceId = deviceId
        self.deviceName = deviceName
    }

    /// Also reads the entry Kore (Tauri) for iPhone keeps under the same
    /// name (`deviceSchema`, packages/core/src/cloud/app.ts), which has no
    /// device name, so moving to Native keeps the pairing.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        key = try c.decode(String.self, forKey: .key)
        deviceId = try c.decode(String.self, forKey: .deviceId)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? "iPhone"
    }

    private enum CodingKeys: String, CodingKey { case url, key, deviceId, deviceName }

    // The Mac keychain is shared with the Kore app (Tauri), whose own entries
    // are "kore-cloud" and, on a paired device, "kore-cloud-device": this app
    // keeps its device key apart so neither reads or deletes the other's.
    #if os(macOS)
    private static let account = "kore-native-mac-cloud-device"
    #else
    private static let account = "kore-cloud-device"
    #endif

    /// Harness only: a debug build of the Mac started with
    /// `-KoreDemoKoreCloudURL` and `-KoreDemoKoreCloudKey` is on that test
    /// Cloud, and leaves the login keychain as it is.
    static var demo: CloudAccess? {
        #if DEBUG && os(macOS)
        guard let url = UserDefaults.standard.string(forKey: "KoreDemoKoreCloudURL"),
              let key = UserDefaults.standard.string(forKey: "KoreDemoKoreCloudKey") else { return nil }
        return CloudAccess(url: url, key: key, deviceId: "demo", deviceName: "Mac")
        #else
        return nil
        #endif
    }

    /// Nil too when the Keychain can't be read now (an iPhone not unlocked
    /// since it restarted): not a reason to forget the pairing.
    static var saved: CloudAccess? {
        get { demo ?? Keychain.string(account).flatMap { try? JSONDecoder().decode(CloudAccess.self, from: Data($0.utf8)) } }
        set { if demo == nil { Keychain.setString(newValue.flatMap { try? String(decoding: JSONEncoder().encode($0), as: UTF8.self) }, account, whileLocked: true) } }
    }

    #if !os(macOS)
    /// A key filed before 0.3.54 could be read only with the iPhone unlocked,
    /// so a wake in the background found none. Moved over once per launch,
    /// the first time this is read.
    static let allowedWhileLocked = Keychain.allowWhileLocked(account)
    #endif
}

/// One entry of the change feed; `source == nil` is a deletion.
struct CloudChange: Codable, Sendable {
    let path: String
    let source: String?
    let version: Int
    let seq: Int
    /// The agent that wrote it, or nil for the owner and the devices.
    let author: String?
    /// The reason the agent gave (Worker 0.8.3+), and when it wrote.
    var why: String? = nil
    var updatedAt: String? = nil
    /// A deletion that is half of a move: where the note went (Worker 0.8.7).
    var movedTo: String? = nil
}

/// A page of a Kore Cloud feed, of notes or of files.
struct CloudPage<Change: Decodable & Sendable>: Decodable, Sendable {
    let changes: [Change]
    let cursor: Int
    let more: Bool
}

typealias CloudChangePage = CloudPage<CloudChange>

/// One compare-and-swap write; `source == nil` deletes. No `meta`: the
/// Worker then indexes the note with Kore's own parser, so search on the
/// Mac and for agents reads it exactly as a Mac write.
struct CloudWrite: Encodable, Sendable {
    let path: String
    let source: String?
    /// The version this device last saw; 0 for a note it believes is new.
    let baseVersion: Int
    /// With a deletion: the note became private, so Kore Cloud forgets its
    /// kept versions too (Worker 0.8.5; older Workers ignore it).
    var purge = false
    /// Why this app wrote it (a restore): Kore Cloud then always keeps the
    /// text it replaces (Worker 0.8.6; older Workers ignore it).
    var why: String? = nil
    /// The agent on this device that wrote it (Worker 0.26.0; older ones
    /// ignore it); nil for the owner.
    var author: String? = nil

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(path, forKey: .path)
        try c.encode(source, forKey: .source) // a deletion must send `null`, not leave it out
        try c.encode(baseVersion, forKey: .baseVersion)
        if purge { try c.encode(true, forKey: .purge) }
        if let why { try c.encode(String(why.prefix(200)), forKey: .why) }
        try c.encodeIfPresent(author, forKey: .author)
    }

    private enum CodingKeys: String, CodingKey { case path, source, baseVersion, purge, why, author }
}

/// What Kore Cloud did with one write.
enum CloudWriteResult: Decodable, Sendable {
    case ok(version: Int)
    case conflict(version: Int, source: String?)
    case rejected(reason: String)

    private enum CodingKeys: String, CodingKey { case status, version, source, reason }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .status) {
        case "ok": self = .ok(version: try c.decode(Int.self, forKey: .version))
        case "conflict": self = .conflict(version: try c.decode(Int.self, forKey: .version), source: try c.decodeIfPresent(String.self, forKey: .source))
        default: self = .rejected(reason: (try? c.decode(String.self, forKey: .reason)) ?? "unknown")
        }
    }
}

/// What Kore Cloud answers to one push, of notes or of files.
struct CloudAnswer<Result: Decodable & Sendable>: Decodable, Sendable {
    /// Deletions it held back.
    struct Paused: Decodable, Sendable { let deleted: Int; let tracked: Int }
    let results: [Result]
    let paused: Paused?
}

typealias CloudPushResult = CloudAnswer<CloudWriteResult>

/// A device that syncs with this Kore Cloud (`GET /devices`, apps/cloud/src/devices.ts).
struct CloudDevice: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    /// `mac`, `iphone` or `ipad`.
    let kind: String
    let lastSeenAt: String

    var lastSeen: Date? {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: lastSeenAt) ?? plain.date(from: lastSeenAt)
    }
}

/// What `GET /devices` answers: the devices and the database's size.
struct CloudDevices: Decodable, Sendable {
    struct Storage: Decodable, Sendable {
        /// What the database holds, split (Worker 0.8.6+; absent before).
        struct Parts: Decodable, Sendable { let notes: Int; let history: Int; let trash: Int }
        let usedBytes: Int
        let limitBytes: Int
        /// `free` or `paid`, the account's Workers plan as the owner's Mac read it.
        let plan: String?
        let parts: Parts?
    }
    /// PDFs, images and other attachments in R2, against its own free tier.
    struct Files: Decodable, Sendable { let usedBytes: Int; let limitBytes: Int }
    let devices: [CloudDevice]
    let storage: Storage?
    /// Nil while R2 file storage is off on the account (or on older Workers).
    let files: Files?
}

/// An agent approved on Kore Cloud's consent page (`GET /agents`).
struct CloudAgent: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// Where it signed in from (`claude.ai`, `chatgpt.com`); absent on older Workers.
    let host: String?
    /// What it was let in to do; absent on older Workers.
    var access: AgentAccess? = nil
}

enum CloudError: LocalizedError {
    case unreachable(String), expiredCode, http(Int, String, path: String = ""), badLink

    var errorDescription: String? {
        switch self {
        case .unreachable(let host): "Kore Cloud didn't answer at \(host). Check you're online, then try again."
        case .expiredCode: "This code expired or was already used. Show a new one on your Mac."
        // The body (often a Cloudflare HTML page) goes to the log, never on screen.
        case .http(let code, _, _) where code == 401: "This iPhone was disconnected from Kore Cloud. Connect it again from your Mac."
        case .http(let code, let body, let path) where code >= 500: "Kore Cloud had a problem (\(Self.where_(path))\(code)\(Self.cloudflareCode(body).map { ", Cloudflare \($0)" } ?? "")\(Self.reason(body).map { ": \($0)" } ?? "")). Kore tries again in a moment."
        case .http(let code, _, let path): "Kore Cloud answered with an error (\(Self.where_(path))\(code))."
        case .badLink: "That isn't a Kore Cloud pairing link. On your Mac, open Settings, Sync, Add iPhone."
        }
    }
}

extension CloudError {
    /// "/sync/push: " before the status, so the failing call is named.
    fileprivate static func where_(_ path: String) -> String {
        let route = path.split(separator: "?").first.map(String.init) ?? ""
        return route.isEmpty ? "" : route + ": "
    }

    /// The server's own short reason: a JSON `error`, or a plain one-line
    /// body. Never an HTML page.
    static func reason(_ body: String) -> String? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("{"), let data = text.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let error = json["error"] as? String {
            return String(error.prefix(240))
        }
        guard !text.isEmpty, !text.contains("<"), !text.contains("\n"), cloudflareCode(text) == nil else { return nil }
        return String(text.prefix(240))
    }

    /// Cloudflare's own error number in a Worker failure ("error code: 1101",
    /// or its HTML page's "Error 1101"), nil when there is none.
    static func cloudflareCode(_ body: String) -> String? {
        guard let m = body.range(of: #"(?i)error(?: code:)? ?(1\d{3})"#, options: .regularExpression) else { return nil }
        return body[m].components(separatedBy: CharacterSet.decimalDigits.inverted).last { !$0.isEmpty }
    }
}

struct CloudClient: Sendable {
    let access: CloudAccess

    /// Writes per push. The Worker parses at most 5 notes sent without
    /// `meta` per request (`MAX_UNPARSED_PUSH_WRITES`, its CPU budget).
    static let pushBatch = 5
    /// The mass-deletion reason the Worker sends back (`MASS_DELETION_REASON`).
    static let massDeletion = "massDeletion"

    /// Nothing it fetches goes to the shared cache on disk: a photo is saved in
    /// the vault, and notes stay out of the app's caches.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    /// Writes after `since`, oldest first.
    func changes(since: Int, limit: Int = 200) async throws -> CloudChangePage {
        try await request("/sync/changes?since=\(since)&limit=\(limit)")
    }

    /// The devices that sync here and the space used (a device key may read it).
    func devices() async throws -> CloudDevices {
        try await request("/devices")
    }

    /// The agents that connected to this Kore Cloud.
    func agents() async throws -> [CloudAgent] {
        struct Answer: Decodable { let agents: [CloudAgent] }
        let answer: Answer = try await request("/agents")
        return answer.agents
    }

    /// Compare-and-swap writes; `confirmDeletions` is the user's yes to a held mass deletion.
    func push(_ writes: [CloudWrite], confirmDeletions: Bool) async throws -> CloudPushResult {
        struct Body: Encodable { let writes: [CloudWrite]; let confirmDeletions: Bool? }
        let body = try JSONEncoder().encode(Body(writes: writes, confirmDeletions: confirmDeletions ? true : nil))
        return try await request("/sync/push", method: "POST", body: body)
    }

    /// How this app names itself to Kore Cloud (`x-kore-client`, Worker
    /// 0.8.5), so the note history tells two apps on one key apart.
    #if os(macOS)
    static let clientName = "kore-native-mac"
    #else
    static let clientName = "kore-native"
    #endif

    /// One request with the device key, answered as it came.
    func raw(_ path: String, method: String = "GET", body: Data? = nil, type: String? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: URL(string: access.url + path)!)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(access.key)", forHTTPHeaderField: "authorization")
        request.setValue(Self.clientName, forHTTPHeaderField: "x-kore-client")
        if let type { request.setValue(type, forHTTPHeaderField: "content-type") }
        // A blob can be tens of MB: give it time on a slow line.
        if body != nil && type == "application/octet-stream" || path.hasPrefix("/sync/files/blob/") { request.timeoutInterval = 300 }
        return try await Self.send(request, host: access.host)
    }

    /// What the Worker says about itself (`GET /info`): nil when it does not
    /// answer. `files` is true only on a Worker with attachments on (0.8.0
    /// and an R2 bucket); absent on older Workers.
    func info() async -> (version: String?, files: Bool)? {
        struct Info: Decodable { let version: String?; let files: Bool? }
        guard let (data, response) = try? await raw("/info"), response.statusCode == 200,
              let info = try? JSONDecoder().decode(Info.self, from: data) else { return nil }
        return (info.version, info.files == true)
    }

    /// The vault's layout as the Mac published it, for the folders and the
    /// note names here. Nil when no Mac has, or on a Worker older than 0.9.6 (404).
    func layout() async throws -> CloudLayout? {
        struct Answer: Decodable { let layout: CloudLayout }
        do {
            let layout = try await (request("/sync/layout") as Answer).layout
            return layout.isVaultOwn ? layout : nil
        } catch CloudError.http(404, _, _) { return nil }
    }

    /// Takes this device off Kore Cloud's list (`DELETE /devices/<its own id>`,
    /// Worker 0.8.8: 204, or 403 for any other id). Best effort and short:
    /// the status, or nil when nothing answered in time.
    func revokeSelf(timeout: TimeInterval = 4) async -> Int? {
        let id = access.deviceId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? access.deviceId
        return await delete("/devices/" + id, timeout: timeout)
    }

    /// A short best-effort DELETE with the device key: its status, or nil
    /// when Kore Cloud didn't answer in time.
    func delete(_ path: String, timeout: TimeInterval) async -> Int? {
        guard let url = URL(string: access.url + path) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(access.key)", forHTTPHeaderField: "authorization")
        request.setValue(Self.clientName, forHTTPHeaderField: "x-kore-client")
        return try? await Self.send(request, host: access.host).1.statusCode
    }

    /// `timeout` is for a call Kore Cloud answers only when its work is done.
    func request<T: Decodable>(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval? = nil) async throws -> T {
        var request = URLRequest(url: URL(string: access.url + path)!)
        if let timeout { request.timeoutInterval = timeout }
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(access.key)", forHTTPHeaderField: "authorization")
        request.setValue(Self.clientName, forHTTPHeaderField: "x-kore-client")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let (data, response) = try await Self.send(request, host: access.host)
        guard response.statusCode == 200 else {
            // Cloudflare's HTML page names its error ("Error 1101") well past
            // the head: keep enough of it to find the code, log only the start.
            let body = String(decoding: data.prefix(8000), as: UTF8.self)
            print("[kore-native] Kore Cloud \(path): HTTP \(response.statusCode) \(body.prefix(300))")
            throw CloudError.http(response.statusCode, body, path: path)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func send(_ request: URLRequest, host: String) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, response as! HTTPURLResponse)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CloudError.unreachable(host)
        }
    }

    // MARK: Pairing

    /// The Worker and code in a pairing link: `kore://pair?url=…&code=…`
    /// (the Mac's QR code), also as `korenative://pair?…`. Only https
    /// Workers, except a `wrangler dev` Worker on this machine in debug builds.
    static func parsePairingLink(_ raw: String) -> (url: String, code: String)? {
        // Pasted from a message or a note, the link can sit inside other
        // text, in quotes or angle brackets, or wrapped over several lines:
        // from its start, join the pieces after it until they make a link.
        let lower = raw.lowercased()
        guard let start = ["kore://", "korenative://"].compactMap({ lower.range(of: $0)?.lowerBound }).min() else { return nil }
        let pieces = raw[start...].split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        var joined = ""
        for piece in pieces.prefix(8) {
            joined += piece
            let trimmed = joined.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’<>()[]{}.,;:!?"))
            if let found = parseExactPairingLink(trimmed) { return found }
        }
        return nil
    }

    private static func parseExactPairingLink(_ raw: String) -> (url: String, code: String)? {
        guard let link = URLComponents(string: raw),
              ["kore", "korenative"].contains(link.scheme?.lowercased() ?? ""), link.host?.lowercased() == "pair",
              let url = link.queryItems?.first(where: { $0.name == "url" })?.value,
              let code = link.queryItems?.first(where: { $0.name == "code" })?.value?.lowercased(),
              code.range(of: "^[0-9a-f]{16,128}$", options: .regularExpression) != nil,
              let worker = origin(url) else { return nil }
        return (worker, code)
    }

    /// A Worker's address as an origin (`https://host`), or nil when a key
    /// must not go there: only https, except a `wrangler dev` Worker on this
    /// machine in debug builds.
    static func origin(_ url: String) -> String? {
        guard let worker = URLComponents(string: url), let scheme = worker.scheme?.lowercased(), let host = worker.host?.lowercased(),
              worker.user == nil, worker.password == nil else { return nil }
        var secure = scheme == "https"
        #if DEBUG
        secure = secure || (scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host))
        #endif
        guard secure else { return nil }
        let port = worker.port.map { ":\($0)" } ?? ""
        let printedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "\(scheme)://\(printedHost)\(port)"
    }

    /// Trades a pairing code for this device's own key. The code works once.
    static func claim(url: String, code: String, name: String) async throws -> CloudAccess {
        struct Claim: Encodable {
            let code: String
            let name: String
            // Kore Cloud's device kinds: the Mac app joins as a Mac.
            #if os(macOS)
            let kind = "mac"
            #else
            let kind = "iphone"
            #endif
        }
        struct Answer: Decodable {
            struct Device: Decodable { let id: String; let name: String }
            let device: Device
            let key: String
        }
        var request = URLRequest(url: URL(string: url + "/devices/claim")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(Claim(code: code, name: name))
        let host = URL(string: url)?.host ?? url
        let (data, response) = try await send(request, host: host)
        if response.statusCode == 410 { throw CloudError.expiredCode }
        guard response.statusCode == 200 else { throw CloudError.http(response.statusCode, String(decoding: data.prefix(300), as: UTF8.self)) }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        return CloudAccess(url: url, key: answer.key, deviceId: answer.device.id, deviceName: answer.device.name)
    }
}
