import Network
import XCTest
@testable import Kore_Native

/// A Kore Cloud Worker over real HTTP on this machine (never a real one):
/// enough of `/devices` and `/sync` for a phone to pair, pull its first
/// notes and leave. `selfRevoke` is Worker 0.8.8, where a device may delete
/// its own id; off, it answers 401 as older Workers do.
final class FakeWorker: @unchecked Sendable {
    struct Device { let id: String; let name: String; let kind: String; let key: String }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-worker")
    private let lock = NSLock()
    private var _devices: [Device] = []
    private var codes: Set<String> = []
    private var _pushed: [(path: String, deleted: Bool)] = []
    /// Every write a device pushed, and whether it was a deletion.
    var pushed: [(path: String, deleted: Bool)] { lock.withLock { _pushed } }
    let selfRevoke: Bool
    private var _failing = false
    /// Every sync call answers 500, as a Kore Cloud in trouble.
    var failing: Bool { get { lock.withLock { _failing } } set { lock.withLock { _failing = newValue } } }
    private var _silent = false
    /// Every call is taken and none is answered, as on a line that died.
    var silent: Bool { get { lock.withLock { _silent } } set { lock.withLock { _silent = newValue } } }
    /// The apps that named themselves on a call with a device key (`x-kore-client`);
    /// "none" for a call that didn't.
    private var _clients: Set<String> = []
    var clients: Set<String> { lock.withLock { _clients } }
    /// Silent push (Worker 0.9.4): the APNs token each device gave, by id.
    let push: Bool
    private var _tokens: [String: String] = [:]
    var tokens: [String: String] { lock.withLock { _tokens } }
    /// The device calls in order (`DELETE /devices/push-token`, `DELETE /devices/<id>`…).
    private var _calls: [String] = []
    var calls: [String] { lock.withLock { _calls } }
    /// Where the change feed is now.
    var seq: Int { lock.withLock { log.count } }
    /// Every write Kore Cloud holds, in order: its place is the change's seq.
    private var log: [(path: String, source: String, version: Int)]

    /// `notes` are what a first pull brings down.
    init(selfRevoke: Bool, push: Bool = false, notes: [String: String] = ["Welcome from the Mac.md": "# Welcome\n\nWritten on the Mac.\n"]) throws {
        self.selfRevoke = selfRevoke
        self.push = push
        log = notes.keys.sorted().map { (path: $0, source: notes[$0] ?? "", version: 1) }
        listener = try NWListener(using: .tcp, on: .any)
    }

    /// The types' order and the pins (Worker 0.30.0); nil is an older Worker.
    private var _organization: (version: Int, held: [String: Any])?
    var organization: (version: Int, held: [String: Any])? {
        get { lock.withLock { _organization } }
        set { lock.withLock { _organization = newValue } }
    }
    /// Another device's change, right before the next one is put.
    var organizedMeanwhile: [String: Any]?
    /// The next one put is kept, and its answer lost on the way.
    var losesAnAnswer = false

    private func organize(_ request: Request) -> (Int, Data) {
        guard let there = organization else { return (404, json(["error": "not found"])) }
        if request.method == "GET" { return (200, json(["version": there.version, "organization": there.held])) }
        if let meanwhile = organizedMeanwhile {
            organizedMeanwhile = nil
            organization = (there.version + 1, meanwhile)
        }
        let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
        guard let held = body?["organization"] as? [String: Any], let now = organization, body?["base"] as? Int == now.version else { return (409, json(["error": "changed meanwhile"])) }
        organization = (now.version + 1, held)
        if losesAnAnswer {
            losesAnAnswer = false
            return (502, Data())
        }
        return (200, json(["version": now.version + 1]))
    }

    /// The apps let in, by grant id, and one request waiting (Worker 0.16.0):
    /// its number is 47 and any answer ends it.
    private var _agents: [String: [String: Any]] = [:]
    private var _asking: String?
    private var _answers: [String] = []
    var agentIDs: [String] { lock.withLock { _agents.keys.sorted() } }
    /// What the device answered: `allow 47 write`, `deny`.
    var answers: [String] { lock.withLock { _answers } }

