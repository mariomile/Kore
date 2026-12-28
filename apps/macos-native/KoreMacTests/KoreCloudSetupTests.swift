import XCTest
@testable import Kore_Native

/// Cloudflare, GitHub's raw files and a Kore Cloud as the tests see them:
/// every request to them stops here, so none leaves the machine.
private final class FakeHosts: URLProtocol {
    nonisolated(unsafe) static var calls: [(line: String, body: Data)] = []
    /// The answer to "METHOD /path"; nil is a 404.
    nonisolated(unsafe) static var answers: [String: Data] = [:]

    override class func canInit(with request: URLRequest) -> Bool {
        ["api.cloudflare.com", "raw.githubusercontent.com", "kore-cloud.test"].contains(request.url?.host)
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        // The body reaches a protocol as a stream.
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let read = stream.read(&buffer, maxLength: buffer.count), read > 0 { data.append(buffer, count: read) }
            stream.close()
        }
        let line = "\(request.httpMethod ?? "") \(request.url!.path)"
        Self.calls.append((line, data))
        let answer = Self.answers[line]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer ?? Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Kore Cloud set up from this Mac speaks to Cloudflare as Kore does
/// (packages/core/src/cloud/cloudflare.ts and provision.ts).
final class KoreCloudSetupTests: XCTestCase {
    override func setUp() {
        FakeHosts.calls = []
        FakeHosts.answers = [:]
        URLProtocol.registerClass(FakeHosts.self)
    }

    override func tearDown() { URLProtocol.unregisterClass(FakeHosts.self) }

    func testTokenPageIsKoresOwn() {
        // encodeURIComponent(JSON.stringify(TOKEN_PERMISSIONS)), as tokenPageUrl builds it.
        XCTAssertEqual(KoreCloudSetup.tokenPage.absoluteString,
                       "https://dash.cloudflare.com/?to=/:account/api-tokens&permissionGroupKeys=%5B%7B%22key%22%3A%22workers_scripts%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22d1%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22workers_kv_storage%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22workers_r2%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22account_settings%22%2C%22type%22%3A%22read%22%7D%2C%7B%22key%22%3A%22billing%22%2C%22type%22%3A%22read%22%7D%5D&name=Kore%20Cloud")
    }

