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

    /// Both spellings of a file on its own line, as Tauri draws them.
    func testALineThatIsOneVaultFile() {
        XCTAssertEqual(EmbedSyntax.fileEmbed("![[memo.m4a]]")?.path, "memo.m4a")
        XCTAssertEqual(EmbedSyntax.fileEmbed("![Call](assets/memo%20one.m4a)")?.path, "assets/memo one.m4a")
        XCTAssertEqual(EmbedSyntax.fileEmbed("  ![](<assets/memo one.m4a>)")?.path, "assets/memo one.m4a")
        XCTAssertEqual(["![[a/memo.m4a]]", "![[memo.m4a|Studio call]]", "![Call](memo.m4a)"].map { EmbedSyntax.fileEmbed($0)?.name }, ["memo.m4a", "Studio call", "Call"])
        XCTAssertNil(EmbedSyntax.fileEmbed("![](https://example.com/clip.mp4)"))
        XCTAssertNil(EmbedSyntax.fileEmbed("Listen ![](assets/memo.m4a)"))
        XCTAssertNil(EmbedSyntax.fileEmbed("![](assets/photo.png)"))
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
