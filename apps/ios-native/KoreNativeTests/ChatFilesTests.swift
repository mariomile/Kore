import PDFKit
import UIKit
import XCTest
@testable import Kore_Native

/// Files in a chat: the media types, the `<attached-file>` block, a PDF read
/// as text, the store, and a message that carries files and still decodes
/// without them.
final class ChatFilesTests: XCTestCase {
    private func pdf(_ text: String) -> Data {
        let rect = CGRect(x: 0, y: 0, width: 300, height: 200)
        return UIGraphicsPDFRenderer(bounds: rect).pdfData { context in
            context.beginPage()
            (text as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
        }
    }

    private func store(_ name: String, _ mediaType: String, _ data: Data) throws -> ChatFileRef {
        try XCTUnwrap(ChatFiles.save(ChatFile(name: name, mediaType: mediaType, data: data)))
    }

    func testMediaTypesFollowTheExtension() {
        XCTAssertEqual(ChatFile.mediaType(forName: "Plan.PDF"), "application/pdf")
        XCTAssertEqual(ChatFile.mediaType(forName: "notes.md"), "text/markdown")
        XCTAssertEqual(ChatFile.mediaType(forName: "notes.markdown"), "text/markdown")
        XCTAssertEqual(ChatFile.mediaType(forName: "a.txt"), "text/plain")
        XCTAssertEqual(ChatFile.mediaType(forName: "a.csv"), "text/csv")
        XCTAssertEqual(ChatFile.mediaType(forName: "a.json"), "application/json")
        XCTAssertNil(ChatFile.mediaType(forName: "a.docx"))
        XCTAssertEqual(ChatFile.kindLabel("application/pdf"), "PDF")
        XCTAssertEqual(ChatFile.kindLabel("text/markdown"), "MD")
    }

    func testLimitsAndKinds() throws {
        XCTAssertThrowsError(try ChatFile(name: "a.docx", data: Data("x".utf8)))
        XCTAssertThrowsError(try ChatFile(name: "big.pdf", data: Data(count: ChatFile.maxBytes + 1)))
        XCTAssertEqual(try ChatFile(name: "ok.csv", data: Data("a,b".utf8)).mediaType, "text/csv")
    }

    func testAttachedFileBlockFormat() {
        XCTAssertEqual(ChatFile.attachedBlock(name: "a \"b\".txt", text: "hello"),
                       "<attached-file name=\"a 'b'.txt\">\nhello\n</attached-file>")
    }

    func testLongTextIsCutWithAMarker() {
        let block = ChatFile.attachedBlock(name: "long.txt", text: String(repeating: "a", count: 12), limit: 10)
        XCTAssertEqual(block, "<attached-file name=\"long.txt\">\n" + String(repeating: "a", count: 10)
                       + "\n[… truncated: the file continues past 10 characters]\n</attached-file>")
    }

    func testDecodeKeepsBadBytesAndDropsTheBOM() {
        XCTAssertEqual(ChatFile.decode(Data([0xEF, 0xBB, 0xBF]) + Data("hi".utf8)), "hi")
        XCTAssertEqual(ChatFile.decode(Data([0x68, 0xFF, 0x69])), "h\u{FFFD}i")
    }

    func testPDFTextFallback() throws {
        let data = pdf("Quarterly numbers")
        XCTAssertTrue(try XCTUnwrap(AttachmentReading.pdfText(data)).contains("Quarterly numbers"))
        XCTAssertNil(AttachmentReading.pdfText(Data("not a pdf".utf8)))
    }

    func testStoreSavesReadsAndRemoves() throws {
        let ref = try store("Plan.md", "text/markdown", Data("# Plan".utf8))
        defer { ChatFiles.remove([ref]) }
        XCTAssertTrue(ref.file.hasSuffix(".md"))
        XCTAssertEqual(ref.name, "Plan.md")
        XCTAssertEqual(ChatFiles.data(ref), Data("# Plan".utf8))
        XCTAssertEqual(ChatFiles.previewURL(ref)?.lastPathComponent, "Plan.md")
        ChatFiles.remove([ref])
        XCTAssertNil(ChatFiles.data(ref))
        let climbing = ChatFileRef(file: "../x.md", name: "x.md", mediaType: "text/markdown")
        XCTAssertNil(ChatFiles.data(climbing), "a name that climbs out of the folder is refused")
    }

    func testPartsPerEngine() throws {
        let text = try store("a.csv", "text/csv", Data("x,y".utf8))
        let doc = try store("b.pdf", "application/pdf", pdf("Hello from the PDF"))
        defer { ChatFiles.remove([text, doc]) }
        let history = [ChatMessage(role: .user, text: "read", files: [text, doc])]

        let native = ChatFileParts.parts(history, pdf: true)[0]
        XCTAssertEqual(native.count, 2)
        XCTAssertEqual(native[0], .text("<attached-file name=\"a.csv\">\nx,y\n</attached-file>"))
        guard case .pdf(let name, let bytes) = native[1] else { return XCTFail("a PDF part") }
        XCTAssertEqual(name, "b.pdf")
        XCTAssertFalse(bytes.isEmpty)

        let plain = ChatFileParts.parts(history, pdf: false)[0]
        XCTAssertEqual(plain.count, 2)
        XCTAssertTrue(try XCTUnwrap(plain[1].words).hasPrefix("<attached-file name=\"b.pdf\">\n"))
        XCTAssertTrue(try XCTUnwrap(plain[1].words).contains("Hello from the PDF"))
    }

    func testAMissingFileBecomesANote() {
        let gone = ChatFileRef(file: "missing.pdf", name: "gone.pdf", mediaType: "application/pdf")
        let parts = ChatFileParts.parts([ChatMessage(role: .user, text: "x", files: [gone])], pdf: true)
        XCTAssertEqual(parts[0], [.text("(attached file gone.pdf, no longer on this device)")])
    }

    func testAMessageWithFilesRoundTrips() throws {
        let ref = ChatFileRef(file: "u.pdf", name: "Plan.pdf", mediaType: "application/pdf")
        let message = ChatMessage(role: .user, text: "see", files: [ref])
        let back = try JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(message))
        XCTAssertEqual(back.files, [ref])
        XCTAssertEqual(back, message)
    }

    func testAnOldMessageWithoutFilesStillDecodes() throws {
        let json = """
        {"id":"7B2E4B58-3B38-4A31-9B02-2C1E7C1D3A11","role":"user","text":"hi","activity":[],"images":["a.jpg"]}
        """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        XCTAssertNil(message.files)
        XCTAssertEqual(message.images, ["a.jpg"])
    }

    func testTheExportNamesTheFiles() {
        let ref = ChatFileRef(file: "u.csv", name: "data.csv", mediaType: "text/csv")
        var conversation = Conversation(title: "t")
        conversation.messages = [ChatMessage(role: .user, text: "look", files: [ref])]
        XCTAssertTrue(conversation.markdown.contains("_[attached: data.csv]_"))
    }
}