    func letIn(_ id: String, name: String, host: String?, access: String?) {
        lock.withLock { _agents[id] = ["id": id, "name": name, "host": host ?? NSNull(), "access": access ?? NSNull(), "createdAt": "2026-12-22T00:00:00Z"] }
    }

    func ask(_ id: String) { lock.withLock { _asking = id } }

    var devices: [Device] { lock.withLock { _devices } }

    /// The Mac removes every device from its list.
    func removeDevices() { lock.withLock { _devices.removeAll() } }

    /// Another device's write, for the next pull to bring down.
    func put(_ path: String, _ source: String) {
        lock.withLock { log.append((path: path, source: source, version: log.filter { $0.path == path }.count + 1)) }
    }

    /// Starts listening on 127.0.0.1; answers the Worker's base URL.
    func start() async throws -> String {
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        let ready = AsyncStream<UInt16> { continuation in
            listener.stateUpdateHandler = { [weak self] state in
                if case .ready = state, let port = self?.listener.port?.rawValue { continuation.yield(port); continuation.finish() }
            }
        }
        listener.start(queue: queue)
        for await port in ready { return "http://127.0.0.1:\(port)" }
        throw URLError(.cannotConnectToHost)
    }

    func stop() { listener.cancel() }

    /// A fresh pairing code, as `POST /devices/pair` makes one: 24 random bytes in hex.
    func startPairing() -> String {
        let code = (0..<24).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        lock.withLock { _ = codes.insert(code) }
        return code
    }

    // MARK: HTTP

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            let closed = done || error != nil
            if !self.silent, let request = Self.parse(buffer) {
                let (status, body) = self.answer(request)
                var head = "HTTP/1.1 \(status) X\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
                if !body.isEmpty { head += "Content-Type: application/json\r\n" }
                connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            } else if closed {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private struct Request { let method: String; let path: String; let headers: [String: String]; let body: Data }

    private static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = head[0].split(separator: " ")
        guard start.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in head.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[end.upperBound...]
        guard body.count >= length else { return nil }
        return Request(method: String(start[0]), path: String(start[1]), headers: headers, body: Data(body.prefix(length)))
    }

    private func json(_ value: Any) -> Data { (try? JSONSerialization.data(withJSONObject: value)) ?? Data() }

