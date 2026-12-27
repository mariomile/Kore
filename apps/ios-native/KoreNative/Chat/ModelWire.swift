import Foundation

/// The line to a provider: one request, and its answer read as the model
/// writes it. Every chat engine asks its rounds through here, so a connection
/// that drops (the app left the screen, the phone changed network) is not the
/// end of the answer.
struct ModelWire: Sendable {
    typealias Lines = AsyncThrowingStream<String, Error>
    typealias Events = AsyncCompactMapSequence<Lines, [String: Any]>

    /// Sends a request: the status, then the answer's lines as they come.
    var send: @Sendable (URLRequest) async throws -> (status: Int, lines: Lines)

    /// How long before each new try of a round the connection failed.
    var waits: [Duration] = [.seconds(1), .seconds(3), .seconds(8)]

    static let live = ModelWire { request in
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let lines = Lines { continuation in
            let task = Task {
                do {
                    for try await line in bytes.wireLines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, lines)
    }

    /// The key of the event that stands for a closing `[DONE]` line.
    static let done = "[DONE]"

    /// The events of a streamed answer. A failed status throws what `refusal`
    /// makes of it and of the body.
    func events(_ request: URLRequest, refusal: (Int, Data) -> Error) async throws -> Events {
        let (status, lines) = try await send(request)
        guard status == 200 else {
            var raw = Data()
            for try await line in lines { raw.append(Data((line + "\n").utf8)); if raw.count > 16_384 { break } }
            throw refusal(status, raw)
        }
        return lines.compactMap { line in
            guard line.hasPrefix("data:") else { return nil }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            return payload == Self.done ? [Self.done: true] : (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any]
        }
    }

    /// Asks for one round, and again when the connection failed it or the
    /// provider was busy. Tools run between rounds, never inside one, so
    /// asking again repeats nothing in the vault. With no connection at all it
    /// goes on as soon as that is back.
    func round<Answer>(_ out: AsyncThrowingStream<ChatEvent, Error>.Continuation, _ ask: () async throws -> Answer) async throws -> Answer {
        for (tries, wait) in waits.enumerated() {
            do {
                return try await ask()
            } catch where Self.passes(error) {
                try Task.checkCancellation()
                out.yield(.again)
                if [.notConnectedToInternet, .dataNotAllowed].contains((error as? URLError)?.code) {
                    _ = await NetworkReturn.wait(after: tries)
                    try Task.checkCancellation()
                } else {
                    try await Task.sleep(for: wait)
                }
            }
        }
        return try await ask()
    }

    /// An answer that stopped before the model said it was over.
    static let cut = URLError(.networkConnectionLost)

    /// Whether `error` may be gone at the next try.
    private static func passes(_ error: Error) -> Bool {
        (error as? LLM.Failure)?.busy ?? NetworkReturn.isNetwork(error)
    }
}
