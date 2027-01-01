import SwiftUI
import XCTest
@testable import Kore_Native

/// The cards at the top of Notes have one size, whatever the note holds.
@MainActor
final class RecentCardTests: XCTestCase {
    /// A face taller than its card is centred on it, and its name was cut
    /// for every note with more words than fit.
    func testALongNotesFaceIsNoTallerThanItsCard() {
        let paragraph = "The ferry leaves the north pier at seven, and every other boat waits for the tide before it follows it out."
        let notes = ["", "One line.", Array(repeating: paragraph, count: 6).joined(separator: "\n\n"),
                     (1...30).map { "- [ ] Check buoy \($0)" }.joined(separator: "\n"), "| two | basil<br>thyme |\n| --- | --- |\n| one | mint |\n\n" + paragraph]
        for title in ["Harbour log", "A name long enough to stand on two whole lines of the card"] {
            for source in notes {
                let note = NoteSummary(path: "Harbour log.md", title: title, preview: "", modified: Date(), folder: "")
                let look = NoteLook(preview: CardPreview.make(source), picture: nil, avatars: [:], isSettled: true)
                let host = UIHostingController(rootView: RecentCardFace(note: note, look: look))
                host.safeAreaRegions = []
                XCTAssertEqual(host.sizeThatFits(in: RecentNoteCard.size).height, RecentNoteCard.size.height, accuracy: 0.5, "\(title): \(source.prefix(20))")
            }
        }
    }
}
