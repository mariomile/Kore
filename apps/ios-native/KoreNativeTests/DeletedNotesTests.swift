import XCTest
@testable import Kore_Native

/// Recently deleted: the days it is read by, and how it says who deleted a note.
final class DeletedNotesTests: XCTestCase {
    /// Six in the evening wherever the tests run: minutes before it is still that day.
    private let now = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: NoteVersions.date("2026-12-23T12:00:00.000Z")!)!

    private func deleted(_ id: Int, hoursAgo: Double, by agent: String? = nil, on device: String? = nil) -> CloudKeptVersion {
        CloudKeptVersion(id: id, path: "Projects/Note \(id).md", version: 1, author: nil, writtenAt: NoteVersions.iso(now),
                         replacedAt: NoteVersions.iso(now.addingTimeInterval(-hoursAgo * 3600)), replacedBy: agent, replacedByDevice: device, deleted: true)
    }

    func testNotesAreReadByTheDayTheyWent() {
        let days = NoteVersions.byDay([deleted(1, hoursAgo: 0.1), deleted(2, hoursAgo: 0.2), deleted(3, hoursAgo: 24), deleted(4, hoursAgo: 24 * 40)], now: now)
        XCTAssertEqual(days.map { $0.notes.map(\.id) }, [[1, 2], [3], [4]])
        XCTAssertEqual(days.prefix(2).map(\.label), ["Today", "Yesterday"])
    }

    func testWhoDeletedIt() {
        let me = VersionsSelf(deviceID: "mac")
        let devices = [CloudDevice(id: "mac", name: "Studio Mac", kind: "mac", lastSeenAt: ""), CloudDevice(id: "phone", name: "Pocket", kind: "iphone", lastSeenAt: "")]
        func phrase(_ note: CloudKeptVersion, _ devices: [CloudDevice]) -> String? { NoteVersions.deleter(of: note, devices: devices, me: me).phrase }
        XCTAssertEqual(phrase(deleted(1, hoursAgo: 1, by: "Claude"), devices), "by Claude")
        XCTAssertEqual(phrase(deleted(2, hoursAgo: 1, on: "device:mac"), devices), "on this Mac")
        XCTAssertEqual(phrase(deleted(3, hoursAgo: 1, on: "device:phone"), devices), "on your iPhone")
        let twoPhones = devices + [CloudDevice(id: "old", name: "Spare", kind: "iphone", lastSeenAt: "")]
        XCTAssertEqual(phrase(deleted(4, hoursAgo: 1, on: "device:phone"), twoPhones), "on Pocket")
        XCTAssertNil(phrase(deleted(5, hoursAgo: 1), devices))
    }
}
