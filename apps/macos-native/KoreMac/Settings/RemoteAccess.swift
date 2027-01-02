import AppKit
import Foundation
import Observation
import Security

/// Settings > Connect Agents > Advanced > Remote access (Tauri's
/// `remote-access.ts` + `remote_mcp.rs`): one switch that runs
/// `kore mcp --http` for this vault and publishes it with Tailscale Funnel,
/// so Claude on the web, ChatGPT, Grok and other cloud agents can use it
/// while this Mac is awake. The token and the named agents' keys live in
/// the Keychain under the same names the Kore app uses, so an agent set up
/// in one app keeps working in the other.
@MainActor
@Observable
final class RemoteAccess {
    static let shared = RemoteAccess()
    /// The switches go with the token: on for the installed Kore, they would
    /// have a test build take its port and refuse its agents.
    static let enabledKey = AppBuild.current.own("kore.mac.remoteAccessEnabled")
    static let readOnlyKey = AppBuild.current.own("kore.mac.remoteAccessReadOnly")
    static let port = 8765
    static let tokenSecret = "kore-mcp-token"
    static let agentsSecret = "kore-mcp-agents"

    /// What a named agent may do with the tools that write (`kore mcp` reads the same words).
    enum Access: String, Codable, CaseIterable, Identifiable {
        case read, write
        var id: String { rawValue }
        var label: String {
            switch self {
            case .read: "Read only"
            case .write: "Read and write"
            }
        }
    }

    struct Agent: Codable, Identifiable, Equatable {
        let id: String
        let name: String
        let key: String
        var access: Access

        init(id: String, name: String, key: String, access: Access) {
            self.id = id; self.name = name; self.key = key; self.access = access
        }

        /// Reads `access`, or the older `write` flag the Kore app once kept. An
        /// agent Kore T let propose changes only reads: Kore has no place to
        /// accept them.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            key = try c.decode(String.self, forKey: .key)
            if let word = try c.decodeIfPresent(String.self, forKey: .access) {
                access = Access(rawValue: word) ?? .read
            } else {
                access = try c.decodeIfPresent(Bool.self, forKey: .write) == true ? .write : .read
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id); try c.encode(name, forKey: .name)
            try c.encode(key, forKey: .key); try c.encode(access, forKey: .access)
        }

