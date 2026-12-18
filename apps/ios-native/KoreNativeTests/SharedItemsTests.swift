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

    /// A page Kore exports: the copy iOS offers is gone by the time it is read.
    func testAPageWhoseCopyIsGoneIsReadFromItsFile() async throws {
        let home = FileManager.default.temporaryDirectory
        let file = home.appendingPathComponent("\(UUID().uuidString).html"), gone = home.appendingPathComponent("\(UUID().uuidString).html")
        try Data("<html><head><style>p{}</style></head><body><h1>Shopping</h1><p>Remember the\n  m<b>il</b>k</p><table><tr><td>A</td><td>1</td></tr></table><button>Print</button></body></html>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        func provider(_ place: URL) -> NSItemProvider {
            let provider = NSItemProvider()
            provider.registerItem(forTypeIdentifier: UTType.html.identifier) { done, _, _ in done?(gone as NSURL, nil) }
            provider.registerItem(forTypeIdentifier: UTType.fileURL.identifier) { done, _, _ in done?(place as NSURL, nil) }
            return provider
        }
        let read = await SharedItems.read([provider(file)])
        XCTAssertEqual(read, .text("Shopping\nRemember the milk\nA\n1"), "the words alone, no Markdown")
        let unreadable = await SharedItems.read([provider(gone)])
        XCTAssertNil(unreadable, "an address is not words")
    }

    /// A file from Files, or a note's exported page: what it says, not its path.
    func testATextFileIsSharedAsItsWords() async throws {
        let files = ["txt": "Remember the milk", "md": "Remember the milk", "html": "<html><head><title>T</title></head><body><main><p>Remember the milk</p></main></body></html>", "rtf": "{\\rtf1\\ansi Remember the milk}"]
        for (kind, source) in files {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(kind)")
            try Data(source.utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let byContents = await SharedItems.read([try XCTUnwrap(NSItemProvider(contentsOf: file))])
            XCTAssertEqual(byContents, .text("Remember the milk"), kind)
            let type = try XCTUnwrap(UTType(filenameExtension: kind))
            let byPlace = await SharedItems.read([NSItemProvider(item: file as NSURL, typeIdentifier: type.identifier)])
            XCTAssertEqual(byPlace, .text("Remember the milk"), "\(kind), as a place on disk")
        }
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
