import XCTest
@testable import Kore_Native

/// The chat keeps room for its words in a narrow pane.
@MainActor
final class ChatMarginsTests: XCTestCase {
    func testTheNarrowestPaneLeavesMostOfItToTheBubble() {
        let width = PaneArea.minimum, margins = ChatMargins(pane: width)
        XCTAssertGreaterThan(width - 2 * NotesTable.inset - margins.bubble, width / 2)
        XCTAssertEqual(margins.composer, MacTokens.space3)
    }

    func testAPaneWithRoomKeepsItsMargins() {
        XCTAssertEqual(ChatMargins(pane: 600), .roomy)
        XCTAssertEqual(ChatMargins.roomy.composer, MacTokens.space6)
        XCTAssertEqual(ChatMargins.roomy.bubble, 96)
    }
}
