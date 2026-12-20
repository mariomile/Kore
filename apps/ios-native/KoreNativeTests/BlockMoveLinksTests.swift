import XCTest
@testable import Kore_Native

/// Links to a block follow it to the note it moved to, and no other link does.
final class BlockMoveLinksTests: XCTestCase {
    private func links(bare: Bool = true) -> BlockMoveLinks {
        BlockMoveLinks(source: "Projects/Plan.md", targetName: "Archive", ids: ["abcd"], bareNamesMeanSource: bare)
    }

    func testEveryWayOfNamingTheBlockFollows() {
        XCTAssertEqual(links().rewrite("[[Plan#^abcd]] ![[plan#^ABCD|it]] [[Projects/Plan#^abcd]] [[Projects/Plan.md#^abcd]]\r\n"),
                       "[[Archive#^abcd]] ![[Archive#^ABCD|it]] [[Archive#^abcd]] [[Archive#^abcd]]\r\n")
    }

    func testOtherLinksStay() {
        let text = "[[Plan#^abcd2]] [[Plan]] [[Plan#Heading]] [[Other#^abcd]] [[Old/Plan#^abcd]] Plan#^abcd"
        XCTAssertEqual(links().rewrite(text), text)
    }

    func testABareNameThatMeansAnotherNoteStays() {
        XCTAssertEqual(links(bare: false).rewrite("[[Plan#^abcd]] [[Projects/Plan#^abcd]]"), "[[Plan#^abcd]] [[Archive#^abcd]]")
    }
}
