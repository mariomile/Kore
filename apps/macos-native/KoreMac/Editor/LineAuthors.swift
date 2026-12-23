import Foundation

/// Who wrote each line (Tauri's line-author-shading, Plan 33 A3) with
/// Settings > Writing > Show who wrote each line, from the vault's Git
/// history: `git blame` over the text as shown, then each commit's
/// `Kore-Agent` trailer. Without the setting AgentInk alone says who, for a day.
enum LineAuthors {
    static let showAllKey = "kore.mac.lineAuthors"
    static var showAll: Bool { UserDefaults.standard.bool(forKey: showAllKey) }

    /// The lines of `content` an agent (or the Kore host) last wrote; nil
    /// without Git, a repository, or any such line.
    static func writers(of path: String, content: String, root: URL) -> LineWriters? {
        guard NoteGit.available, FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else { return nil }
        let shown = FileManager.default.temporaryDirectory.appendingPathComponent("kore-blame-\(UUID().uuidString).md")
        guard (try? content.write(to: shown, atomically: true, encoding: .utf8)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: shown) }
        guard let blame = NoteGit.git(["blame", "--line-porcelain", "--contents", shown.path, "--", path], in: root) else { return nil }

        // Each final line's commit and time.
        var byLine: [(Int, String, TimeInterval)] = []
        var commit = ""
        var time: TimeInterval = 0
        var line = 0
        for row in blame.split(separator: "\n", omittingEmptySubsequences: false) {
            if row.hasPrefix("\t") {
                byLine.append((line, commit, time))
                continue
            }
            let parts = row.split(separator: " ")
            if parts.count >= 3, parts[0].count == 40, let final = Int(parts[2]) {
                commit = String(parts[0])
                line = final - 1
            } else if parts.first == "author-time", parts.count == 2, let t = TimeInterval(parts[1]) {
                time = t
            }
        }
        let wanted = Set(byLine.map(\.1)).subtracting([String(repeating: "0", count: 40)])
        guard !wanted.isEmpty,
              let log = NoteGit.git(["log", "--no-walk", "--format=%H%x1f%an%x1f%(trailers:key=Kore-Agent,valueonly,separator=%x2C)%x1e"] + Array(wanted), in: root)
        else { return nil }
        var writers: [String: String] = [:]
        for record in log.split(separator: "\u{1e}") {
            let fields = record.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }
            let agent = fields.count > 2 ? fields[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if !agent.isEmpty { writers[fields[0]] = agent }
            else if fields[1] == "Kore host" { writers[fields[0]] = "Kore host" }
        }
        let wrote = Dictionary(byLine.compactMap { index, commit, time in
            writers[commit].map { (index, LineWriter(agent: $0, atMs: Int64(time) * 1000, source: .history)) }
        }, uniquingKeysWith: { first, _ in first })
        return wrote.isEmpty ? nil : LineWriters(content) { index, _ in wrote[index] }
    }
}
