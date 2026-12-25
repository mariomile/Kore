import Foundation

/// Episode Undo (Tauri's undoEpisode in cyber-brain/memory-view.ts): the
/// vault's own kit takes back what an episode wrote, restores what it
/// replaced and archives it, with its own run record. Kore never edits the
/// memory files itself (`MemoryKitScript`).
enum MemoryUndo {
    /// Only the kit's own episodes, under its system folder (memory-screen.tsx).
    static func canUndo(_ entry: MemoryEpisodeEntry, _ config: CyberBrainConfig) -> Bool {
        entry.recorded == .episode && entry.path.hasPrefix(config.systemPath + "/")
    }

    /// Undoes `episode`; hands back how many lines, changed since, it left as they were.
    static func run(_ episode: String, root: URL) async throws -> Int? {
        kept(try await MemoryKitScript.command(["undo", "--by=user", "--episode=\(episode)"], in: root))
    }

    static func kept(_ output: String) -> Int? {
        output.firstMatch(of: /(\d+) write\(s\) left as they were/).flatMap { Int($0.1) }
    }
}
