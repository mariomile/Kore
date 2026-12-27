import XCTest
@testable import Kore_Native

/// What a provider or a command line tool sends, read a line at a time.
final class WireLinesTests: XCTestCase {
    private func lines(_ sent: String) async throws -> [String] {
        let bytes = AsyncStream<UInt8> { out in
            for byte in sent.utf8 { out.yield(byte) }
            out.finish()
        }
        var read: [String] = []
        for try await line in bytes.wireLines { read.append(line) }
        return read
    }

    func testALineIsCutAtItsLineFeedOnly() async throws {
        let event = "data: {\"text\":\"one\u{2028}two\u{2029}three\u{85}four\"}"
        let read = try await lines(event + "\n\ndata: [DONE]\n")
        XCTAssertEqual(read, [event, "", "data: [DONE]"])
    }

    func testALineLosesItsCarriageReturnAndTheLastNeedsNoEnd() async throws {
        let read = try await lines("one\r\ntwo\nthree")
        XCTAssertEqual(read, ["one", "two", "three"])
    }
}
