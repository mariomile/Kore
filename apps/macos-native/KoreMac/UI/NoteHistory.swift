import AppKit
import SwiftUI

/// A note's versions from the vault's own Git history (Kore's local backup
/// and Mario's sync repo), as the Kore app's History section reads them
/// (note-history-section.tsx, `git_note_history`). No repository, no Git on
/// this Mac, or no commits yet: an empty timeline, never an error.
struct NoteVersion: Identifiable, Hashable, Sendable {
    let commit: String
    let date: Date
    let summary: String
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
              let out = run("/usr/bin/git", ["log", "--follow", "-n", String(limit), "--format=%H%x09%ct%x09%s", "--", path], in: root)
        else { return [] }
        return out.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let seconds = TimeInterval(parts[1]) else { return nil }
            return NoteVersion(commit: String(parts[0]), date: Date(timeIntervalSince1970: seconds), summary: String(parts[2]))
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

/// "History" in the rail: with Kore Cloud on, its Versions (every device,
/// every agent); otherwise the vault's Git history.
struct NoteHistorySection: View {
    let path: String
    @Environment(MacSession.self) private var session

    var body: some View {
        if session.cloud?.connected == true || VersionsDemo.on {
            CloudVersionsSection(path: path)
        } else {
            GitHistorySection(path: path)
        }
    }
}

/// The note's Git history: the five newest versions; a click opens the
/// versions window on that one.
private struct GitHistorySection: View {
    let path: String
    @Environment(VaultStore.self) private var store
    @State private var versions: [NoteVersion] = []
    @State private var opened: NoteVersion?
    @State private var showsAll = false

    var body: some View {
        RailSection(title: "History") {
            if versions.isEmpty {
                Text("No versions yet. They appear once Kore syncs your edits.")
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                    .padding(.vertical, 3)
            } else {
                ForEach(versions.prefix(5)) { version in
                    RailRow(title: RelativeDay.recency(version.date).capitalizedFirst, trailing: version.summary) { opened = version }
                }
                if versions.count > 5 {
                    RailRow(title: versions.count >= 20 ? "All versions…" : "All \(versions.count) versions…") { opened = versions.first }
                }
            }
        }
        .task(id: "\(path)#\(store.revision)") {
            let root = store.vault.root
            let path = path
            versions = await Task.detached(priority: .utility) { NoteGit.history(of: path, in: root) }.value
        }
        .koreDialog(item: $opened) { version in
            NoteHistorySheet(path: path, versions: versions, picked: version)
        }
    }
}

/// The versions window (note-history-dialog.tsx): the timeline on the left,
/// the picked version on the right, Restore at the foot.
private struct NoteHistorySheet: View {
    let path: String
    let versions: [NoteVersion]
    @State var picked: NoteVersion
    @Environment(VaultStore.self) private var store
    @Environment(\.koreDismiss) private var dismiss
    @State private var text: String?

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(versions) { version in
                        Button { picked = version } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(version.date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                    .font(MacTokens.font(MacTokens.textXs, .medium))
                                    .foregroundStyle(MacTokens.text)
                                Text(version.summary)
                                    .font(MacTokens.font(MacTokens.text2xs))
                                    .foregroundStyle(MacTokens.textMuted)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, MacTokens.space2)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                                .fill(version == picked ? MacTokens.surfaceActive : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.korePlain)
                    }
                }
                .padding(MacTokens.space2)
            }
            .frame(width: 220)
            .background(MacTokens.surfaceApp)
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    Text(text ?? "")
                        .font(MacTokens.font(MacTokens.textSm))
                        .foregroundStyle(MacTokens.text)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(MacTokens.space6)
                }
                HStack {
                    Spacer()
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Restore this version") { restore() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(text == nil)
                }
                .padding(MacTokens.space4)
            }
            .background(MacTokens.surface)
        }
        .frame(width: 760, height: 520)
        .task(id: picked.commit) {
            let root = store.vault.root, path = path, commit = picked.commit
            text = await Task.detached(priority: .userInitiated) { NoteGit.text(of: path, at: commit, in: root) }.value
        }
    }

    /// Writes that version back over the note; the current one stays in Git.
    private func restore() {
        guard let text else { return }
        try? text.write(to: store.vault.url(for: path), atomically: true, encoding: .utf8)
        store.noteChangedOnDisk(path)
        dismiss()
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
