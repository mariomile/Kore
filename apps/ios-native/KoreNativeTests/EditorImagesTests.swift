import XCTest
import UIKit
@testable import Kore_Native

/// Pictures in a note: their room is kept before they are read, they show
/// without moving the page, and a note shown again has them at once.
@MainActor
final class EditorImagesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        for n in 0..<6 {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let png = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 1200), format: format).pngData { context in
                UIColor(hue: CGFloat(n) / 6, saturation: 0.5, brightness: 0.8, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1200))
            }
            try png.write(to: root.appendingPathComponent("assets/\(n).png"))
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private let room = CGSize(width: 370, height: 278)

    private func wait(_ seconds: TimeInterval = 5, until done: () -> Bool) -> TimeInterval {
        let start = Date()
        while !done(), Date().timeIntervalSince(start) < seconds { RunLoop.main.run(until: Date().addingTimeInterval(0.002)) }
        return Date().timeIntervalSince(start)
    }

    func testAPictureShowsWithoutLayingThePageOutAgain() {
        let images = EditorImages(vault: Vault(root: root), folder: "")
        var laidOut = 0, drawn = 0
        images.onChange = { laidOut += 1 }
        images.onPixels = { drawn += 1 }
        XCTAssertEqual(images.size("assets/0.png"), CGSize(width: 1600, height: 1200), "the room is known before the pixels")
        XCTAssertNil(images.image("assets/0.png", filling: room))
        XCTAssertLessThan(wait { drawn > 0 }, 0.3)
        XCTAssertNotNil(images.image("assets/0.png", filling: room))
        XCTAssertEqual(laidOut, 0)
    }

    /// The note changes under the fingers (a sync, an agent): the pinch lets
    /// go, and no picture takes the width.
    func testAPictureHeldWhileTheNoteChangesIsLetGo() throws {
        let note = "Words\n\n![[assets/0.png]]\n\n![[assets/1.png]]\n"
        for (changed, lifts) in [("![[assets/1.png]]\n", true), ("x", true), ("x", false), ("![[assets/2.png]]\n\n" + note, true)] {
            let h = EditorHarness("x|")
            defer { h.tearDown() }
            try FileManager.default.createDirectory(at: h.root.appendingPathComponent("assets"), withIntermediateDirectories: true)
            for n in 0..<3 { try FileManager.default.copyItem(at: root.appendingPathComponent("assets/\(n).png"), to: h.root.appendingPathComponent("assets/\(n).png")) }
            try h.open(note)
            EditorHarness.spin(0.3)
            let pinch = try XCTUnwrap(h.coordinator.picturePinch), place = (note as NSString).range(of: "![[assets/0.png]]").location
            let line = try XCTUnwrap(h.view.position(from: h.view.beginningOfDocument, offset: place).map(h.view.caretRect(for:)))
            // The picture stands over its line's letters, where the caret is.
            XCTAssertTrue(pinch.begin(at: CGPoint(x: h.view.bounds.midX, y: line.minY - 60)), "the fingers are on a picture")
            pinch.resize(by: 0.6)
            XCTAssertNotNil(h.coordinator.styler.stretched)
            h.coordinator.transformText { _ in changed }
            if lifts { pinch.finish(keeping: true) } else { pinch.resize(by: 0.4) }
            XCTAssertEqual(h.text, changed)
            XCTAssertNil(h.coordinator.styler.stretched)
        }
    }

    func testANoteShownAgainHasItsPicturesAtOnce() {
        let first = EditorImages(vault: Vault(root: root), folder: "")
        var drawn = 0
        first.onPixels = { drawn += 1 }
        _ = first.image("assets/1.png", filling: room)
        _ = wait { drawn > 0 }
        XCTAssertNotNil(EditorImages(vault: Vault(root: root), folder: "").image("assets/1.png", filling: room))
    }

    func testTheNextPicturesAreReadyBeforeTheScrollReachesThem() {
        let images = EditorImages(vault: Vault(root: root), folder: "")
        for n in 0..<6 { images.reserve("assets/\(n).png", room) }
        let other = EditorImages(vault: Vault(root: root), folder: "")
        _ = wait(1) { false }
        XCTAssertNotNil(other.image("assets/2.png", filling: room), "the first three are read as the note opens")
        _ = images.image("assets/2.png", filling: room)
        _ = wait(1) { false }
        XCTAssertNotNil(other.image("assets/4.png", filling: room), "drawing one reads the next two")
    }

    func testAPictureIsKeptAtTheSizeItDrawsAt() throws {
        let images = EditorImages(vault: Vault(root: root), folder: "")
        _ = images.image("assets/5.png", filling: CGSize(width: 40, height: 40))
        var face: UIImage?
        _ = wait { face = images.image("assets/5.png", filling: CGSize(width: 40, height: 40)); return face != nil }
        let drawn = try XCTUnwrap(face)
        XCTAssertEqual(drawn.size.height, 40 * UIScreen.main.scale, accuracy: 1, "it covers the tile's short side, no more")
    }
}