    func testUploadCarriesBindingsMigrationAndKey() throws {
        let upload = KoreCloudSetup.workerUpload(bundle: Data("export default {}".utf8), database: "db", oauth: "kv1", pages: "kv2",
                                                 layout: "{}", ownerKey: "secret", bucket: "kore-files", createLive: true)
        let text = String(decoding: upload.body, as: UTF8.self)
        let boundary = try XCTUnwrap(upload.type.components(separatedBy: "boundary=").last)
        XCTAssertTrue(text.hasSuffix("--\(boundary)--\r\n"))
        XCTAssertTrue(text.contains("name=\"worker.js\"; filename=\"worker.js\"\r\nContent-Type: application/javascript+module\r\n\r\nexport default {}"))
        let start = try XCTUnwrap(text.range(of: "Content-Type: application/json\r\n\r\n")).upperBound
        let end = try XCTUnwrap(text.range(of: "\r\n--", range: start..<text.endIndex)).lowerBound
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text[start..<end].utf8)) as? [String: Any])
        XCTAssertEqual(metadata["main_module"] as? String, "worker.js")
        XCTAssertEqual(metadata["compatibility_date"] as? String, "2026-10-01")
        XCTAssertEqual((metadata["migrations"] as? [String: Any])?["new_tag"] as? String, "live-v1")
        XCTAssertNil(metadata["keep_bindings"])
        let names = (metadata["bindings"] as? [[String: String]])?.compactMap { $0["name"] }
        XCTAssertEqual(names, ["DB", "OAUTH_KV", "PAGES", "KORE_VAULT_LAYOUT", "LIVE", "FILES", "KORE_OWNER_KEY"])
    }

    func testUpdateKeepsTheSecretOnTheWorker() throws {
        let upload = KoreCloudSetup.workerUpload(bundle: Data(), database: "db", oauth: "kv1", pages: "kv2",
                                                 layout: "{}", ownerKey: nil, bucket: nil, createLive: false)
        let text = String(decoding: upload.body, as: UTF8.self)
        XCTAssertTrue(text.contains(#""keep_bindings":["secret_text"]"#))
        XCTAssertFalse(text.contains("KORE_OWNER_KEY"))
        XCTAssertFalse(text.contains("FILES"))
        XCTAssertFalse(text.contains("migrations"))
    }

    func testVersionsCompareByNumber() {
        XCTAssertTrue(KoreCloudSetup.older("0.9.2", than: "0.9.10"))
        XCTAssertTrue(KoreCloudSetup.older("0.9", than: "0.9.1"))
        XCTAssertFalse(KoreCloudSetup.older("0.9.3", than: "0.9.3"))
        XCTAssertFalse(KoreCloudSetup.older("1.0.0", than: "0.9.9"))
    }

    func testOutdatedAgainstTheLatestWorker() {
        XCTAssertTrue(KoreCloudSetup.isOutdated("0.12.0", latest: "0.15.0"))
        XCTAssertFalse(KoreCloudSetup.isOutdated("0.15.0", latest: "0.15.0"))
        XCTAssertFalse(KoreCloudSetup.isOutdated("0.12.0", latest: nil))
    }

    func testAPublishedWorkerIsTakenOnlyWhenNewerAndOfTheSameMajor() {
        XCTAssertTrue(KoreCloudSetup.replaces("0.16.0", shipped: "0.15.0"))
        XCTAssertFalse(KoreCloudSetup.replaces("0.15.0", shipped: "0.15.0"))
        XCTAssertFalse(KoreCloudSetup.replaces("0.14.0", shipped: "0.15.0"))
        XCTAssertFalse(KoreCloudSetup.replaces("1.0.0", shipped: "0.15.0"))
        XCTAssertFalse(KoreCloudSetup.replaces("", shipped: "0.15.0"))
    }

    /// A newer Worker that does not match its checksum is not uploaded, and
    /// the shipped (older) one does not take its place.
    func testABrokenDownloadIsNotReplacedByTheShippedWorker() async throws {
        let raw = "GET /mariomile/Kore/kore-cloud-worker/"
        FakeHosts.answers = [raw + "version": Data("0.9999.0\n".utf8), raw + "worker.js": Data("half".utf8),
                             raw + "worker.js.sha256": Data("00  worker.js\n".utf8)]
        let latest = await KoreCloudSetup.latest()
        let worker = try XCTUnwrap(latest)
        XCTAssertEqual(worker.version, "0.9999.0")
        let broken = await worker.code()
        XCTAssertNil(broken)
        // sha256("half")
        FakeHosts.answers[raw + "worker.js.sha256"] = Data("a11ae06469c63740d7b0ecf802f282a0d46e94f31a654dfcd3c0dc6dc277f904  worker.js\n".utf8)
        let whole = await worker.code()
        XCTAssertEqual(whole, Data("half".utf8))
    }

    /// Kore left open while a Worker comes out: the next time the app comes
    /// forward it fetches it, and going back and forth asks once. The download
    /// is broken here, so nothing is uploaded or kept.
    @MainActor func testComingForwardBringsUpAnOlderWorker() async throws {
        let raw = "GET /mariomile/Kore/kore-cloud-worker/"
        FakeHosts.answers = [raw + "version": Data("0.9999.0\n".utf8), raw + "worker.js": Data("half".utf8),
                             raw + "worker.js.sha256": Data("00  worker.js\n".utf8), "GET /info": Data(#"{"version":"0.1.0"}"#.utf8)]
        var kept = owner
        kept.token = "t"
        let owner = kept
        let vault = Vault(root: URL(fileURLWithPath: owner.vaultRoot, isDirectory: true))
        let watcher = KoreCloudSetup.refreshOnActivation(vault: { vault }, owner: { owner })
        defer { NotificationCenter.default.removeObserver(watcher) }
        let asked = { (line: String) in FakeHosts.calls.filter { $0.line == line }.count }

        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        for _ in 0..<100 where asked(raw + "worker.js.sha256") == 0 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(asked(raw + "worker.js.sha256"), 1)
        XCTAssertTrue(FakeHosts.calls.allSatisfy { $0.line.hasPrefix("GET") })

        let before = asked(raw + "version")
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(asked(raw + "version"), before)
    }

    /// WORKER_SCHEDULES in provision.ts: without it X, Readwise and Granola never run.
    func testAnUpdateSetsTheConnectorsCronAfterTheUpload() async throws {
        let account = "/client/v4/accounts/a1", script = account + "/workers/scripts/kore-cloud"
        func result(_ json: String) -> Data { Data(#"{"success":true,"result":\#(json)}"#.utf8) }
        FakeHosts.answers = [
            "GET /client/v4/accounts": result(#"[{"id":"a1","name":"Mine"}]"#),
            "GET \(account)/d1/database": result(#"[{"uuid":"db","name":"kore"}]"#),
            "GET \(account)/storage/kv/namespaces": result(#"[{"id":"k1","title":"kore-oauth"},{"id":"k2","title":"kore-pages"}]"#),
            "GET \(account)/r2/buckets": result(#"{"buckets":[{"name":"kore-files"}]}"#),
            "GET \(account)/workers/scripts": result(#"[{"id":"kore-cloud","migration_tag":"live-v1"}]"#),
            "PUT \(script)": result("{}"),
            "PUT \(script)/schedules": result("{}"),
            "GET \(account)/workers/subdomain": result(#"{"subdomain":"me"}"#),
            "POST \(script)/subdomain": result("{}"),
        ]
        let done = try await KoreCloudSetup.provision(Cloudflare(token: "t"), bundle: Data("export default {}".utf8), accountId: "a1",
                                                      workerName: "kore-cloud", layout: "{}", ownerKey: "key", replaceKey: false) { _ in }
        XCTAssertEqual(done.url, "https://kore-cloud.me.workers.dev")
        let writes = FakeHosts.calls.filter { !$0.line.hasPrefix("GET") }
        XCTAssertEqual(writes.map(\.line), ["PUT \(script)", "PUT \(script)/schedules", "POST \(script)/subdomain"])
        let cron = try JSONSerialization.jsonObject(with: writes[1].body) as? [[String: String]]
        XCTAssertEqual(cron, [["cron": "*/15 * * * *"]])
    }

    private let owner = KoreAppCloud.Owner(url: "https://kore-cloud.test", ownerKey: "old", accountId: "a1", workerName: "kore-cloud", vaultRoot: "/Vaults/Brain", token: nil)
    private let secrets = "PUT /client/v4/accounts/a1/workers/scripts/kore-cloud/secrets"

    func testANewKeyIsTheOneCloudflareWasGiven() async throws {
        FakeHosts.answers = [secrets: Data(#"{"success":true,"result":{}}"#.utf8), "GET /devices": Data("{}".utf8)]
        var kept: [KoreAppCloud.Owner] = []
        let made = try await KoreCloudSetup.replaceKey(owner, token: " t ", keep: { kept.append($0) }).owner
        XCTAssertEqual(FakeHosts.calls.map(\.line), [secrets, "GET /devices"])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: FakeHosts.calls[0].body) as? [String: String])
        XCTAssertEqual(sent, ["name": "KORE_OWNER_KEY", "type": "secret_text", "text": made.ownerKey])
        XCTAssertNotEqual(made.ownerKey, "old")
        XCTAssertEqual(kept.map(\.ownerKey), [made.ownerKey])
        XCTAssertEqual(kept.map(\.token), ["t"])
    }

    /// Cloudflare refused: the old key stays. Its answer got lost, but Kore
    /// Cloud takes the new key: the new one is kept.
    func testTheKeyKeptIsTheOneKoreCloudTakes() async throws {
        var kept: [KoreAppCloud.Owner] = []
        do {
            _ = try await KoreCloudSetup.replaceKey(owner, token: "t", keep: { kept.append($0) })
            XCTFail("Cloudflare refused")
        } catch { XCTAssertTrue(kept.isEmpty) }
        FakeHosts.answers = ["GET /devices": Data("{}".utf8)]
        let made = try await KoreCloudSetup.replaceKey(owner, token: "t", keep: { kept.append($0) }).owner
        XCTAssertEqual(kept.map(\.ownerKey), [made.ownerKey])
    }

    func testOwnerKeyIs32BytesBase64URL() {
        let key = KoreCloudSetup.newOwnerKey()
        XCTAssertEqual(key.count, 43)
        XCTAssertNil(key.rangeOfCharacter(from: CharacterSet(charactersIn: "+/=")))
        XCTAssertNotEqual(key, KoreCloudSetup.newOwnerKey())
    }

    func testThisBuildShipsTheWorker() throws {
        let worker = try XCTUnwrap(KoreCloudSetup.bundledWorker, "ci/bundle-worker.sh did not run")
        XCTAssertGreaterThan((try Data(contentsOf: worker)).count, 100_000)
        XCTAssertNotNil(KoreCloudSetup.bundledVersion)
    }
}
