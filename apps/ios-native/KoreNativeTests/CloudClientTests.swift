import Network
import XCTest
@testable import Kore_Native

final class CloudClientTests: XCTestCase {
    /// Kore Cloud says a file's bytes never change, so the shared cache would
    /// write each small one a second time, outside the vault.
    func testNothingFetchedIsKeptInTheSharedCache() async throws {
        let bytes = Data(repeating: 7, count: 20_000)
        let server = try BlobServer(bytes)
        defer { server.stop() }
        let port = try await server.start()
        let cache = URLCache.shared
        func kept(_ hash: String) async -> Bool {
            // The cache is written a moment after the answer.
            for _ in 0..<20 where cache.cachedResponse(for: URLRequest(url: address(hash))) == nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
            return cache.cachedResponse(for: URLRequest(url: address(hash))) != nil
        }
        func address(_ hash: String) -> URL { URL(string: "http://127.0.0.1:\(port)/sync/files/blob/\(hash)")! }

        // The cache would take it: any other session leaves it there.
        var request = URLRequest(url: address("shared"))
        request.setValue("Bearer k", forHTTPHeaderField: "authorization")
        _ = try await URLSession.shared.data(for: request)
        let other = await kept("shared")
        XCTAssertTrue(other)

        let access = CloudAccess(url: "http://127.0.0.1:\(port)", key: "k", deviceId: "d", deviceName: "Test")
        let got = try await CloudClient(access: access).downloadBlob("ours")
        XCTAssertEqual(got, bytes)
        let ours = await kept("ours")
        XCTAssertFalse(ours)
        cache.removeCachedResponse(for: URLRequest(url: address("shared")))
    }
}

/// Answers every request with the same bytes, as the Worker sends a blob.
private final class BlobServer: @unchecked Sendable {
    private let listener: NWListener
    private let answer: Data

    init(_ bytes: Data) throws {
        listener = try NWListener(using: .tcp, on: .any)
        answer = Data("HTTP/1.1 200 OK\r\ncontent-type: application/octet-stream\r\ncache-control: private, max-age=31536000, immutable\r\ncontent-length: \(bytes.count)\r\nconnection: close\r\n\r\n".utf8) + bytes
    }

    func start() async throws -> UInt16 {
        let answer = answer
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                connection.send(content: answer, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        return try await withCheckedThrowingContinuation { ready in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: listener.stateUpdateHandler = nil; ready.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error): listener.stateUpdateHandler = nil; ready.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: .global())
        }
    }

    func stop() { listener.cancel() }
}
