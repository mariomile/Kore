import Foundation
import Observation

// Letting an AI app in from inside Kore (Worker 0.16.0, apps/cloud/src/approvals.ts).
// The page the app opens shows a number and a link here; Kore says who asks
// and offers three numbers, and picking the page's one is the approval.

/// `korenative://approve?url=<the Worker>&id=<the request>`, from the page.
struct ApprovalLink: Identifiable, Equatable, Sendable {
    /// The Worker the page belongs to, as an origin. Only ever compared with
    /// this device's own Kore Cloud: a link never says where a key goes.
    let cloud: String
    let id: String

    init?(_ url: URL) {
        guard let link = URLComponents(url: url, resolvingAgainstBaseURL: false), link.host?.lowercased() == "approve",
              let cloud = link.queryItems?.first(where: { $0.name == "url" })?.value.flatMap(CloudClient.origin),
              let id = link.queryItems?.first(where: { $0.name == "id" })?.value,
              id.range(of: "^[0-9a-f]{16,128}$", options: .regularExpression) != nil else { return nil }
        self.cloud = cloud
        self.id = id
    }
}

/// Who asks to be let in (`GET /approvals/<id>`).
struct AgentRequest: Decodable, Equatable, Sendable {
    /// The name the app gave itself: only `host` says who it is.
    let name: String
    let host: String
    /// The number on the page and two others, sorted.
    let numbers: [Int]

    /// The app Kore knows at that host, for its logo.
    var app: AgentDestination? { AgentDestination.signingIn(from: host) }
}

/// What an agent may do with the notes.
enum AgentAccess: String, Codable, Sendable { case read, write }

/// What Kore Cloud said to an answer.
enum ApprovalReply: Sendable { case taken, wrongNumber, ended }

extension CloudClient {
    /// The request waiting under `id`; nil once it is answered or expired.
    func approval(_ id: String) async throws -> AgentRequest? {
        do { return try await request("/approvals/\(id)") } catch CloudError.http(410, _, _) { return nil }
    }

    func allow(_ id: String, number: Int, access: AgentAccess) async throws -> ApprovalReply {
        struct Allow: Encodable { let decision = "allow"; let number: Int; let access: AgentAccess }
        return try await answer(id, Allow(number: number, access: access))
    }

    /// False when the request had already ended.
    func deny(_ id: String) async throws -> Bool {
        struct Deny: Encodable { let decision = "deny" }
        return try await answer(id, Deny()) == .taken
    }

    private func answer(_ id: String, _ body: some Encodable) async throws -> ApprovalReply {
        let path = "/approvals/\(id)"
        let (data, response) = try await raw(path, method: "POST", body: try JSONEncoder().encode(body), type: "application/json")
        switch response.statusCode {
        case 204: return .taken
        case 409: return .wrongNumber
        case 410: return .ended
        default: throw CloudError.http(response.statusCode, String(decoding: data.prefix(300), as: UTF8.self), path: path)
        }
    }

    /// Shows an agent out (`DELETE /agents/<grant>`): it has to ask again.
    func disconnect(_ agent: CloudAgent) async throws {
        let id = agent.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? agent.id
        let path = "/agents/\(id)"
        let (data, response) = try await raw(path, method: "DELETE")
        guard response.statusCode == 204 else {
            throw CloudError.http(response.statusCode, String(decoding: data.prefix(300), as: UTF8.self), path: path)
        }
    }
}

/// One request on screen, from the link to its answer. Both apps draw it.
@MainActor
@Observable
final class AgentApproval {
    enum Phase: Equatable {
        case loading
        case asking(AgentRequest)
        case allowed(AgentRequest)
        case over(Ending)
    }

    /// Why there is nothing to answer.
    enum Ending: Equatable {
        case noCloud
        case otherCloud(String)
        /// Answered or expired. The answer may have been this very tap, its
        /// reply lost on the way: never say that nothing was connected.
        case ended
        case wrongNumber(AgentRequest)
        case refused

        var title: String {
            switch self {
            case .noCloud: "Kore Cloud isn’t connected here"
            case .otherCloud: "This is for another Kore Cloud"
            case .ended: "This request has ended"
            case .wrongNumber: "That wasn’t the number"
            case .refused: "Nothing was connected"
            }
        }

        var detail: String {
            switch self {
            case .noCloud: "Open the page again on a device that syncs with your Kore Cloud."
            case .otherCloud(let host): "It came from \(host), which isn’t yours. Nothing was connected."
            case .ended: "It was already answered, or it waited too long. If the app isn’t in Connect Agents, start again from it."
            case .wrongNumber(let request): "Nothing was connected. If it was you, start again from \(request.host)."
            case .refused: ""
            }
        }
    }

    private(set) var phase: Phase = .loading
    /// Kore Cloud did not answer: the request may still be open.
    private(set) var problem: String?
    private(set) var answering = false
    var access: AgentAccess = .write

    @ObservationIgnored private let link: ApprovalLink
    /// This device's Kore Cloud, whichever vault is open: approving needs its key only.
    @ObservationIgnored private let own: CloudAccess?

    init(link: ApprovalLink, own: CloudAccess? = CloudAccess.saved) {
        self.link = link
        self.own = own
    }

    func load() async {
        guard phase == .loading, let client = client() else { return }
        problem = nil
        await run {
            let waiting = try await client.approval(link.id)
            phase = waiting.map(Phase.asking) ?? .over(.ended)
        }
    }

    /// Picking a number is the approval; a wrong one ends the request.
    func allow(_ number: Int) async {
        guard case .asking(let request) = phase, !answering, let client = client() else { return }
        await run {
            switch try await client.allow(link.id, number: number, access: access) {
            case .taken: phase = .allowed(request)
            case .wrongNumber: phase = .over(.wrongNumber(request))
            case .ended: phase = .over(.ended)
            }
        }
    }

    func deny() async {
        guard case .asking = phase, !answering, let client = client() else { return }
        await run {
            phase = .over(try await client.deny(link.id) ? .refused : .ended)
        }
    }

    private func client() -> CloudClient? {
        guard let own else { phase = .over(.noCloud); return nil }
        guard CloudClient.origin(own.url) == link.cloud else {
            phase = .over(.otherCloud(URL(string: link.cloud)?.host ?? link.cloud))
            return nil
        }
        return CloudClient(access: own)
    }

    private func run(_ work: () async throws -> Void) async {
        answering = true
        problem = nil
        do { try await work() } catch { problem = error.localizedDescription }
        answering = false
    }
}
