@testable import Kore_Native
import UIKit
import UniformTypeIdentifiers
import XCTest

/// What the page of a file opened with Kore says about where it is, and that
/// Kore has a page for every type it offers itself for.
final class OutsideGrantTests: XCTestCase {
    private func grant(_ path: String) throws -> OutsideGrant {
        try XCTUnwrap(OutsideGrant(URL(fileURLWithPath: path)))
    }

    func testThePlaceIsNamedAsInFiles() throws {
        XCTAssertEqual(try grant("/tmp/Trips/route.md").place, "Trips")
        XCTAssertEqual(try grant("/private/AppGroup/1/File Provider Storage/route.md").place, UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad" : "On My iPhone")
        XCTAssertEqual(try grant("/Library/Mobile Documents/com~apple~CloudDocs/route.md").place, "iCloud Drive")
    }

    func testAnAttachmentIsACopyAndAnInboxElsewhereIsNot() throws {
        let copy = try grant(NSHomeDirectory() + "/Documents/Inbox/ticket.pdf")
        XCTAssertTrue(copy.isCopy)
        XCTAssertEqual(copy.place, "Copy")
        XCTAssertFalse(try grant("/tmp/Inbox/ticket.pdf").isCopy)
        XCTAssertFalse(try grant(NSHomeDirectory() + "/Documents/ticket.pdf").isCopy)
    }

    func testAFileKoreHasNoPageForIsRefused() {
        XCTAssertNil(OutsideGrant(URL(fileURLWithPath: "/tmp/song.mp3")))
    }

    func testEveryOfferedTypeHasAPage() throws {
        let offered = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        XCTAssertEqual(offered.count, 6)
        for entry in offered {
            XCTAssertEqual(entry["LSHandlerRank"] as? String, "Alternate", "Kore never makes itself the app a file opens in")
            for id in entry["LSItemContentTypes"] as? [String] ?? [] {
                let ext = try XCTUnwrap(UTType(id)?.preferredFilenameExtension, id)
                XCTAssertNotNil(OutsideFile(path: "/tmp/file.\(ext)"), "\(id) opens as .\(ext)")
            }
        }
    }
}
