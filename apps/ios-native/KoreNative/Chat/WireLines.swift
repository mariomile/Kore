/// The lines of an answer read as it comes, cut at a line feed and nowhere
/// else. Foundation's `lines` also cuts at U+2028 and its like, which a JSON
/// string may carry as they are: half an event reads as nothing, and its
/// words went missing.
struct WireLines<Bytes: AsyncSequence>: AsyncSequence where Bytes.Element == UInt8 {
    typealias Element = String
    let bytes: Bytes

    func makeAsyncIterator() -> Iterator { Iterator(bytes: bytes.makeAsyncIterator()) }

    struct Iterator: AsyncIteratorProtocol {
        var bytes: Bytes.AsyncIterator

        mutating func next() async throws -> String? {
            var line: [UInt8] = []
            while let byte = try await bytes.next() {
                guard byte == UInt8(ascii: "\n") else { line.append(byte); continue }
                if line.last == UInt8(ascii: "\r") { line.removeLast() }
                return String(decoding: line, as: UTF8.self)
            }
            return line.isEmpty ? nil : String(decoding: line, as: UTF8.self)
        }
    }
}

extension AsyncSequence where Element == UInt8 {
    var wireLines: WireLines<Self> { WireLines(bytes: self) }
}