        enum CodingKeys: String, CodingKey { case id, name, key, access, write }
    }

    enum Tunnel: Equatable { case on, noTailscale, offline(String), needsEnable(URL), error(String) }

    enum Phase: Equatable { case off, starting, on(publicURL: String?, tunnel: Tunnel), error(String) }

    private(set) var phase: Phase = .off
    private(set) var agents: [Agent] = []
    private var child: Process?
    private var root: URL?
    private var quitObserver: NSObjectProtocol?
    /// The latest start: a slower earlier one never overwrites what it says.
    private var startID = 0

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Writes from remote agents are blocked until turned off (Tauri's default too).
    static var readOnly: Bool {
        get { UserDefaults.standard.object(forKey: readOnlyKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: readOnlyKey) }
    }

    static var localURL: String { "http://127.0.0.1:\(port)/mcp" }

    var url: String? {
        guard case .on(let publicURL, _) = phase else { return nil }
        return publicURL ?? Self.localURL
    }

    /// The vault the server serves; starts it when the switch is on.
    func attach(_ vault: URL) {
        root = vault
        agents = Self.loadAgents()
        if quitObserver == nil {
            quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { RemoteAccess.shared.terminateChild() }
            }
        }
        if Self.enabled { restart() }
    }

    func setEnabled(_ on: Bool) {
        Self.enabled = on
        if on { restart() } else { Task { await stop() } }
    }

    func setReadOnly(_ on: Bool) {
        Self.readOnly = on
        if Self.enabled { restart() }
    }

    /// (Re)starts the server with the current token, agents and read-only switch.
    func restart() {
        guard let root else { return }
        phase = .starting
        startID += 1
        let id = startID
        Task {
            let next = await start(root)
            if id == startID { phase = next }
        }
    }

    func stop() async {
        startID += 1
        _ = await Self.tailscale(["funnel", "--bg", String(Self.port), "off"])
        terminateChild()
        phase = .off
    }

    // MARK: Token and agents

    static func token() -> String {
        if let existing = Keychain.string(tokenSecret), existing.count >= 24 { return existing }
        let token = randomToken()
        Keychain.setString(token, tokenSecret)
        return token
    }

    /// A new token: every agent that signed in with the old one is disconnected.
    func rotateToken() {
        Keychain.setString(Self.randomToken(), Self.tokenSecret)
        if Self.enabled { restart() }
    }

    func addAgent(_ name: String, access: Access) throws -> Agent {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Problem("Give the agent a name.") }
        guard !agents.contains(where: { $0.name.lowercased() == trimmed.lowercased() }) else {
            throw Problem("An agent called “\(trimmed)” already has a key.")
        }
        let agent = Agent(id: String(Self.randomToken().prefix(16)), name: trimmed, key: Self.randomToken(), access: access)
        save(agents + [agent])
        return agent
    }

    func setAccess(_ id: String, _ access: Access) {
        save(agents.map { var a = $0; if a.id == id { a.access = access }; return a })
    }

    func removeAgent(_ id: String) { save(agents.filter { $0.id != id }) }

    /// The sentence a user pastes into any agent: the public `setup.md` holds the steps and no secret.
    static func setupPrompt(_ mcpURL: String) -> String {
        let base = mcpURL.hasSuffix("/mcp") ? String(mcpURL.dropLast(4)) : mcpURL
        return "Read \(base)/setup.md and connect to my Kore vault. Ask me for the key when you need it."
    }

    struct Problem: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private func save(_ list: [Agent]) {
        agents = list
        if let data = try? JSONEncoder().encode(list) { Keychain.setString(String(decoding: data, as: UTF8.self), Self.agentsSecret) }
        if Self.enabled { restart() }
    }

    private static func loadAgents() -> [Agent] {
        guard let text = Keychain.string(agentsSecret) else { return [] }
        return (try? JSONDecoder().decode([Agent].self, from: Data(text.utf8))) ?? []
    }

    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Server and Funnel

    private func start(_ root: URL) async -> Phase {
        terminateChild()
        guard let cli = MCPClients.cliPath else { return .error("Remote access runs the `kore` command, and this build of Kore has none.") }
        let status = await Self.tailscale(["status", "--json"])
        let node = status.map { Self.parseStatus($0.out) }
        var origin: String?
        if case .online(let dns)? = node { origin = "https://\(dns)" }

        var args = ["--graph", root.path, "mcp", "--http", "127.0.0.1:\(Self.port)"]
        if Self.readOnly { args.append("--read-only") }
        if let origin { args += ["--public-url", origin] }
        let process = Self.endingWithKore(cli, args)
        var env = ProcessInfo.processInfo.environment
        env["KORE_MCP_TOKEN"] = Self.token()
        env["KORE_MCP_AGENTS"] = String(decoding: (try? JSONEncoder().encode(agents)) ?? Data("[]".utf8), as: UTF8.self)
        process.environment = env
        let errPipe = Pipe()
        let lastLine = LastLine()
        // Drained as it comes, so a chatty server never blocks on a full pipe.
        errPipe.fileHandleForReading.readabilityHandler = { lastLine.add($0.availableData) }
        process.standardError = errPipe
        process.standardOutput = FileHandle.nullDevice
        do { try process.run() } catch { return .error(error.localizedDescription) }
        child = process
        try? await Task.sleep(for: .milliseconds(800))
        if !process.isRunning {
            errPipe.fileHandleForReading.readabilityHandler = nil
            if child === process { child = nil }
            return .error(lastLine.value ?? "kore mcp stopped. Is another app already serving port \(Self.port)?")
        }
        switch node {
        case nil: return .on(publicURL: nil, tunnel: .noTailscale)
        case .offline(let message)?: return .on(publicURL: nil, tunnel: .offline(message))
        case .online(let dns)?:
            let funnel = await Self.tailscale(["funnel", "--bg", String(Self.port)], timeout: 8)
            return .on(publicURL: "https://\(dns)/mcp", tunnel: Self.parseFunnel(funnel))
        }
    }

    /// `command` as a child that ends when Kore does, also by a crash or a
    /// force quit: left behind, it would keep answering agents, and the next
    /// Kore would find its port taken. The shell becomes the command, so its
    /// pid and exit are the command's own. Beside it a `cat` reads a pipe that
    /// only Kore holds open, and stops the command when the pipe closes.
    static func endingWithKore(_ command: String, _ args: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let script = #"exec 3<&0 </dev/null; (cat <&3 >/dev/null; kill $$) 2>/dev/null & exec 3<&-; exec "$@""#
        process.arguments = ["-c", script, "sh", command] + args
        let held = Pipe()
        process.standardInput = held
        // A command that ended by itself takes its `cat` along.
        process.terminationHandler = { _ in try? held.fileHandleForWriting.close() }
        return process
    }

    fileprivate func terminateChild() {
        guard let child else { return }
        if child.isRunning { child.terminate() }
        self.child = nil
    }

    enum Node: Equatable { case online(String), offline(String) }

    /// `tailscale status --json`: connected, and under which MagicDNS name.
    static func parseStatus(_ stdout: String) -> Node {
        guard let json = try? JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any] else {
            return .offline("Tailscale did not answer. Open the Tailscale app.")
        }
        guard json["BackendState"] as? String == "Running" else { return .offline("Tailscale is not connected. Open it and sign in.") }
        var dns = ((json["Self"] as? [String: Any])?["DNSName"] as? String) ?? ""
        if dns.hasSuffix(".") { dns.removeLast() }
        return dns.isEmpty ? .offline("Turn on MagicDNS in the Tailscale admin console.") : .online(dns)
    }

    /// A `tailscale funnel` run: when Funnel is off for the tailnet the CLI
    /// prints a login.tailscale.com link and waits; the link is the answer.
    static func parseFunnel(_ run: Run?) -> Tunnel {
        guard let run else { return .noTailscale }
        let output = run.out + "\n" + run.err
        if let range = output.range(of: #"https://login\.tailscale\.com/f/\S+"#, options: .regularExpression),
           let url = URL(string: String(output[range])) { return .needsEnable(url) }
        if run.code == 0 { return .on }
        let line = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return .error(line ?? "tailscale funnel failed")
    }

    struct Run { let code: Int32; let out: String; let err: String }

    /// Where the Tailscale CLI lives on a Mac (GUI apps start with a short PATH).
    static var tailscalePath: String? {
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/tailscale" }
        return (path + ["/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"])
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Runs the Tailscale CLI off the main thread, cut off after `timeout`; nil when it isn't installed.
    static func tailscale(_ args: [String], timeout: TimeInterval = 5) async -> Run? {
        guard let binary = tailscalePath else { return nil }
        return await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = args
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            guard (try? process.run()) != nil else { return nil }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning, Date() < deadline { usleep(50_000) }
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            return Run(code: process.terminationStatus,
                       out: String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                       err: String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }.value
    }
}

/// The last line a child wrote to stderr, kept across pipe reads.
private final class LastLine: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    func add(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        text = String((text + String(decoding: data, as: UTF8.self)).suffix(2000))
    }

    var value: String? {
        lock.lock(); defer { lock.unlock() }
        return text.split(separator: "\n").last.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
