import AppKit
import SwiftUI

/// Settings > Vault > Convert to Kore layout (Tauri's obsidian-import-section
/// and obsidian-import-mapping): a preview of what turning an Obsidian vault
/// into Kore's layout changes (dailies into `daily/`, attachments into
/// `assets/`, templates into `templates/`), the folder roles to check, then the
/// conversion itself, which writes a new copy in a folder you pick and leaves
/// this vault as it is. Shown only for vaults with Obsidian settings.
struct ConvertSettings: View {
    let store: VaultStore
    @Environment(MacSession.self) private var session
    @State private var source: ObsidianImport.Source?
    @State private var compat: VaultCompatReport?
    @State private var mapping = ObsidianImportMapping()
    @State private var running = false
    @State private var converting = false
    @State private var done: URL?
    @State private var failure: String?
    @State private var keepHistory = false
    /// Whether the vault has Git history a copy could continue, read with the preview.
    @State private var hasHistory = false

    private static let none = "\u{0}none"

    private var plan: ObsidianImport.Plan? {
        source.map { ObsidianImport.plan(mapping, paths: $0.notes + $0.attachments) }
    }

    var body: some View {
        SettingsSection("Convert to Kore layout") {
            LabeledRow(source == nil ? "Preview" : "Read again", summary) {
                HStack(spacing: MacTokens.space2) {
                    if running { ProgressView().controlSize(.small) }
                    SettingsButton(title: source == nil ? "Preview" : "Read again", icon: "Refresh", disabled: running || converting) { run() }
                }
            }
            if let source, let plan {
                mappingRows(source)
                report(plan)
                if hasHistory {
                    SettingsSwitch("Continue the vault’s Git history", "The copy carries this vault’s Git history and commits the conversion on top, so its backup keeps pushing to the same repository.", isOn: $keepHistory)
                }
                LabeledRow("Convert to a copy", keepHistory && hasHistory
                           ? "Writes the converted vault into a new folder, links pointed at the moved notes. This vault is only read; the copy continues its Git history."
                           : "Writes the converted vault into a new folder, links pointed at the moved notes. This vault is only read; its Git history isn’t copied.") {
                    HStack(spacing: MacTokens.space2) {
                        if converting { ProgressView().controlSize(.small) }
                        SettingsButton(title: "Convert…", kind: .primary, disabled: converting || mapping.dailyProblem != nil) { convert(plan) }
                    }
                }
            }
        }
        .alert("Converted", isPresented: Binding(get: { done != nil }, set: { if !$0 { done = nil } })) {
            Button("Open the copy") { if let done { session.open(done) }; done = nil }
            Button("Show in Finder") { if let done { NSWorkspace.shared.activateFileViewerSelecting([done]) }; done = nil }
            Button("Close", role: .cancel) { done = nil }
        } message: {
            Text("The copy in “\(done?.lastPathComponent ?? "")” follows Kore’s layout.")
        }
        .alert("Couldn’t convert", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }


    private var summary: String {
        if running { return "Reading every note in the vault…" }
        guard let source else { return "See what converting this vault to Kore’s layout would change. The preview reads every note and writes nothing." }
        let notes = source.notes.count - (plan?.excluded.filter { VaultPath.isNote($0) }.count ?? 0)
        return "Preview of \(notes.formatted()) \(notes == 1 ? "note" : "notes"). Check which folder plays which role; the preview follows your changes."
    }

    // MARK: Mapping

    private func folderOptions(_ source: ObsidianImport.Source, current: String?, none: String) -> [(String, String)] {
        // The vault's settings can name a folder that holds no file yet; keep it pickable.
        let folders = current.map { source.folders.contains($0) ? source.folders : [$0] + source.folders } ?? source.folders
        return [(Self.none, none)] + folders.map { ($0, $0.isEmpty ? "Vault root" : $0) }
    }

    private func folder(_ get: @escaping () -> String?, _ set: @escaping (String?) -> Void) -> Binding<String> {
        Binding(get: { get() ?? Self.none }, set: { set($0 == Self.none ? nil : $0) })
    }

    @ViewBuilder private func mappingRows(_ source: ObsidianImport.Source) -> some View {
        LabeledRow("Daily notes", "Moved to daily/YYYY-MM-DD.md.") {
            SettingsMenu(selection: folder({ mapping.daily?.folder }, { f in mapping.daily = f.map { ($0, mapping.daily?.format ?? DailyLayout.standardFormat) } }),
                         options: folderOptions(source, current: mapping.daily?.folder, none: "No daily notes"))
        }
        if let daily = mapping.daily {
            LabeledRow("File name format", mapping.dailyProblem) {
                TextField("", text: Binding(get: { daily.format }, set: { mapping.daily = (daily.folder, $0) }), prompt: Text(DailyLayout.standardFormat))
                    .textFieldStyle(.plain)
                    .font(.system(size: MacTokens.textSm, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 176)
            }
        }
        LabeledRow("Attachments", "Moved into assets/.") {
            SettingsMenu(selection: folder({ mapping.attachments }, { mapping.attachments = $0 }), options: folderOptions(source, current: mapping.attachments, none: "Leave in place"))
        }
        LabeledRow("Templates", "Moved into templates/.") {
            SettingsMenu(selection: folder({ mapping.templates }, { mapping.templates = $0 }), options: folderOptions(source, current: mapping.templates, none: "Leave in place"))
        }
        ForEach(mapping.exclude, id: \.self) { excluded in
            LabeledRow(excluded, "Left out, not copied.") {
                SettingsButton(title: "Include") { mapping.exclude.removeAll { $0 == excluded } }
            }
        }
        LabeledRow("Leave out", "A folder the copy doesn’t take.") {
            SettingsMenu(selection: Binding(get: { Self.none }, set: { f in if f != Self.none { mapping.exclude = (mapping.exclude + [f]).sorted() } }),
                         options: [(Self.none, "Add a folder…")] + source.folders.filter { !mapping.exclude.contains($0) && !$0.isEmpty }.map { ($0, $0) })
        }
    }

    // MARK: Report

    @ViewBuilder private func report(_ plan: ObsidianImport.Plan) -> some View {
        let lines = ObsidianImport.lines(plan, mapping)
        let affected = affectedNotes(excluding: Set(plan.excluded))
        let extra = affected > 0 ? ["\(affected.formatted()) \(affected == 1 ? "note keeps" : "notes keep") plugin syntax Kore doesn’t render, as written."] : []
        SettingsNote((lines + extra).isEmpty ? "Nothing to convert: this vault already follows Kore’s layout." : (lines + extra).joined(separator: "\n"))
        if !plan.conflicts.isEmpty {
            SettingsNote("\(plan.conflicts.count.formatted()) \(plan.conflicts.count == 1 ? "file stays" : "files stay") in place, the destination is taken: "
                + plan.conflicts.prefix(5).map { "\($0.move.from) → \($0.move.to)" }.joined(separator: ", ")
                + (plan.conflicts.count > 5 ? "…" : ""))
        }
    }

    private func affectedNotes(excluding excluded: Set<String>) -> Int {
        guard let compat else { return 0 }
        return Set(compat.groups.flatMap(\.notes).map(\.path)).subtracting(excluded).count
    }

    // MARK: Work

    private func run() {
        guard !running else { return }
        running = true
        let vault = store.vault
        Task {
            let read = await Task.detached(priority: .userInitiated) { () -> (ObsidianImport.Source, VaultCompatReport) in
                let source = ObsidianImport.readSource(of: vault)
                return (source, vault.compatReport(of: source.notes))
            }.value
            source = read.0
            compat = read.1
            mapping = ObsidianImportMapping.read(from: vault)
            hasHistory = ConvertCopy.hasOwnHistory(vault.root)
            running = false
        }
    }

    private func convert(_ plan: ObsidianImport.Plan) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Convert Here"
        panel.message = "Pick an empty folder for the converted copy."
        guard panel.runModal() == .OK, let target = panel.url else { return }
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(atPath: target.path(percentEncoded: false)), items.contains(where: { !$0.hasPrefix(".") }) {
            failure = "“\(target.lastPathComponent)” isn’t empty. Pick an empty folder."
            return
        }
        converting = true
        let root = store.vault.root
        let mapping = mapping
        let history = keepHistory && hasHistory
        Task {
            let error = await Task.detached(priority: .userInitiated) { () -> String? in
                ConvertCopy.run(from: root, to: target, plan: plan, mapping: mapping, keepHistory: history)
            }.value
            converting = false
            if let error { failure = error } else { done = target }
        }
    }
}

/// Copies a vault file by file, each to its planned place, with every
/// note's links and every base's folders pointed at where their targets went
/// (Kore's convert.ts).
enum ConvertCopy {
    /// Folders a copy never takes: Kore's own index and the trash. `.git`
    /// joins them unless the copy continues the vault's history.
    static let skipped: Set<String> = [".kore", ".trash"]

