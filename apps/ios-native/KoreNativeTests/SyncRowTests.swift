import XCTest
@testable import Kore_Native

// Settings' Sync row names what syncs the vault, Kore Cloud first, as the
// Sync page's hero does (Kore #879): never "Off" while Kore Cloud syncs.

final class SyncRowTests: XCTestCase {
    func testTheSourceThatSyncsIsNamed() {
        XCTAssertEqual(SyncRow.value(koreCloud: true, github: false, icloud: false, need: nil), "Kore Cloud")
        XCTAssertEqual(SyncRow.value(koreCloud: true, github: true, icloud: true, need: nil), "Kore Cloud")
        XCTAssertEqual(SyncRow.value(koreCloud: false, github: true, icloud: true, need: nil), "GitHub")
        XCTAssertEqual(SyncRow.value(koreCloud: false, github: false, icloud: true, need: nil), "iCloud Drive")
    }

    func testOffOnlyWhenNothingSyncs() {
        XCTAssertEqual(SyncRow.value(koreCloud: false, github: false, icloud: false, need: nil), "Off")
        XCTAssertEqual(SyncRow.value(koreCloud: false, github: false, icloud: false, need: .error), "Off")
    }

    func testWhatNeedsTheUserComesFirst() {
        XCTAssertEqual(SyncRow.value(koreCloud: true, github: false, icloud: false, need: .offline), "Offline")
        XCTAssertEqual(SyncRow.value(koreCloud: false, github: true, icloud: false, need: .paused), "Paused")
        XCTAssertEqual(SyncRow.value(koreCloud: true, github: false, icloud: false, need: .error), "Needs a look")
    }

    func testStatusesMapToWhatNeedsTheUser() {
        XCTAssertNil(SyncRow.need(KoreCloudSync.Status.syncing))
        XCTAssertNil(SyncRow.need(KoreCloudSync.Status.synced(.now)))
        XCTAssertNil(SyncRow.need(KoreCloudSync.Status.off))
        XCTAssertEqual(SyncRow.need(KoreCloudSync.Status.offline("No network")), .offline)
        XCTAssertEqual(SyncRow.need(KoreCloudSync.Status.failed("500")), .error)
        XCTAssertNil(SyncRow.need(GitHubSync.Status.idle))
        XCTAssertEqual(SyncRow.need(GitHubSync.Status.failed(.auth, "Sign in again")), .error)
        XCTAssertEqual(SyncRow.need(GitHubSync.Status.offline("No network")), .offline)
    }
}
