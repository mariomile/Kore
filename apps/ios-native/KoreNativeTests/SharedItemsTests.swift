import UniformTypeIdentifiers
import XCTest
@testable import Kore_Native

/// The X app's share shapes, each read as the post's link (Mario,
/// 2026-12-17: an X post shared from the X app saved nothing).
final class SharedItemsTests: XCTestCase {
    private let post = "https://x.com/mariomile/status/1869012345678901234?s=46&t=AbCdEf"

    func testAPostSharedAsAURL() async throws {
        let shared = await SharedItems.read([NSItemProvider(object: try XCTUnwrap(URL(string: post)) as NSURL)])
        XCTAssertEqual(shared, .link(try XCTUnwrap(URL(string: post))))
    }

    func testAPostSharedAsItsAddressInText() async throws {
        let shared = await SharedItems.read([NSItemProvider(object: post as NSString)])
        XCTAssertEqual(shared, .link(try XCTUnwrap(URL(string: post))))
    }

    func testAPostSharedAsWordsAroundItsAddress() async throws {
        let shared = await SharedItems.read([NSItemProvider(object: "Kore ships today \(post)" as NSString)])
        XCTAssertEqual(shared, .link(try XCTUnwrap(URL(string: post))))
    }

    func testATwitterAddressAsBytes() async throws {
        let address = "https://twitter.com/mariomile/status/1869012345678901234"
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { done in
            done(Data(address.utf8), nil)
            return nil
        }
        let shared = await SharedItems.read([provider])
        XCTAssertEqual(shared, .link(try XCTUnwrap(URL(string: address))))
    }

    /// The text of an app that shares a string through the system sheet.
    func testWordsHandedOverAsAnItem() async {
        let shared = await SharedItems.read([NSItemProvider(item: "Remember the milk" as NSString, typeIdentifier: UTType.plainText.identifier)])
        XCTAssertEqual(shared, .text("Remember the milk"))
    }

    func testAURLAndTextTogetherKeepTheURL() async throws {
        let shared = await SharedItems.read([NSItemProvider(object: "Look at this" as NSString), NSItemProvider(object: try XCTUnwrap(URL(string: post)) as NSURL)])
        XCTAssertEqual(shared, .link(try XCTUnwrap(URL(string: post))))
    }

    func testALinkFollowedByWordsStaysWords() async {
        let words = "https://example.com/a is great"
        let shared = await SharedItems.read([NSItemProvider(object: words as NSString)])
        XCTAssertEqual(shared, .text(words))
    }

    func testWordsWithAnotherLinkStayWords() async {
        let words = "Read this later https://example.com/a"
        let shared = await SharedItems.read([NSItemProvider(object: words as NSString)])
        XCTAssertEqual(shared, .text(words))
    }
}
