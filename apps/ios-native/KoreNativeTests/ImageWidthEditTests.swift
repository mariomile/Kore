import XCTest
@testable import Kore_Native

/// The width a picture's embed takes, and where its edge rests.
final class ImageWidthEditTests: XCTestCase {
    func testAWidthIsWrittenInBothFormsAndTheWordsStay() {
        for (embed, sized) in [
            ("![[photo.png]]", "![[photo.png|300]]"),
            ("![[photo.png|120]]", "![[photo.png|300]]"),
            ("![[photo.png|120x90]]", "![[photo.png|300]]"),
            ("![[photo.png|The lake]]", "![[photo.png|The lake|300]]"),
            ("![[photo.png|The lake|120]]", "![[photo.png|The lake|300]]"),
            ("![](a.png)", "![|300](a.png)"),
            ("![|40x30](<a b.png> \"t\")", "![|300](<a b.png> \"t\")"),
            ("![A face|40](face.jpg)", "![A face|300](face.jpg)"),
            ("![A face](face.jpg)", "![A face|300](face.jpg)"),
            ("![40](face.jpg)", "![300](face.jpg)"),
        ] {
            XCTAssertEqual(ImageWidthEdit.written(embed, width: 300), sized)
            XCTAssertEqual(ImageEmbed.read(sized)?.width, 300, sized)
            XCTAssertEqual(ImageEmbed.read(sized)?.source, ImageEmbed.read(embed)?.source, sized)
        }
    }

    func testAPictureAtItsOwnWidthNamesNone() {
        for (embed, plain) in [
            ("![[photo.png|300]]", "![[photo.png]]"), ("![[photo.png]]", "![[photo.png]]"),
            ("![[photo.png|The lake|300]]", "![[photo.png|The lake]]"),
            ("![|300](a.png)", "![](a.png)"), ("![A face|40x30](face.jpg \"t\")", "![A face](face.jpg \"t\")"),
        ] { XCTAssertEqual(ImageWidthEdit.written(embed, width: nil), plain) }
    }

    func testTheEdgeRestsAtAThirdHalfAndAllOfTheColumn() {
        let pulled = { ImageWidthEdit.settled($0, column: 600, widest: 600) }
        XCTAssertEqual(pulled(195).width, 200)
        XCTAssertTrue(pulled(195).isStop)
        XCTAssertEqual(pulled(308).width, 300)
        XCTAssertEqual(pulled(309.4).width, 309)
        XCTAssertFalse(pulled(309.4).isStop)
        XCTAssertEqual(pulled(594).width, 600)
        XCTAssertEqual(pulled(900).width, 600, "never wider than the column")
        XCTAssertEqual(pulled(-20).width, ImageWidthEdit.narrowest)
    }

    /// A tall picture is as wide as its height allows: no stop is past that.
    func testATallPictureStopsWhereItsHeightDoes() {
        XCTAssertEqual(ImageWidthEdit.stops(column: 600, widest: 280), [200, 280])
        XCTAssertEqual(ImageWidthEdit.settled(400, column: 600, widest: 280).width, 280)
        XCTAssertEqual(ImageWidthEdit.settled(5, column: 600, widest: 24).width, 24, "an icon is never pulled wider than it can be")
    }

    func testTheKeysStepFromStopToStop() {
        let step = { ImageWidthEdit.stepped($0, wider: $1, column: 600, widest: 600) }
        XCTAssertEqual(step(600, false), 300)
        XCTAssertEqual(step(300, false), 200)
        XCTAssertNil(step(200, false))
        XCTAssertEqual(step(240, true), 300)
        XCTAssertEqual(step(300, true), 600)
        XCTAssertNil(step(600, true))
    }
}