    private func answer(_ request: Request) -> (Int, Data) {
        let key = request.headers["authorization"].map { String($0.dropFirst("Bearer ".count)) }
        let caller = lock.withLock { _devices.first { $0.key == key } }
        if caller != nil { lock.withLock { _ = _clients.insert(request.headers["x-kore-client"] ?? "none") } }
        let path = request.path.split(separator: "?").first.map(String.init) ?? request.path
        switch (request.method, path) {
        case ("POST", "/devices/claim"):
            let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
            guard let code = body?["code"] as? String, let name = body?["name"] as? String, let kind = body?["kind"] as? String else { return (400, Data()) }
            guard lock.withLock({ codes.remove(code) }) != nil else { return (410, json(["error": "this code expired or was already used"])) }
            let device = Device(id: UUID().uuidString.lowercased(), name: name, kind: kind, key: UUID().uuidString + UUID().uuidString)
            lock.withLock { _devices.append(device) }
            return (200, json(["device": ["id": device.id, "name": device.name], "key": device.key]))
        case ("GET", "/info"):
            return (200, json(["version": selfRevoke ? "0.8.8" : "0.8.7"]))
        case _ where caller == nil:
            return (401, json(["error": "unauthorized"]))
        case _ where path.hasPrefix("/devices/") && request.method != "GET":
            lock.withLock { _calls.append("\(request.method) \(path)") }
            return devices(request, path: path, caller: caller)
        case ("GET", "/agents"):
            return (200, json(["agents": lock.withLock { _agents.keys.sorted().compactMap { _agents[$0] } }]))
        case ("DELETE", _) where path.hasPrefix("/agents/"):
            let id = String(path.dropFirst("/agents/".count)).removingPercentEncoding ?? ""
            lock.withLock { _agents[id] = nil }
            return (204, Data())
        case _ where path.hasPrefix("/approvals/"):
            return approval(request, id: String(path.dropFirst("/approvals/".count)))
        case _ where failing && path.hasPrefix("/sync/"):
            return (500, json(["error": "down"]))
        case ("GET", "/devices"):
            let list = devices.map { ["id": $0.id, "name": $0.name, "kind": $0.kind, "createdAt": "2026-12-13T00:00:00Z", "lastSeenAt": "2026-12-13T00:00:00Z"] }
            return (200, json(["devices": list, "storage": NSNull(), "files": NSNull()]))
        case ("GET", "/sync/changes"):
            let since = Int(request.path.components(separatedBy: "since=").last?.split(separator: "&").first ?? "0") ?? 0
            let rows = lock.withLock { log }.enumerated().map { ($0.offset + 1, $0.element) }.filter { $0.0 > since }
            let changes = rows.map { ["path": $0.1.path, "source": $0.1.source, "version": $0.1.version, "seq": $0.0] as [String: Any] }
            return (200, json(["changes": changes, "cursor": rows.last?.0 ?? since, "more": false]))
        case (_, "/sync/organization"):
            return organize(request)
        case ("POST", "/sync/push"):
            let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
            let writes = body?["writes"] as? [[String: Any]] ?? []
            lock.withLock { _pushed += writes.map { (path: $0["path"] as? String ?? "", deleted: $0["source"] is NSNull) } }
            return (200, json(["results": writes.map { _ in ["status": "ok", "version": 1] }]))
        default:
            return (404, json(["error": "not found"]))
        }
    }

    private func approval(_ request: Request, id: String) -> (Int, Data) {
        guard lock.withLock({ _asking }) == id else { return (410, json(["error": "this request has ended"])) }
        if request.method == "GET" {
            return (200, json(["id": id, "name": "ChatGPT", "host": "chatgpt.com", "numbers": [12, 47, 83], "expiresAt": "2099-01-01T00:00:00Z"]))
        }
        let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
        let number = body?["number"] as? Int
        lock.withLock {
            _asking = nil
            _answers.append([body?["decision"] as? String, number.map(String.init), body?["access"] as? String].compactMap(\.self).joined(separator: " "))
        }
        return number == nil || number == 47 ? (204, Data()) : (409, json(["error": "that is not the number on the page"]))
    }

    /// A device's own calls under /devices/: the push token, and leaving.
    private func devices(_ request: Request, path: String, caller: Device?) -> (Int, Data) {
        guard let caller else { return (401, json(["error": "unauthorized"])) }
        switch (request.method, path) {
        case ("POST", "/devices/push-token") where push:
            let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
            guard let token = body?["token"] as? String, body?["env"] as? String == "sandbox", body?["topic"] is String else { return (400, Data()) }
            lock.withLock { _tokens[caller.id] = token }
            return (204, Data())
        case ("DELETE", "/devices/push-token") where push:
            lock.withLock { _tokens[caller.id] = nil }
            return (204, Data())
        case ("POST", "/devices/activity-token") where push:
            let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
            guard body?["token"] is String, body?["env"] as? String == "sandbox", body?["topic"] is String, ["start", "update"].contains(body?["kind"] as? String) else { return (400, Data()) }
            return (204, Data())
        case ("DELETE", "/devices/activity-token") where push:
            return (204, Data())
        case ("DELETE", _):
            guard selfRevoke else { return (401, json(["error": "unauthorized"])) }
            let id = String(path.dropFirst("/devices/".count)).removingPercentEncoding ?? ""
            guard id == caller.id else { return (403, json(["error": "forbidden"])) }
            lock.withLock {
                _devices.removeAll { $0.id == id }
                _tokens[id] = nil
            }
            return (204, Data())
        default:
            return (404, json(["error": "not found"]))
        }
    }
}

