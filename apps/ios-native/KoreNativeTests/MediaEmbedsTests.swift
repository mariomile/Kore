import XCTest
@testable import Kore_Native

final class MediaEmbedsTests: XCTestCase {
    func testWhichFilesDrawInline() {
        XCTAssertEqual(VaultMedia.kind("clip.mp4"), .video)
        XCTAssertEqual(VaultMedia.kind("assets/Demo.MOV"), .video)
        XCTAssertEqual(VaultMedia.kind("memo.m4a"), .audio)
        XCTAssertEqual(VaultMedia.kind("song.wav#t=3"), .audio)
        XCTAssertEqual(VaultMedia.kind("paper.pdf"), .pdf)
        XCTAssertNil(VaultMedia.kind("movie.mkv"))
        XCTAssertNil(VaultMedia.kind("notes.zip"))
    }

    func testPdfTitleDropsFolderAndExtension() {
        XCTAssertEqual(VaultMedia.pdfName("assets/Framework riferimento.pdf"), "Framework riferimento")
        XCTAssertEqual(VaultMedia.pdfName(".pdf"), ".pdf")
    }

    func testLargeFileWarning() {
        XCTAssertNil(AttachmentSize.warning(name: "a.mov", bytes: 25 * 1024 * 1024))
        XCTAssertEqual(AttachmentSize.warning(name: "a.mov", bytes: 30 * 1024 * 1024),
                       "\u{201C}a.mov\u{201D} is 30 MB. Git keeps every version forever; GitHub rejects files over 100 MB.")
        XCTAssertEqual(AttachmentSize.format(1536), "2 KB")
        XCTAssertEqual(AttachmentSize.format(3 * 1024 * 1024 * 1024 / 2), "1.5 GB")
    }
}
