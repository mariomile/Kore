import Foundation

/// Who wrote each line (Tauri's line-author-shading, Plan 33 A3) with
/// Settings > Writing > Show who wrote each line, from the vault's Git
/// history: `git blame` over the text as shown, then each commit's
/// `Kore-Agent` trailer. Lines in a row by one agent wear one mark
/// (MacAgentMarks). Without the setting AgentInk alone says who, for a day.
enum LineAuthors {
    static let showAllKey = "kore.mac.lineAuthors"
    static var showAll: Bool { UserDefaults.standard.bool(forKey: showAllKey) }

    struct Line: Sendable {
        let index: Int
        let agent: String
        let atMs: Int64
    }

    /// Lines in a row one agent wrote, those with no word in them keeping
    /// them together: where the first is and where they all are.
    struct Block: Equatable, Sendable {
        let agent: String
        /// When the latest of them was written.
        var atMs: Int64
        var first: NSRange
        var range: NSRange
    }

    static func blocks(_ lines: [Line], in text: String, but inked: [NSRange] = []) -> [Block] {
        guard !lines.isEmpty else { return [] }
        let whole = text as NSString, by = Dictionary(lines.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        var found: [Block] = []
        var open = false
        // Its properties are not lines of the page.
        let body = NoteFrontmatter(text).bodyOffset
        var location = 0, index = 0
        while location < whole.length {
            let (range, next) = AgentActivity.line(at: location, in: whole)
            if range.location >= body, AgentActivity.hasWords(whole.substring(with: range)) {
                let line = inked.contains { NSLocationInRange(range.location, $0) } ? nil : by[index]
                if let line {
                    if open, let last = found.last, last.agent == line.agent {
                        found[found.count - 1].range = NSUnionRange(last.range, range)
                        found[found.count - 1].atMs = max(last.atMs, line.atMs)
                    } else {
                        found.append(Block(agent: line.agent, atMs: line.atMs, first: range, range: range))
                    }
                }
                open = line != nil
            }
            (location, index) = (next, index + 1)
        }
        return found
    }

    /// The lines of `content` an agent (or the Kore host) last wrote; empty
    /// without Git, a repository, or any such line.
    static func lines(of path: String, content: String, root: URL) -> [Line] {
        guard NoteGit.available, FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else { return [] }
        let shown = FileManager.default.temporaryDirectory.appendingPathComponent("kore-blame-\(UUID().uuidString).md")
        guard (try? content.write(to: shown, atomically: true, encoding: .utf8)) != nil else { return [] }
        defer { try? FileManager.default.removeItem(at: shown) }
        guard let blame = NoteGit.git(["blame", "--line-porcelain", "--contents", shown.path, "--", path], in: root) else { return [] }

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
        else { return [] }
        var writers: [String: String] = [:]
        for record in log.split(separator: "\u{1e}") {
            let fields = record.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }
            let agent = fields.count > 2 ? fields[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if !agent.isEmpty { writers[fields[0]] = agent }
            else if fields[1] == "Kore host" { writers[fields[0]] = "Kore host" }
        }
        return byLine.compactMap { index, commit, time in
            writers[commit].map { Line(index: index, agent: $0, atMs: Int64(time) * 1000) }
        }
    }
}
