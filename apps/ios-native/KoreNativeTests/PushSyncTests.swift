import XCTest
import UIKit
@testable import Kore_Native

/// Kore Cloud's silent push on this side: the token as Kore Cloud keeps it,
/// sent once per device key, what a push says, and what iOS is told.
final class PushSyncTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "push-tests-\(UUID().uuidString)"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Token

    func testTheTokenIsLowercaseHexWithItsEnvironmentAndTopic() throws {
        let registration = PushRegistration(deviceToken: Data([0x00, 0x0a, 0xff, 0x7b]), env: .production, topic: "app.kore.native.proto")
        XCTAssertEqual(registration.token, "000aff7b")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(registration)) as? [String: String])
        XCTAssertEqual(json, ["token": "000aff7b", "env": "production", "topic": "app.kore.native.proto"])
    }

    func testATestBuildTalksToTheSandbox() {
        // The tests run the debug build; TestFlight builds are release builds.
        XCTAssertEqual(PushRegistration.buildEnvironment, .sandbox)
    }

    func testWhatWasSentIsRememberedPerDeviceKeyAndForgotten() {
        let one = PushRegistration(deviceToken: Data([1, 2, 3]), env: .sandbox, topic: "t")
        let two = PushRegistration(deviceToken: Data([4, 5, 6]), env: .sandbox, topic: "t")
        XCTAssertNil(PushRegistration.sent(for: "a", in: defaults))
        PushRegistration.remember(one, for: "a", in: defaults)
        PushRegistration.remember(two, for: "b", in: defaults)
        XCTAssertEqual(PushRegistration.sent(for: "a", in: defaults), one)
        XCTAssertEqual(PushRegistration.sent(for: "b", in: defaults), two)
        // A new token for the same key is a different registration: sent again.
        XCTAssertNotEqual(PushRegistration.sent(for: "a", in: defaults), two)
        PushRegistration.remember(nil, for: "a", in: defaults)
        XCTAssertNil(PushRegistration.sent(for: "a", in: defaults))
        XCTAssertEqual(PushRegistration.sent(for: "b", in: defaults), two)
    }

    // MARK: Wake

    func testAPushNamesTheFeedPositionItAnnounces() {
        let payload: [AnyHashable: Any] = ["aps": ["content-available": 1], "kore": ["seq": NSNumber(value: 412)]]
        XCTAssertEqual(PushWake(userInfo: payload), PushWake(seq: 412))
        XCTAssertEqual(PushWake(userInfo: ["aps": ["content-available": 1]]), PushWake(seq: nil))
    }

    func testAPushIsNewsOnlyPastTheCursor() {
        XCTAssertTrue(PushWake(seq: 13).isNews(after: 12))
        XCTAssertFalse(PushWake(seq: 12).isNews(after: 12), "the live channel brought it already")
        XCTAssertFalse(PushWake(seq: 3).isNews(after: 12))
        XCTAssertTrue(PushWake(seq: nil).isNews(after: 12), "a push without a seq always pulls")
    }

    func testIOSIsToldWhatAWakeCameTo() {
        XCTAssertEqual(BackgroundSync.fetchResult(.nothingNew), .noData)
        XCTAssertEqual(BackgroundSync.fetchResult(.synced), .newData)
        XCTAssertEqual(BackgroundSync.fetchResult(.failed), .failed)
    }

    func testTheAppMayBeWokenByAPush() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertTrue(modes?.contains("remote-notification") == true)
        XCTAssertTrue(modes?.contains("fetch") == true, "BGAppRefresh stays as the fallback")
    }

    // MARK: Against a local Worker

    /// `POST /devices/push-token` on a `wrangler dev` Worker. Skipped unless
    /// the runner sets KORE_WORKER and KORE_WORKER_KEY; KORE_WORKER_PUSH
    /// ("true" or "false") says whether that Worker has the route.
    func testALocalWorkerTakesTheTokenOrSaysItHasNoPush() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["KORE_WORKER"], let key = env["KORE_WORKER_KEY"] else { throw XCTSkip("no local Worker") }
        let access = CloudAccess(url: url, key: key, deviceId: "test-\(UUID().uuidString.prefix(8))", deviceName: "Native test")
        let registration = PushRegistration(deviceToken: Data(repeating: 0xab, count: 32), env: .sandbox, topic: "app.kore.native.proto")
        let answer = try await CloudClient(access: access).registerPush(registration)
        XCTAssertEqual(answer, env["KORE_WORKER_PUSH"] == "true" ? .accepted : .unsupported)
    }
}
