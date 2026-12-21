import XCTest
@testable import Kore_Native

/// Kore Cloud set up from this Mac speaks to Cloudflare as Kore does
/// (packages/core/src/cloud/cloudflare.ts and provision.ts).
final class KoreCloudSetupTests: XCTestCase {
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

    func testLatestIsTheNewerOfPublishedAndShipped() {
        XCTAssertEqual(KoreCloudSetup.newer("0.15.0", "0.12.0"), "0.15.0")
        XCTAssertEqual(KoreCloudSetup.newer("0.12.0", "0.15.0"), "0.15.0")
        XCTAssertEqual(KoreCloudSetup.newer(nil, "0.12.0"), "0.12.0")
        XCTAssertTrue(KoreCloudSetup.isOutdated("0.12.0", latest: "0.15.0"))
        XCTAssertFalse(KoreCloudSetup.isOutdated("0.15.0", latest: "0.15.0"))
        XCTAssertFalse(KoreCloudSetup.isOutdated("0.12.0", latest: nil))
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
