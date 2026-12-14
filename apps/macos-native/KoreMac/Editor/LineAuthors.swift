import AppKit

/// Who wrote each line (Tauri's line-author-shading, Plan 33 A3), from the
/// vault's Git history: `git blame` over the text as shown, then each
/// commit's `Kore-Agent` trailer. An agent's lines get a light wash in that
/// agent's own hue: for a day after the run (agent ink), or always with
/// Settings > Writing > Show who wrote each line. The owner's lines stay plain.
enum LineAuthors {
    static let showAllKey = "kore.mac.lineAuthors"
    static var showAll: Bool { UserDefaults.standard.bool(forKey: showAllKey) }
    /// How long a run stays inked (AGENT_INK_WINDOW_MS).
    static let window: TimeInterval = 24 * 60 * 60

    struct Line: Sendable {
        let index: Int
        let agent: String
        let host: Bool
    }

    /// The lines of `content` an agent (or the Kore host) last wrote; empty
    /// without Git, a repository, or any such line.
    static func lines(of path: String, content: String, root: URL, showAll: Bool, now: Date = .now) -> [Line] {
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
        let since = now.timeIntervalSince1970 - window
        let wanted = Set(byLine.filter { $0.1 != String(repeating: "0", count: 40) && (showAll || $0.2 >= since) }.map(\.1))
        guard !wanted.isEmpty,
              let log = NoteGit.git(["log", "--no-walk", "--format=%H%x1f%an%x1f%(trailers:key=Kore-Agent,valueonly,separator=%x2C)%x1e"] + Array(wanted), in: root)
        else { return [] }
        var writers: [String: (String, Bool)] = [:]
        for record in log.split(separator: "\u{1e}") {
            let fields = record.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }
            let agent = fields.count > 2 ? fields[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if !agent.isEmpty { writers[fields[0]] = (agent, false) }
            else if fields[1] == "Kore host", showAll { writers[fields[0]] = ("Kore host", true) }
        }
        return byLine.compactMap { index, commit, _ in
            writers[commit].map { Line(index: index, agent: $0.0, host: $0.1) }
        }
    }

    /// A hue per agent name, stable across sessions (agentHue).
    static func hue(_ name: String) -> CGFloat {
        var hash: UInt32 = 0
        for unit in name.lowercased().utf16 { hash = hash &* 31 &+ UInt32(unit) }
        return CGFloat(hash % 360) / 360
    }

    /// The wash under an agent's lines: its hue at 65 % saturation, 8 % strong.
    static func wash(_ line: Line) -> NSColor {
        let base = line.host ? MacTokens.ns(.textMuted) : NSColor(hue: hue(line.agent), saturation: 0.65, brightness: 0.82, alpha: 1)
        return base.withAlphaComponent(0.1)
    }
}