    /// The commit a history-keeping conversion adds (`CONVERSION_COMMIT_MESSAGE`).
    static let commitMessage = "Convert to Kore layout"

    /// A `.git` folder of the vault's own. A worktree's or submodule's `.git`
    /// is a file naming another repository: a copy can't continue it without
    /// committing into the vault's repository, so it isn't offered.
    static func hasOwnHistory(_ root: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.appending(path: ".git").path(percentEncoded: false), isDirectory: &folder) && folder.boolValue
    }

    static func run(from root: URL, to target: URL, plan: ObsidianImport.Plan, mapping: ObsidianImportMapping, keepHistory: Bool) -> String? {
        let exclude = mapping.exclude
        let fm = FileManager.default
        let moves = Dictionary(plan.moves.map { ($0.from, $0.to) }, uniquingKeysWith: { first, _ in first })
        let links = ObsidianImportLinks(plan)
        let keepHistory = keepHistory && hasOwnHistory(root)
        let skip = keepHistory ? skipped : skipped.union([".git"])
        let base = root.standardizedFileURL.path(percentEncoded: false)
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return "The vault couldn’t be read." }
        for case let url as URL in walker {
            var path = String(url.standardizedFileURL.path(percentEncoded: false).dropFirst(base.count))
            if path.hasPrefix("/") { path.removeFirst() }
            let first = path.split(separator: "/").first.map(String.init) ?? path
            if skip.contains(first) { walker.skipDescendants(); continue }
            if exclude.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { walker.skipDescendants(); continue }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            // Finder writes its own into the chosen folder: two would collide.
            if url.lastPathComponent == ".DS_Store" { continue }
            let destination = target.appending(path: moves[path] ?? path)
            do {
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if first != ".git", VaultPath.isNote(path), !links.isEmpty, let text = try? String(contentsOf: url, encoding: .utf8) {
                    try Data(links.rewrite(text, note: path).text.utf8).write(to: destination)
                } else if first != ".git", url.pathExtension.lowercased() == "base", let text = try? String(contentsOf: url, encoding: .utf8) {
                    try Data(ObsidianBaseRewrite.rewrite(text, mapping: mapping, moves: moves).utf8).write(to: destination)
                } else {
                    try fm.copyItem(at: url, to: destination)
                }
            } catch {
                return "\(path) couldn’t be copied: \(error.localizedDescription)"
            }
        }
        for (path, contents) in ObsidianSettingsRewrite.files(in: target, mapping: mapping) {
            do { try contents.write(to: target.appending(path: path), options: .atomic) } catch { return "\(path) couldn’t be written: \(error.localizedDescription)" }
        }
        guard keepHistory, fm.fileExists(atPath: target.appending(path: ".git").path(percentEncoded: false)) else { return nil }
        // One commit of renames on the carried history, so a vault backed up
        // to a remote keeps pushing to it instead of a second, unrelated history.
        guard GitBackup.git(["add", "-A"], in: target, timeout: 120)?.code == 0 else { return "The converted copy couldn’t be staged in Git." }
        let commit = GitBackup.git(GitBackup.identity(in: target) + ["commit", "--quiet", "--no-verify", "-m", commitMessage], in: target, timeout: 120)
        if commit?.code == 0 || commit?.out.contains("nothing to commit") == true { return nil }
        return "The conversion couldn’t be committed in Git: \(commit?.err.trimmingCharacters(in: .whitespacesAndNewlines) ?? "git didn’t answer")."
    }
}
