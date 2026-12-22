import Foundation
import Network

/// Gives an agent CLI the chat's page tools for one reply: a server on this
/// Mac's loopback, on a free port, that answers only who holds its token. The
/// page is checked and tried by the app itself, and the chat hears of it from
/// here (`VaultTools.answer`), so the CLI's own lines about it are skipped.
final class PageToolServer: Sendable {
    /// How a CLI finds it: the token goes through the environment.
    let server: McpServer
    let environment: [String: String]
    private let listener: NWListener
    private let queue: DispatchQueue

    private static let tokenKey = "KORE_PAGES_TOKEN"

    static func start(_ tools: VaultTools, _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws -> PageToolServer {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters, on: .any), queue = DispatchQueue(label: "app.kore.native.page-tools")
        let token = UUID().uuidString + UUID().uuidString
        let answers = PageToolProtocol(token: token) { await tools.answer($0, input: $1, out) }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            receive(connection, Data(), answers)
        }
        let states = AsyncStream<NWListener.State> { states in listener.stateUpdateHandler = { states.yield($0) } }
        listener.start(queue: queue)
        for await state in states {
            switch state {
            case .ready:
                guard let port = listener.port?.rawValue else { throw CancellationError() }
                return PageToolServer(listener, queue, port: port, token: token)
            case .failed(let error): throw error
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
        listener.cancel()
        throw CancellationError()
    }

    private init(_ listener: NWListener, _ queue: DispatchQueue, port: UInt16, token: String) {
        (self.listener, self.queue) = (listener, queue)
        server = McpServer(id: PageToolProtocol.name, name: PageToolProtocol.name, transport: .http(url: "http://127.0.0.1:\(port)/mcp"), tokenKey: Self.tokenKey)
        environment = [Self.tokenKey: token]
    }

    func stop() { listener.cancel() }

    private static func receive(_ connection: NWConnection, _ received: Data, _ answers: PageToolProtocol) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, isComplete, error in
            let received = received + (data ?? Data())
            switch ToolServerRequest.read(received) {
            case .more where isComplete || error != nil: connection.cancel()
            case .more: receive(connection, received, answers)
            case .bad: send(.init(status: 400), connection)
            case .whole(let request): Task { send(await answers.answer(request), connection) }
            }
        }
    }

    private static func send(_ answer: PageToolProtocol.Answer, _ connection: NWConnection) {
        connection.send(content: answer.data, completion: .contentProcessed { _ in connection.cancel() })
    }
}

extension AgentCLI {
    /// A CLI's reply with the page tools at its side, where the chat has them:
    /// `run` starts it with the servers it may use and their environment.
    static func withPageTools(_ tools: VaultTools, run: @escaping @Sendable (_ servers: [McpServer], _ environment: [String: String]) -> AsyncThrowingStream<ChatEvent, Error>) -> AsyncThrowingStream<ChatEvent, Error> {
        let own = McpServers.resolved()
        guard tools.pages != nil else { return run(own.servers, own.env) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                // Without it the chat still answers: it only cannot make pages.
                let pages = try? await PageToolServer.start(tools, continuation)
                defer { pages?.stop() }
                let servers = own.servers.filter { $0.name != PageToolProtocol.name } + (pages.map { [$0.server] } ?? [])
                do {
                    for try await event in run(servers, own.env.merging(pages?.environment ?? [:]) { $1 }) { continuation.yield(event) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// What the vault's rules add when the page tools are there.
    static func pageRules(_ servers: [McpServer]) -> String {
        guard servers.contains(where: { $0.name == PageToolProtocol.name }) else { return "" }
        return """

        When the user wants a page, a dashboard, a tracker or a view of their own over their notes, or one of those changed, use the \(PageToolProtocol.name) tools and nothing else: page_guide first, then make_page, or read_page and change_page. Never write a file under Pages/ yourself, and never paste a page's code in the answer.
        """
    }
}
