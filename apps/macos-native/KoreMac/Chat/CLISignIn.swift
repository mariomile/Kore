import Foundation

/// One subscription CLI's sign-in, as Settings > AI drives it (Tauri's
/// cli-sign-in-flows.ts over claude-auth.ts and codex-cli.ts). The flow and
/// the credentials belong to the CLI: Kore starts it, relays the page it
/// prints and reads its status.
enum CLISignIn: String, CaseIterable, Identifiable, Sendable {
    case claude, codex

    var id: String { rawValue }

    struct Status: Equatable, Sendable {
        let loggedIn: Bool
        let detail: String
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The CLI as people know it.
    var cliName: String { self == .claude ? "Claude Code" : "Codex" }
    /// The account the subscription belongs to.
    var accountName: String { self == .claude ? "Claude" : "ChatGPT" }
    var binary: String { self == .claude ? "claude" : "codex" }
    var installCommand: String { self == .claude ? "npm install -g @anthropic-ai/claude-code" : "npm install -g @openai/codex" }
    /// Claude Code opens the browser itself: Kore keeps the page as a fallback.
    var cliOpensBrowser: Bool { self == .claude }

    private var statusArgs: [String] { self == .claude ? ["auth", "status", "--json"] : ["login", "status"] }
    private var loginArgs: [String] { self == .claude ? ["auth", "login", "--claudeai"] : ["login"] }
    private var logoutArgs: [String] { self == .claude ? ["auth", "logout"] : ["logout"] }
    private var pagePattern: String {
        self == .claude ? #"https://(?:claude\.ai|claude\.com|platform\.claude\.com)/\S*oauth\S*"# : #"https://auth\.openai\.com/\S+"#
    }

    var installed: Bool { AgentCLI.binary(binary) != nil }

    /// Whether the CLI is signed in, and as whom. Throws when it can't run.
    func status() async throws -> Status {
        let run = try await Self.run(binary, statusArgs)
        switch self {
        case .claude:
            guard let data = run.lines.joined(separator: "\n").data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let loggedIn = json["loggedIn"] as? Bool else {
                throw Failure(message: "this Claude Code version can’t report its sign-in, update it")
            }
            return Status(loggedIn: loggedIn, detail: Self.claudeDetail(json, loggedIn: loggedIn))
        case .codex:
            return Status(loggedIn: run.code == 0, detail: run.lines.last?.trimmingCharacters(in: .whitespaces) ?? "")
        }
    }

    /// Runs the CLI's own sign-in; `onPage` gets the page it prints, once.
    /// Cancelling the task stops the CLI. Returns the CLI's words on failure.
    func signIn(onPage: @escaping @Sendable (URL) -> Void) async throws -> String? {
        let pattern = try NSRegularExpression(pattern: pagePattern)
        let seen = Once()
        let run = try await Self.run(binary, loginArgs) { line in
            guard !seen.done, let match = pattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let range = Range(match.range, in: line), let url = URL(string: String(line[range])) else { return }
            seen.done = true
            onPage(url)
        }
        if run.code == 0 { return nil }
        return run.lines.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "Sign-in didn’t complete."
    }

    func signOut() async {
        _ = try? await Self.run(binary, logoutArgs)
    }

    /// claudeAuthDetail: who is signed in and on which plan.
    private static func claudeDetail(_ json: [String: Any], loggedIn: Bool) -> String {
        guard loggedIn else { return "Not signed in" }
        if json["authMethod"] as? String == "api_key" { return "Claude Code uses an API key, not your Claude subscription." }
        let plans = ["pro": "Claude Pro", "max": "Claude Max", "team": "Claude Team", "enterprise": "Claude Enterprise"]
        let plan = (json["subscriptionType"] as? String).flatMap { plans[$0] }
        let email = json["email"] as? String
        switch (email, plan) {
        case let (email?, plan?): return "Signed in as \(email) · \(plan)"
        case let (email?, nil): return "Signed in as \(email)"
        case let (nil, plan?): return "Signed in · \(plan)"
        default: return "Signed in with your Claude account."
        }
    }

    // MARK: The process

    /// The page is relayed once; the lines arrive on one reader.
    private final class Once: @unchecked Sendable { var done = false }

    private struct Run: Sendable {
        let code: Int32
        let lines: [String]
    }

    /// Runs `binary` with stdout and stderr merged into lines, each handed to
    /// `onLine` as it arrives. Cancelling the calling task stops the process.
    private static func run(_ name: String, _ arguments: [String], onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Run {
        guard let binary = AgentCLI.binary(name) else { throw Failure(message: "\(name) was not found") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = AgentCLI.searchPath
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        return try await withTaskCancellationHandler {
            try await Task.detached {
                do { try process.run() } catch { throw Failure(message: "Could not start \(name).") }
                var lines: [String] = []
                var buffer = Data()
                for try await byte in output.fileHandleForReading.bytes {
                    if byte != 0x0A { buffer.append(byte); continue }
                    let line = String(decoding: buffer, as: UTF8.self)
                    buffer.removeAll(keepingCapacity: true)
                    lines.append(line)
                    onLine(line)
                }
                if !buffer.isEmpty {
                    let line = String(decoding: buffer, as: UTF8.self)
                    lines.append(line)
                    onLine(line)
                }
                process.waitUntilExit()
                return Run(code: process.terminationStatus, lines: lines)
            }.value
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
