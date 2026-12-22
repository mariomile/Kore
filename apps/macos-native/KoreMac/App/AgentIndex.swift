import Foundation
import Observation

/// Keeps the vault's `.kore/index.sqlite` current for the agents: `kore mcp`,
/// the skills' `kore` commands and remote access answer backlinks, tags,
/// tasks and search from it, and search by meaning from its vectors. The
/// Kore app (Tauri) wrote it while it ran; here the bundled `kore index
/// --embed` does, the same projection and embedding pass the app runs
/// (apps/cli/src/indexer.rs), a little while after the vault last changed.
///
/// `kore index` hosts the core's indexer under Node, so it needs Node on this
/// Mac. It holds while the Kore app runs, which writes the file itself.
@MainActor
@Observable
final class AgentIndex {
    static let shared = AgentIndex()

    enum State: Equatable {
        case idle, indexing
        case current(Date)
        case noNode
        case failed(String)
    }

    /// Changes come in bursts (a save per pause in typing, a pull): one run
    /// after the vault has been quiet this long.
    static let quiet: TimeInterval = 30

    private(set) var state: State = .idle
    var holds: () -> Bool = { false }
    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var pending: DispatchWorkItem?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var timer: Timer?

    func attach(_ store: VaultStore) {
        root = store.vault.root
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        // Writes from other apps and Kore Cloud; this app's own saves and
        // removals come through `changed()` from the store's local changes.
        observers = [Notification.Name.koreNoteChangedOnDisk, .koreFilesChangedOnDisk].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AgentIndex.shared.changed() }
            }
        }
        // A safety net for what no event names (a folder pulled in a batch):
        // the run reconciles by file times, so a quiet vault costs a scan.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            MainActor.assumeIsolated { AgentIndex.shared.soon(after: 0) }
        }
        timer?.tolerance = 120
        soon(after: 5)
    }

    /// The vault changed: index once it has been quiet for a while.
    func changed() { soon(after: Self.quiet) }

    private func soon(after delay: TimeInterval) {
        pending?.cancel()
        let work = DispatchWorkItem { Task { @MainActor in await AgentIndex.shared.run() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func run() async {
        guard let root, let cli = MCPClients.cliPath, !holds() else { return }
        // One run at a time; a change during it gets one more run after.
        guard !running else { again = true; return }
        running = true
        state = .indexing
        state = await Task.detached(priority: .utility) { Self.index(root, cli: cli) }.value
        running = false
        if again { again = false; changed() }
    }

    /// One `kore index` pass over the vault at `root`, with the vectors unless
    /// the user turned search by meaning for agents off (`AgentModel`).
    nonisolated static func index(_ root: URL, cli: String) -> State {
        guard let node = AgentCLI.binary("node") else { return .noNode }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cli)
        process.arguments = ["--graph", root.path, "index"] + (AgentModel.embeds ? ["--embed"] : [])
        var env = ProcessInfo.processInfo.environment
        env["KORE_NODE"] = node
        process.environment = env
        process.qualityOfService = .utility
        let err = Pipe()
        process.standardError = err
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .failed(error.localizedDescription) }
        let said = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let last = String(decoding: said, as: UTF8.self).split(separator: "\n").last.map(String.init)
            return .failed(last ?? "kore index stopped (\(process.terminationStatus))")
        }
        return .current(Date())
    }
}
