import Foundation

/// The vault's own memory script (cyber-brain's `brain.mjs`), run through the
/// `kore` CLI this app ships: it finds Node, checks what may be written, and
/// runs the script only once its current content was allowed on this Mac. The
/// permission is one for Kore, `kore mcp` and every agent on this Mac.
enum MemoryKitScript {
    struct Status: Decodable, Equatable, Sendable {
        enum Trust: String, Decodable, Sendable { case trusted, new, changed }
        let version: String
        let script: String
        let trust: Trust
        let digest: String
        /// The kit this Kore ships. Nil from a `kore` that doesn't say.
        let bundled: String?

        /// The newer kit Kore can put in, if the vault runs an older one.
        var update: String? { bundled.flatMap { CyberBrainConfig.isOlder(version, than: $0) ? $0 : nil } }
    }

    struct Issue: Decodable, Equatable, Sendable {
        let level: String
        let place: String
        let message: String

        private enum CodingKeys: String, CodingKey { case level, place = "where", message = "msg" }
    }

    struct Problem: LocalizedError, Equatable {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func status(in root: URL) async throws -> Status { try await brain(["status"], in: root) }

    /// Allow the script content `digest` names: refused if it changed since.
    static func allow(_ digest: String, in root: URL) async throws -> Status {
        _ = try await run(["trust", "--digest=\(digest)"], in: root)
        return try await status(in: root)
    }

    /// Take the permission back: memory writes wait for a new yes.
    static func disallow(in root: URL) async throws -> Status { try await brain(["untrust"], in: root) }

    /// Put in the kit Kore ships, with the kit's own `upgrade`.
    static func update(in root: URL) async throws -> Status { try await brain(["upgrade"], in: root) }

    /// The kit's own health report.
    static func check(in root: URL) async throws -> [Issue] {
        struct Report: Decodable { let issues: [Issue] }
        return try read(Report.self, Data(try await command(["check", "--json"], in: root).utf8)).issues
    }

    /// Run one kit command and hand back what it printed.
    static func command(_ args: [String], in root: URL) async throws -> String {
        struct Answer: Decodable { let output: String }
        let answer: Answer = try await brain(args, in: root)
        return answer.output
    }

    private static func brain<T: Decodable>(_ args: [String], in root: URL) async throws -> T {
        try read(T.self, await run(args, in: root))
    }

    private static func read<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch {
            throw Problem("The memory script printed something Kore could not read.")
        }
    }

    /// `kore --graph <root> --json brain <args>`: its JSON, or why it stopped.
    private static func run(_ args: [String], in root: URL) async throws -> Data {
        guard let cli = MCPClients.cliPath else {
            throw Problem("Memory runs the kore command, and this build of Kore has none.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cli)
        process.arguments = ["--graph", root.path, "--json", "brain"] + args
        process.environment = AgentCLI.environment()
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        // `kore` stops a script that hangs, so this always ends.
        let printed = out.fileHandleForReading.readDataToEndOfFile()
        let failure = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw problem(status: process.terminationStatus, error: failure) }
        return printed
    }

    /// The last line `kore` wrote, without its name.
    static func problem(status: Int32, error: String) -> Problem {
        let line = error.split(separator: "\n").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let message = line.hasPrefix("kore: ") ? String(line.dropFirst(6)) : line
        return Problem(message.isEmpty ? "The memory script stopped (exit \(status))." : message)
    }
}
