import Foundation
import Observation

/// The model behind the agents' search by meaning: the file `kore mcp` embeds
/// a question with and `kore index --embed` embeds the notes with, the one the
/// Kore app (Tauri) used and in the folder it kept it. Off until the user
/// turns it on, as there, since it downloads about 330 MB; on by itself where
/// the file already is. The bundled `kore model` owns the download (pinned,
/// checked, resumed); ⌘K keeps Apple's own model (`SemanticIndex`).
@MainActor
@Observable
final class AgentModel {
    static let shared = AgentModel()
    nonisolated static let key = "kore.mac.agentSemantic"

    enum State: Equatable {
        case unknown, missing
        case downloading(Double)
        case ready
        case failed(String)
    }

    /// One line of `kore model --json`: progress, or the state (last).
    struct Line: Decodable, Equatable {
        var done: UInt64?
        var total: UInt64?
        var path: String?

        var fraction: Double? {
            guard let done, let total, total > 0 else { return nil }
            return Double(done) / Double(total)
        }
    }

    private(set) var state: State = .unknown
    /// What the user chose; nil until they do.
    private var choice = UserDefaults.standard.object(forKey: AgentModel.key) as? Bool
    @ObservationIgnored private var running = false

    var on: Bool { choice ?? (state == .ready) }

    /// The index pass skips the vectors only when the user turned them off.
    nonisolated static var embeds: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    func set(_ on: Bool) {
        choice = on
        UserDefaults.standard.set(on, forKey: Self.key)
        guard on else { return }
        if state == .ready { AgentIndex.shared.changed() } else { Task { await update() } }
    }

    /// Reads whether the model is here, and downloads it when the user asked for it.
    func update() async {
        guard !running, let cli = MCPClients.cliPath else { return }
        running = true
        defer { running = false }
        state = await Self.run(cli, download: false) { _ in }
        guard choice == true, state != .ready else { return }
        state = .downloading(0)
        state = await Self.run(cli, download: true) { fraction in
            Task { @MainActor in
                if case .downloading = AgentModel.shared.state { AgentModel.shared.state = .downloading(fraction) }
            }
        }
        if state == .ready { AgentIndex.shared.changed() }
    }

    /// `kore model --json [--download]` to its end. Quitting Kore stops a
    /// download with it; the next launch resumes it.
    nonisolated static func run(_ cli: String, download: Bool, progress: @escaping @Sendable (Double) -> Void) async -> State {
        await Task.detached(priority: .utility) { () async -> State in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: cli)
            process.arguments = ["model", "--json"] + (download ? ["--download"] : [])
            let out = Pipe(), errors = Pipe()
            process.standardOutput = out
            process.standardError = errors
            process.standardInput = FileHandle.nullDevice
            var last = Line()
            do {
                try process.run()
                for try await text in out.fileHandleForReading.bytes.wireLines {
                    guard let line = try? JSONDecoder().decode(Line.self, from: Data(text.utf8)) else { continue }
                    if let fraction = line.fraction { progress(fraction) }
                    last = line
                }
            } catch { return .failed(error.localizedDescription) }
            let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                return .failed(said.split(separator: "\n").last.map(String.init) ?? "kore model stopped (\(process.terminationStatus))")
            }
            return last.path == nil ? .missing : .ready
        }.value
    }
}
