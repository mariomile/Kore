import Foundation

/// A note's versions from the vault's own Git history (Kore's local backup
/// and Mario's sync repo), as the Kore app's History section reads them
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
    /// Git's id of the note's text in it; nil where the commit has none.
    var blob: String?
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
              let out = run("/usr/bin/git", ["log", "--follow", "-n", String(limit), "--raw", "--diff-merges=first-parent", "--no-abbrev",
                                             "--format=%x1e%H%x1f%ct%x1f%an%x1f%(trailers:key=Kore-Agent,valueonly,separator=%x2C)%x1f%(trailers:key=Kore-Why,valueonly,separator=%x1d)%x1f%s", "--", path], in: root)
        else { return [] }
        return out.split(separator: "\u{1e}").compactMap { record in
            // The commit's line, then the file's: its modes, its ids before and after, its name.
            let lines = record.split(separator: "\n")
            let parts = (lines.first ?? "").split(separator: "\u{1f}", maxSplits: 5, omittingEmptySubsequences: false)
            guard parts.count == 6, let seconds = TimeInterval(parts[1]) else { return nil }
            let agent = parts[3].split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
            let why = trailer(parts[4]), ids = lines.dropFirst().first?.split(separator: " ") ?? []
            return NoteVersion(commit: String(parts[0]), date: Date(timeIntervalSince1970: seconds),
                               summary: why.map(NoteVersions.words(why:)) ?? String(parts[5]),
                               author: String(parts[2]), agent: agent?.isEmpty == false ? agent : nil,
                               blob: ids.count > 3 && ids[3].contains { $0 != "0" } ? String(ids[3]) : nil)
        }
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
