import Foundation

/// A note's versions from the vault's own Git history (Kore's local backup and
/// any sync repo of the person's), as the Kore app's History section reads them
/// (note-history-section.tsx, `git_note_history`). No repository, no Git on
/// this Mac, or no commits yet: an empty timeline, never an error.
struct NoteVersion: Identifiable, Hashable, Sendable {
    let commit: String
    let date: Date
    /// The reason an agent gave, in quotes, else the commit's subject.
    let summary: String
    /// The commit's author name.
    var author = ""
    /// The agent named by its `Kore-Agent` trailer, when an agent wrote it.
    var agent: String?
    var id: String { commit }
}

enum NoteGit {
    /// Git without the install prompt: `/usr/bin/git` is only a stub until the
    /// Command Line Tools are there, so ask `xcode-select` first.
    static let available: Bool = {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/git") else { return false }
        return run("/usr/bin/xcode-select", ["-p"], in: nil) != nil
    }()

    static func history(of path: String, in root: URL, limit: Int = 20) -> [NoteVersion] {
        guard available,
              let out = run("/usr/bin/git", ["log", "--follow", "-n", String(limit),
                                             "--format=%H%x1f%ct%x1f%an%x1f%(trailers:key=Kore-Agent,valueonly,separator=%x2C)%x1f%(trailers:key=Kore-Why,valueonly,separator=%x1d)%x1f%s%x1e", "--", path], in: root)
        else { return [] }
        return out.split(separator: "\u{1e}").compactMap { record in
            let parts = record.trimmingCharacters(in: .newlines).split(separator: "\u{1f}", maxSplits: 5, omittingEmptySubsequences: false)
            guard parts.count == 6, let seconds = TimeInterval(parts[1]) else { return nil }
            let agent = parts[3].split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
            let why = trailer(parts[4])
            return NoteVersion(commit: String(parts[0]), date: Date(timeIntervalSince1970: seconds),
                               summary: why.map(NoteVersions.words(why:)) ?? String(parts[5]),
                               author: String(parts[2]), agent: agent?.isEmpty == false ? agent : nil)
        }
    }

    /// The note as it was at `commit` (the path it had then, via --follow's rename).
    static func text(of path: String, at commit: String, in root: URL) -> String? {
        guard available else { return nil }
        if let text = run("/usr/bin/git", ["show", "\(commit):\(path)"], in: root) { return text }
        // Renamed since: ask Git which name the note had in that commit.
        guard let names = run("/usr/bin/git", ["log", "--follow", "--name-only", "--format=%H", "--", path], in: root) else { return nil }
        let lines = names.split(separator: "\n").map(String.init)
        guard let i = lines.firstIndex(of: commit), i + 1 < lines.count else { return nil }
        return run("/usr/bin/git", ["show", "\(commit):\(lines[i + 1])"], in: root)
    }

    /// The first of a commit's trailers read with `separator=%x1d`; nil without one.
    static func trailer(_ values: some StringProtocol) -> String? {
        let first = values.prefix { $0 != "\u{1d}" }.trimmingCharacters(in: .whitespacesAndNewlines)
        return first.isEmpty ? nil : first
    }

    /// One Git command in the vault; nil when it fails.
    static func git(_ args: [String], in root: URL) -> String? { run("/usr/bin/git", args, in: root) }

    private static func run(_ tool: String, _ args: [String], in dir: URL?) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        if let dir { process.currentDirectoryURL = dir }
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
