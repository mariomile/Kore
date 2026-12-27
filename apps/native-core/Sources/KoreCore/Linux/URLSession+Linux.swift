import Foundation
import FoundationNetworking

extension URLSession {
    /// The whole answer, handed out byte by byte.
    struct AsyncBytes: AsyncSequence {
        let data: Data
        let task: URLSessionTask

        func makeAsyncIterator() -> AsyncStream<UInt8>.Iterator {
            AsyncStream { continuation in
                data.forEach { continuation.yield($0) }
                continuation.finish()
            }.makeAsyncIterator()
        }

        /// The answer's lines; like Apple's, without the empty ones.
        var lines: AsyncStream<String> {
            AsyncStream { continuation in
                String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).forEach { continuation.yield(String($0)) }
                continuation.finish()
            }
        }
    }

    func bytes(for request: URLRequest) async throws -> (AsyncBytes, URLResponse) {
        let (data, response) = try await data(for: request)
        return (AsyncBytes(data: data, task: dataTask(with: request)), response)
    }
}

extension URLSessionWebSocketDelegate {
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {}
}
