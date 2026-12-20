import Foundation

/// Episode Undo (Tauri's undoEpisode in cyber-brain/memory-view.ts): the
/// vault's own kit takes back what an episode wrote, restores what it
/// replaced and archives it, with its own run record. Kore never edits the
/// memory files itself; it runs `<system>/scripts/brain.mjs undo` with Node,
/// fixed arguments, in the vault root (as kit_script.rs does).
enum MemoryUndo {
    enum Outcome: Equatable {
        /// Undone; `kept` lines changed since were left as they are.
        case undone(kept: Int?)
        case failed(String)
    }

    static func scriptPath(_ config: CyberBrainConfig) -> String { "\(config.systemPath)/scripts/brain.mjs" }

    /// Only the kit's own episodes, under its system folder (memory-screen.tsx).
    static func canUndo(_ entry: MemoryEpisodeEntry, _ config: CyberBrainConfig) -> Bool {
        entry.recorded == .episode && entry.path.hasPrefix(config.systemPath + "/")
    }

    static func run(_ episode: String, config: CyberBrainConfig, root: URL) async -> Outcome {
        await Task.detached(priority: .userInitiated) { () -> Outcome in
            let script = root.appending(path: scriptPath(config))
            guard FileManager.default.fileExists(atPath: script.path(percentEncoded: false)) else {
                return .failed("This vault has no memory script at \(scriptPath(config)).")
            }
            guard let node = AgentCLI.binary("node") else {
                return .failed("Undo needs Node.js on this Mac to run the vault’s memory script.")
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: node)
            process.arguments = [script.path(percentEncoded: false), "undo", "--agent=kore", "--by=user", "--episode=\(episode)"]
            process.currentDirectoryURL = root
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = AgentCLI.searchPath + ":" + (env["PATH"] ?? "")
            process.environment = env
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            do { try process.run() } catch { return .failed(error.localizedDescription) }
            let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timer)
            let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let failure = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            timer.cancel()
            return outcome(status: process.terminationStatus, output: output, error: failure)
        }.value
    }

    /// The kit's answer: exit 0 is done (its line may say how many writes it
    /// left), anything else carries the kit's own message.
    static func outcome(status: Int32, output: String, error: String) -> Outcome {
        guard status == 0 else {
            var message = error.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            if message.hasPrefix("error: ") { message.removeFirst(7) }
            return .failed(message.isEmpty ? "The memory script stopped (exit \(status))." : message)
        }
        let kept = output.firstMatch(of: /(\d+) write\(s\) left as they were/).flatMap { Int($0.1) }
        return .undone(kept: kept)
    }
}
