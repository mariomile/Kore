import XCTest
@testable import Kore_Native

/// Letting an AI app in from its browser page (Worker 0.16.0): the link, the
/// number, and which app a sign-in belongs to.
@MainActor
final class AgentApprovalTests: XCTestCase {
    private let id = String(repeating: "0a1b2c3d", count: 4)

    private func link(_ cloud: String, id: String) -> ApprovalLink? {
        URL(string: "korenative://approve?url=\(cloud.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)&id=\(id)").flatMap(ApprovalLink.init)
    }

    /// A Worker with this device paired and `id` asking.
    private func paired() async throws -> (worker: FakeWorker, own: CloudAccess) {
        let worker = try FakeWorker(selfRevoke: true)
        let url = try await worker.start()
        worker.ask(id)
        return (worker, try await CloudClient.claim(url: url, code: worker.startPairing(), name: "iPhone"))
    }

    func testOnlyAnApprovalLinkParses() {
        let cloud = "https://kore-cloud.example.workers.dev"
        XCTAssertEqual(link(cloud, id: id)?.cloud, cloud)
        XCTAssertEqual(link(cloud, id: id)?.id, id)
        XCTAssertEqual(link(cloud + "/", id: id)?.cloud, cloud, "an origin, whatever follows it")
        XCTAssertNil(link("http://kore.example", id: id), "a plain-http Worker off this machine")
        XCTAssertNil(link(cloud, id: "../devices"), "an id that is a path")
        XCTAssertNil(link(cloud, id: "0a1b"), "an id too short to be one")
        XCTAssertNil(URL(string: "korenative://pair?url=\(cloud)&id=\(id)").flatMap(ApprovalLink.init))
    }

    func testThePagesNumberLetsTheAppInAsChosen() async throws {
        let (worker, own) = try await paired()
        defer { worker.stop() }
        let approval = AgentApproval(link: try XCTUnwrap(link(own.url, id: id)), own: own)
        await approval.load()
        guard case .asking(let request) = approval.phase else { return XCTFail("\(approval.phase)") }
        XCTAssertEqual(request, AgentRequest(name: "ChatGPT", host: "chatgpt.com", numbers: [12, 47, 83]))
        XCTAssertEqual(request.app?.mark, "MarkOpenAI")
        approval.access = .read
        await approval.allow(47)
        XCTAssertEqual(approval.phase, .allowed(request))
        XCTAssertEqual(worker.answers, ["allow 47 read"])
    }

    func testAWrongNumberEndsTheRequest() async throws {
        let (worker, own) = try await paired()
        defer { worker.stop() }
        let link = try XCTUnwrap(link(own.url, id: id))
        let approval = AgentApproval(link: link, own: own)
        await approval.load()
        await approval.allow(12)
        guard case .over(.wrongNumber) = approval.phase else { return XCTFail("\(approval.phase)") }
        await approval.allow(47)
        XCTAssertEqual(worker.answers, ["allow 12 write"], "no second try")

        let again = AgentApproval(link: link, own: own)
        await again.load()
        XCTAssertEqual(again.phase, .over(.ended))
    }

    /// Let in from somewhere else, or by a tap whose reply was lost: Kore
    /// must not say that nothing was connected.
    func testDenyingARequestAlreadyAnsweredSaysSo() async throws {
        let (worker, own) = try await paired()
        defer { worker.stop() }
        let link = try XCTUnwrap(link(own.url, id: id))
        let here = AgentApproval(link: link, own: own), elsewhere = AgentApproval(link: link, own: own)
        await here.load()
        await elsewhere.load()
        await elsewhere.allow(47)
        await here.deny()
        XCTAssertEqual(here.phase, .over(.ended))
        XCTAssertEqual(worker.answers, ["allow 47 write"])
    }

    /// The link names a Kore Cloud: this device's key never goes to another one.
    func testALinkForAnotherKoreCloudSendsNothing() async throws {
        let (worker, own) = try await paired()
        defer { worker.stop() }
        let link = try XCTUnwrap(link("https://other.example", id: id))
        let approval = AgentApproval(link: link, own: own)
        await approval.load()
        XCTAssertEqual(approval.phase, .over(.otherCloud("other.example")))
        let alone = AgentApproval(link: link, own: nil)
        await alone.load()
        XCTAssertEqual(alone.phase, .over(.noCloud))
        XCTAssertEqual(worker.answers, [])
    }

    /// One row per known app, by the site it signs in from; a name alone never
    /// wears a logo.
    func testConnectedAppsAreToldApartByTheirSite() {
        func grant(_ id: String, _ name: String, _ host: String?, _ access: AgentAccess? = nil) -> CloudAgent {
            CloudAgent(id: id, name: name, host: host, access: access)
        }
        let rows = ConnectedAgent.rows([
            grant("1", "ChatGPT", "notes-helper.example", .read),
            grant("2", "Claude", "claude.ai", .read),
            grant("3", "Claude Desktop", "claude.ai", .write),
            grant("4", "Claude Code (kore)", "localhost", .write),
            grant("5", "ChatGPT", nil),
            grant("6", "Claude", "127.0.0.1", .read),
        ])
        XCTAssertEqual(rows.map(\.name), ["Claude", "ChatGPT", "Claude Code", "ChatGPT", "Claude"])
        XCTAssertEqual(rows.map(\.mark), ["MarkClaude", "MarkOpenAI", "MarkClaude", nil, nil])
        XCTAssertEqual(rows[0].grants.map(\.id), ["2", "3"])
        XCTAssertEqual(rows.map(\.summary), ["Reads and edits", "Connected through Kore Cloud", "Reads and edits", "Reads only", "Reads only"])
    }

    /// Disconnect shows an app out every time it signed in, and only that app.
    func testDisconnectEndsEverySignInOfTheApp() async throws {
        let (worker, own) = try await paired()
        defer { worker.stop() }
        worker.letIn("owner:1", name: "Claude", host: "claude.ai", access: "write")
        worker.letIn("owner:2", name: "Claude", host: "claude.ai", access: "read")
        worker.letIn("owner:3", name: "Grok", host: "grok.com", access: "read")
        let saved = CloudAccess.saved, pairedVault = KoreCloudSync.pairedVaultID
        defer {
            CloudAccess.saved = saved
            UserDefaults.standard.set(pairedVault, forKey: "cloud.vault")
        }
        CloudAccess.saved = own
        let vaultID = "device:Vaults/Agents-\(UUID().uuidString.prefix(6))"
        KoreCloudSync.pair(vaultID: vaultID)
        let cloud = KoreCloudSync(store: VaultStore(vault: Vault(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)), id: vaultID))
        let claude = try XCTUnwrap(ConnectedAgent.rows([CloudAgent(id: "owner:1", name: "Claude", host: "claude.ai")]).first)
        try await cloud.disconnect(claude)
        XCTAssertEqual(worker.agentIDs, ["owner:3"])
        XCTAssertEqual(cloud.agents.map(\.id), ["owner:3"])
    }
}