/// Pairing as Mario does it: the Mac's Add iPhone copies a link, Native takes
/// it, joins, pulls its first notes, and on Disconnect leaves Kore Cloud's list.
@MainActor
final class PairingFlowTests: XCTestCase {
    private let code = String(repeating: "0a1b2c3d", count: 6)

    /// The link exactly as Tauri master makes it (`pairingLink`:
    /// `kore://pair?` + URLSearchParams, which form-encodes the URL).
    private func tauriLink(url: String, code: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "*-._")
        let encoded = url.addingPercentEncoding(withAllowedCharacters: allowed)!
        return "kore://pair?url=\(encoded)&code=\(code)"
    }

    func testEveryFormOfThePairingLinkParses() {
        let worker = "https://kore-cloud.example.workers.dev"
        let link = tauriLink(url: worker, code: code)
        let forms = [
            link,
            "kore://pair?url=\(worker)&code=\(code)", // the URL left unencoded
            "korenative://pair?url=\(worker)&code=\(code)", // Native's own scheme
            "  \(link)\n", // whitespace around it
            "Open this on your iPhone: \(link) (works once, for ten minutes).", // inside text
            "<\(link)>", // in angle brackets, as some mail apps paste it
            "“\(link)”", // in smart quotes
            String(link.prefix(40)) + "\n" + String(link.dropFirst(40)), // wrapped over two lines
            link.replacingOccurrences(of: code, with: code.uppercased()), // an upper-case code
        ]
        for form in forms {
            let parsed = CloudClient.parsePairingLink(form)
            XCTAssertEqual(parsed?.url, worker, "parses: \(form)")
            XCTAssertEqual(parsed?.code, code, "code of: \(form)")
        }
        XCTAssertNil(CloudClient.parsePairingLink("kore://pair?url=http://kore.example&code=\(code)"), "a plain-http Worker off this machine")
        XCTAssertNil(CloudClient.parsePairingLink("kore://pair?url=\(worker)&code=xyz"), "a code that isn't one")
        XCTAssertNil(CloudClient.parsePairingLink("https://example.com/hello"), "not a pairing link")
    }

    private func store() throws -> (VaultStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (VaultStore(vault: Vault(root: root), id: "device:Vaults/Pair-\(UUID().uuidString.prefix(6))"), root)
    }

    private func keepingPairing(_ body: () async throws -> Void) async rethrows {
        let saved = CloudAccess.saved, paired = UserDefaults.standard.string(forKey: "cloud.vault")
        defer {
            CloudAccess.saved = saved
            UserDefaults.standard.set(paired, forKey: "cloud.vault")
        }
        try await body()
    }

    /// Link from the Mac, connected, first pull done, Disconnect: the device
    /// is gone from Kore Cloud's list (Worker 0.8.8).
    func testPairPullAndDisconnectLeavesTheDeviceList() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            XCTAssertTrue(cloud.connected)
            XCTAssertEqual(worker.devices.count, 1, "the phone joined")
            let pulled = root.appendingPathComponent("Welcome from the Mac.md")
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: pulled.path) { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertEqual(try? String(contentsOf: pulled, encoding: .utf8), "# Welcome\n\nWritten on the Mac.\n", "the first pull came down")

            let status = await cloud.disconnect()?.value
            XCTAssertEqual(status, 204)
            XCTAssertTrue(worker.devices.isEmpty, "the phone left Kore Cloud's list")
            XCTAssertFalse(cloud.connected)
            XCTAssertNil(CloudAccess.saved, "the key is forgotten here")
            // The note history tells the apps apart by this name (Worker 0.8.5).
            XCTAssertEqual(worker.clients, ["kore-native"], "every call says which app it is")
        }
    }

    /// A link for another Kore Cloud takes over: this iPhone leaves the first
    /// one and pulls from the second.
    func testAnotherKoreCloudTakesOver() async throws {
        let first = try FakeWorker(selfRevoke: true), second = try FakeWorker(selfRevoke: true)
        let firstURL = try await first.start(), secondURL = try await second.start()
        defer { first.stop(); second.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: firstURL, code: first.startPairing()))
            let pulled = root.appendingPathComponent("Welcome from the Mac.md")
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: pulled.path) { try await Task.sleep(for: .milliseconds(100)) }
            try FileManager.default.removeItem(at: pulled)

            try await cloud.connect(link: tauriLink(url: secondURL, code: second.startPairing()))
            XCTAssertEqual(cloud.access?.url, secondURL)
            XCTAssertEqual(CloudAccess.saved?.url, secondURL, "the new key is the one kept")
            for _ in 0..<100 where !(first.devices.isEmpty && FileManager.default.fileExists(atPath: pulled.path)) { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertTrue(first.devices.isEmpty, "the first Kore Cloud no longer lists this iPhone")
            XCTAssertEqual(second.devices.count, 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: pulled.path), "the second one's notes come down from the start")
            cloud.disconnect()
        }
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(done(), what)
    }

    /// iOS starts Kore in the background with the iPhone locked: the Keychain
    /// refuses the key, and sync stayed off until the app was closed by hand.
    /// Refused is "not now": the next wake stays asked, and both coming back to
    /// the app and a later wake read the key again. Another vault never takes it.
    func testAKeyRefusedAtLaunchIsReadAgain() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store(), (otherStore, otherRoot) = try self.store()
            defer { for each in [root, otherRoot] { try? FileManager.default.removeItem(at: each) } }
            let first = KoreCloudSync(store: store)
            try await first.connect(link: tauriLink(url: url, code: worker.startPairing()))
            try await wait("in sync") { if case .synced = first.status { true } else { false } }
            first.suspend()
            let key = try XCTUnwrap(CloudAccess.saved)

            CloudAccess.saved = nil
            let opened = KoreCloudSync(store: store), woken = KoreCloudSync(store: store), other = KoreCloudSync(store: otherStore)
            opened.resume()
            XCTAssertFalse(opened.connected, "the key is refused")
            XCTAssertTrue(BackgroundSync.cloudOn, "the next wake is still asked for")

            CloudAccess.saved = key
            let finished = await woken.refreshInBackground()
            XCTAssertTrue(finished, "a later wake syncs")
            opened.resume()
            XCTAssertTrue(opened.connected)
            try await wait("in sync again") { if case .synced = opened.status { true } else { false } }
            other.resume()
            XCTAssertFalse(other.connected, "the key belongs to the other vault")
            opened.disconnect()
            XCTAssertFalse(BackgroundSync.cloudOn)
        }
    }

    /// What a link means depends on what this iPhone syncs: nothing yet, this
    /// Kore Cloud, another one, another vault, or one that removed it.
    func testALinkAsksBeforeItTakesAnythingOver() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            CloudAccess.saved = nil
            let (store, root) = try store(), (otherStore, otherRoot) = try self.store()
            defer { for each in [root, otherRoot] { try? FileManager.default.removeItem(at: each) } }
            let cloud = KoreCloudSync(store: store)
            XCTAssertEqual(cloud.invite(to: url), .first)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            try await wait("in sync") { if case .synced = cloud.status { true } else { false } }
            XCTAssertEqual(cloud.invite(to: url), .known)
            XCTAssertEqual(cloud.invite(to: "https://other.example"), .replaces)

            let other = KoreCloudSync(store: otherStore)
            XCTAssertEqual(other.invite(to: url), .moves, "another vault is paired")
            XCTAssertEqual(other.invite(to: "https://other.example"), .moves)

            worker.removeDevices()
            cloud.syncSoon(force: true)
            try await wait("the key is refused") { cloud.refused }
            XCTAssertEqual(cloud.invite(to: url), .again)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            try await wait("in sync again") { if case .synced = cloud.status { true } else { false } }
            XCTAssertEqual(cloud.invite(to: url), .known)
            cloud.disconnect()
        }
    }

    /// Kore Cloud moved to another vault here: the first vault's entry leaves
    /// the device list.
    func testAnotherVaultTakesOverTheSameKoreCloud() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store(), (otherStore, otherRoot) = try self.store()
            defer { for each in [root, otherRoot] { try? FileManager.default.removeItem(at: each) } }
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            cloud.suspend()
            let other = KoreCloudSync(store: otherStore)
            XCTAssertFalse(other.connected)
            try await other.connect(link: tauriLink(url: url, code: worker.startPairing()))
            try await wait("one entry, the new one") { worker.devices.map(\.id) == [other.access?.deviceId] }
            try await wait("its notes came down") { FileManager.default.fileExists(atPath: otherRoot.appendingPathComponent("Welcome from the Mac.md").path) }
            other.disconnect()
        }
    }

    /// Leaving a Kore Cloud that kept failing: its retry time is not the new one's.
    func testTheNewKoreCloudDoesNotWaitOutTheOldOnesFailures() async throws {
        let first = try FakeWorker(selfRevoke: true), second = try FakeWorker(selfRevoke: true)
        let firstURL = try await first.start(), secondURL = try await second.start()
        defer { first.stop(); second.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            let cloud = KoreCloudSync(store: store)
            first.failing = true
            try await cloud.connect(link: tauriLink(url: firstURL, code: first.startPairing()))
            @MainActor func failed(after runs: Int) -> Bool {
                if case .failed = cloud.status { cloud.runs.fulls > runs } else { false }
            }
            try await wait("failed as it connected") { failed(after: 0) }
            for round in 1...3 {
                let before = cloud.runs.fulls
                cloud.syncSoon(force: true)
                try await wait("failed again, \(round)") { failed(after: before) }
            }
            let fulls = cloud.runs.fulls
            try await cloud.connect(link: tauriLink(url: secondURL, code: second.startPairing()))
            try await wait("the new one is in sync") { if case .synced = cloud.status { true } else { false } }
            XCTAssertEqual(cloud.runs.fulls, fulls + 1, "one full cycle, at once")
            cloud.disconnect()
        }
    }

    /// A folder opened from Files joins Kore Cloud with a sync record of its
    /// own, from nothing: its notes go up, Kore Cloud's come down, and nothing
    /// is deleted on either side.
    func testAPickedFolderJoinsWithoutDeleting() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try "# Mine\n\nOnly in the folder.\n".write(to: root.appendingPathComponent("Mine.md"), atomically: true, encoding: .utf8)
            let store = VaultStore(vault: Vault(root: root), id: "picked:\(UUID().uuidString)/Folder")
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            let pulled = root.appendingPathComponent("Welcome from the Mac.md")
            for _ in 0..<100 where !(FileManager.default.fileExists(atPath: pulled.path) && worker.pushed.contains { $0.path == "Mine.md" }) {
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: pulled.path), "Kore Cloud's note came down")
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Mine.md").path), "the folder's note stayed")
            XCTAssertTrue(worker.pushed.contains { $0.path == "Mine.md" && !$0.deleted }, "the folder's note went up")
            XCTAssertFalse(worker.pushed.contains { $0.deleted }, "nothing was deleted")
            cloud.disconnect()
        }
    }

    /// An older Worker refuses a device deleting itself (401): Disconnect
    /// still forgets everything here, and the Mac removes it from its list.
    func testDisconnectOnAnOlderWorkerStillForgetsHere() async throws {
        let worker = try FakeWorker(selfRevoke: false)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            let status = await cloud.disconnect()?.value
            XCTAssertEqual(status, 401)
            XCTAssertFalse(cloud.connected)
            XCTAssertNil(CloudAccess.saved)
            XCTAssertEqual(worker.devices.count, 1, "the older Worker still lists it")
        }
    }

    // MARK: Silent push

    private func withPushToken(_ body: () async throws -> Void) async rethrows {
        let saved = KoreCloudSync.pushToken
        KoreCloudSync.pushToken = Data([0xab, 0xcd, 0x01, 0x23])
        defer { KoreCloudSync.pushToken = saved }
        try await body()
    }

    /// Connected, the app gives Kore Cloud its APNs token; Disconnect takes
    /// it back before the device leaves the list (the key still works then).
    func testConnectGivesThePushTokenAndDisconnectTakesItBack() async throws {
        let worker = try FakeWorker(selfRevoke: true, push: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            try await withPushToken {
                let (store, root) = try store()
                defer { try? FileManager.default.removeItem(at: root) }
                let cloud = KoreCloudSync(store: store)
                try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
                let id = try XCTUnwrap(worker.devices.first?.id)
                try await wait("the token is in Kore Cloud") { worker.tokens[id] != nil }
                XCTAssertEqual(worker.tokens[id], "abcd0123")

                let status = await cloud.disconnect()?.value
                XCTAssertEqual(status, 204)
                XCTAssertNil(worker.tokens[id])
                XCTAssertEqual(worker.calls.filter { $0.hasPrefix("DELETE") }, ["DELETE /devices/push-token", "DELETE /devices/activity-token", "DELETE /devices/\(id)"])
            }
        }
    }

    /// A push after the Mac writes brings its note down while the app is in
    /// the background; a push for what is already here pulls nothing.
    func testAPushBringsTheMacsNoteDownAndAnOldOneIsNothingNew() async throws {
        let worker = try FakeWorker(selfRevoke: true, push: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            try await wait("in sync") { if case .synced = cloud.status { true } else { false } }
            cloud.suspend()

            worker.put("From the Mac.md", "# From the Mac\n\nCame with the push.\n")
            let result = await cloud.wake(PushWake(seq: worker.seq))
            XCTAssertEqual(result, .synced)
            XCTAssertEqual(try? String(contentsOf: root.appendingPathComponent("From the Mac.md"), encoding: .utf8), "# From the Mac\n\nCame with the push.\n")

            let again = await cloud.wake(PushWake(seq: worker.seq))
            XCTAssertEqual(again, .nothingNew)
        }
    }

    /// A Live Activity token iOS gave while the key could not be read is sent
    /// by the next wake: nothing else asks for it again.
    func testAWakeSendsTheActivityTokenStillOwed() async throws {
        let worker = try FakeWorker(selfRevoke: true, push: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store(), tokens = AgentIsland.tokens
            defer {
                AgentIsland.tokens = tokens
                try? FileManager.default.removeItem(at: root)
            }
            AgentIsland.tokens = [:]
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            try await wait("in sync") { if case .synced = cloud.status { true } else { false } }
            cloud.suspend()
            XCTAssertFalse(worker.calls.contains("POST /devices/activity-token"))
            AgentIsland.tokens = [.start: "abcd0123"]
            _ = await cloud.wake(PushWake(seq: worker.seq))
            try await wait("the token is in Kore Cloud") { worker.calls.contains("POST /devices/activity-token") }
        }
    }

    /// The types' order and the pins live in a hidden file, which never syncs:
    /// the Mac's were not the iPhone's. They go both ways, and a change made
    /// on each side at once loses neither.
    func testTheOrderOfTypesAndThePinsTravel() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        worker.organization = (3, ["typeOrder": ["trip", "book"], "pinned": [["folder": "Trips", "label": "Away"]], "pinnedPages": ["Pages/Map.html"]])
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
            for tag in ["book", "trip"] { try "---\nkore: tag\n---\n# \(tag)\n".write(to: root.appendingPathComponent("tags/\(tag).md"), atomically: true, encoding: .utf8) }
            try #"{"pinned":[{"type":"book"}],"theme":"ink"}"#.write(to: root.appendingPathComponent(".kore.json"), atomically: true, encoding: .utf8)
            await store.load()
            XCTAssertEqual(store.types.map(\.key), ["book", "trip"])
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            defer { cloud.disconnect() }
            try await wait("the Mac's order shows") { store.types.map(\.key) == ["trip", "book"] }
            XCTAssertEqual(store.pins.map(\.id), ["folder:Trips", "type:book", "page:Pages/Map.html"], "its pins, and the one pinned here before")
            XCTAssertEqual(store.pins.first?.label, "Away")
            try await wait("the pin from here is in Kore Cloud") { worker.organization?.version == 4 }

            store.moveType("book", onto: "trip")
            try await wait("a move goes up") { worker.organization?.held["typeOrder"] as? [String] == ["book", "trip"] }

            worker.organizedMeanwhile = ["typeOrder": ["book", "trip"], "pinned": [["folder": "Work"], ["folder": "Trips"], ["type": "book"]]]
            store.unpin("folder:Trips")
            try await wait("both changes are kept") { store.pins.map(\.id) == ["folder:Work", "type:book"] }
            try await wait("and sent") { VaultOrganization(file: worker.organization?.held ?? [:]).pins.map(\.id) == ["folder:Work", "type:book"] }
            XCTAssertTrue(try String(contentsOf: root.appendingPathComponent(".kore.json"), encoding: .utf8).contains("ink"), "the rest of the file stays")
        }
    }

    /// Kore Cloud took a pin and its answer was lost: taking the pin out
    /// before the two spoke again brought it back, on every device.
    func testAPinTakenOutAfterALostAnswerStaysOut() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        worker.organization = (3, ["pinned": [["folder": "Trips"]]])
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            await store.load()
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            defer { cloud.disconnect() }
            try await wait("Kore Cloud's pin shows") { store.pins.map(\.id) == ["folder:Trips"] }

            worker.losesAnAnswer = true
            store.unpin("folder:Trips")
            try await wait("Kore Cloud took it") { worker.organization?.version == 4 }
            store.pin(VaultPin(kind: .folder, target: "Trips"))
            try await wait("the pin put back is sent") { VaultOrganization(file: worker.organization?.held ?? [:]).pins.map(\.id) == ["folder:Trips"] }
            XCTAssertEqual(store.pins.map(\.id), ["folder:Trips"])
        }
    }

    /// A Worker without Live Activities is asked when the app opens, not at every silent push.
    func testAWakeAsksAnOlderWorkerForNoLiveActivity() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store(), tokens = AgentIsland.tokens
            defer {
                AgentIsland.tokens = tokens
                try? FileManager.default.removeItem(at: root)
            }
            AgentIsland.tokens = [.start: "abcd4567"]
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            func asked() -> Int { worker.calls.count { $0 == "POST /devices/activity-token" } }
            try await wait("in sync") { if case .synced = cloud.status { asked() > 0 } else { false } }
            try await Task.sleep(for: .milliseconds(200))
            cloud.suspend()
            let before = asked()
            for _ in 0..<3 { _ = await cloud.wake(PushWake(seq: worker.seq)) }
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(asked(), before)
        }
    }

    /// A Worker from before silent push answers 404: the app stays on
    /// BGAppRefresh and nothing fails.
    func testAWorkerWithoutPushSaysSo() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            let access = try XCTUnwrap(CloudAccess.saved)
            let registration = PushRegistration(deviceToken: Data([1, 2]), env: .sandbox, topic: "app.kore.native.proto")
            let answer = try await CloudClient(access: access).registerPush(registration)
            XCTAssertEqual(answer, .unsupported)
        }
    }

    /// The Worker takes the call and never answers: the phone is disconnected
    /// at once, and the goodbye gives up by itself.
    func testDisconnectIsNotHeldUpByASilentWorker() async throws {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        defer { worker.stop() }
        try await keepingPairing {
            let (store, root) = try store()
            defer { try? FileManager.default.removeItem(at: root) }
            let cloud = KoreCloudSync(store: store)
            try await cloud.connect(link: tauriLink(url: url, code: worker.startPairing()))
            worker.silent = true
            let started = ContinuousClock.now
            let goodbye = cloud.disconnect()
            XCTAssertFalse(cloud.connected)
            XCTAssertNil(CloudAccess.saved, "the key is forgotten here")
            XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(500), "Disconnect doesn't wait")
            let status = await goodbye?.value
            XCTAssertNil(status, "nobody answered")
            // Two calls, four seconds each, against the minute a call has by default.
            XCTAssertLessThan(ContinuousClock.now - started, .seconds(20), "the goodbye gives up")
        }
    }
}
