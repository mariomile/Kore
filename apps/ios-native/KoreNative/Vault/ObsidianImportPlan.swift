import Foundation

/// The dry run of converting an Obsidian vault to Kore's layout, as Kore's
/// `packages/core/src/obsidian-import` (`mapping.ts`, `plan.ts`,
/// `dry-run.ts`) plans it: which folder plays which role (dailies, the
/// attachment folder, the templates folder, folders left out), and the moves
/// that follow, with the ones that cannot happen. Reads, never writes.
/// Foundation only: the Vault folder is shared with other targets.
struct ObsidianImportMapping: Equatable, Sendable {
    /// A vault-relative folder (`""` is the vault root) and a moment-style file name format.
    var daily: (folder: String, format: String)?
    /// The folder whose files move into `assets/`.
    var attachments: String?
    /// The folder whose notes move into `templates/`.
    var templates: String?
    /// Folders left out of the conversion entirely.
    var exclude: [String] = []

    static func == (a: Self, b: Self) -> Bool {
        a.daily?.folder == b.daily?.folder && a.daily?.format == b.daily?.format
            && a.attachments == b.attachments && a.templates == b.templates && a.exclude == b.exclude
    }

    /// The mapping the vault's own settings imply (`importMappingFromLayout`).
    static func read(from vault: Vault) -> ObsidianImportMapping {
        let daily = DailyLayout.load(root: vault.root)
        return ObsidianImportMapping(
            daily: (daily.folder, daily.format),
            attachments: vault.attachmentFolder,
            templates: NoteTemplates.Layout.load(root: vault.root).folder)
    }

    /// Why the daily format can't be used, or nil (`dailyFormatProblem`).
    var dailyProblem: String? { daily.flatMap { DailyLayout.problem(folder: $0.folder, format: $0.format) } }
}

enum ObsidianImport {
    enum Kind: String, Sendable { case daily, attachment, template }

    struct Move: Equatable, Sendable {
        let from: String
        let to: String
        let kind: Kind
    }

    struct Conflict: Equatable, Sendable {
        enum Reason: String, Sendable { case occupied, duplicate }
        let move: Move
        let reason: Reason
    }

    struct Plan: Sendable {
        var moves: [Move] = []
        var conflicts: [Conflict] = []
        var excluded: [String] = []

        func count(_ kind: Kind) -> Int { moves.filter { $0.kind == kind }.count }
    }

    /// Everything one read of the vault holds that a plan needs: every note
    /// and attachment path, the folders holding them, and how many notes
    /// could not be read (still in iCloud).
    struct Source: Sendable {
        var notes: [String] = []
        var attachments: [String] = []
        var folders: [String] = []
        var skipped = 0
    }

    /// Reads the vault's file list. A note still in iCloud counts as skipped.
    static func readSource(of vault: Vault) -> Source {
        var source = Source()
        let rootPath = vault.root.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(at: vault.root, includingPropertiesForKeys: [.isDirectoryKey, .ubiquitousItemDownloadingStatusKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return source }
        for case let url as URL in walker {
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            switch VaultPath.classify(path) {
            case .note:
                if (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus == .notDownloaded {
                    source.skipped += 1
                } else {
                    source.notes.append(path)
                }
            case .attachment: source.attachments.append(path)
            case nil: break
            }
        }
        source.folders = folders(of: source.notes + source.attachments)
        return source
    }

    /// Every folder that holds at least one of `paths`, ancestors included, sorted (`importFolders`).
    static func folders(of paths: [String]) -> [String] {
        var folders = Set<String>()
        for path in paths {
            var folder = (path as NSString).deletingLastPathComponent
            while !folder.isEmpty, folders.insert(folder).inserted { folder = (folder as NSString).deletingLastPathComponent }
        }
        return folders.sorted()
    }

    /// A path as APFS compares it: composed and case-folded.
    static func fold(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }

    private static func underFolder(_ path: String, _ folder: String?) -> String? {
        // A role on the vault root would sweep in every file: never a real mapping.
        guard let folder, !folder.isEmpty, path.hasPrefix(folder + "/") else { return nil }
        return String(path.dropFirst(folder.count + 1))
    }

    private static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func destination(_ mapping: ObsidianImportMapping, _ daily: DailyLayout?, _ path: String) -> Move? {
        switch VaultPath.classify(path) {
        case .note:
            if let day = daily?.date(of: path) { return Move(from: path, to: "daily/\(isoDay.string(from: day)).md", kind: .daily) }
            return underFolder(path, mapping.templates).map { Move(from: path, to: "templates/\($0)", kind: .template) }
        case .attachment:
            return underFolder(path, mapping.attachments).map { Move(from: path, to: "assets/\($0)", kind: .attachment) }
        case nil:
            return nil
        }
    }

    /// The moves that turn a vault mapped as `mapping` says into Kore's layout
    /// (`planImportMoves`): dailies to `daily/YYYY-MM-DD.md`, the attachment
    /// folder into `assets/`, the templates folder into `templates/`, each
    /// keeping its path below the folder; files under an excluded folder are
    /// left out. A move whose destination (case-folded, as APFS compares) is
    /// held by a file that stays, or by an earlier move, is a conflict and its
    /// file stays where it is.
    static func plan(_ mapping: ObsidianImportMapping, paths: [String]) -> Plan {
        let daily = mapping.daily.flatMap { mapping.dailyProblem == nil ? DailyLayout.make(folder: $0.folder, format: $0.format, source: .custom) : nil }
        var candidates: [Move] = []
        var staying = Set<String>()
        var plan = Plan()
        for path in paths.sorted() {
            if mapping.exclude.contains(where: { $0.isEmpty || path.hasPrefix($0 + "/") }) {
                plan.excluded.append(path)
                continue
            }
            if let move = destination(mapping, daily, path), move.to != path { candidates.append(move) } else { staying.insert(fold(path)) }
        }
        var claimed = Set<String>()
        for move in candidates {
            let key = fold(move.to)
            if staying.contains(key) {
                plan.conflicts.append(Conflict(move: move, reason: .occupied))
            } else if claimed.contains(key) {
                plan.conflicts.append(Conflict(move: move, reason: .duplicate))
            } else {
                claimed.insert(key)
                plan.moves.append(move)
            }
        }
        return plan
    }

    /// The report's lines, one per effect (`ReportLines`).
    static func lines(_ plan: Plan, _ mapping: ObsidianImportMapping) -> [String] {
        func count(_ value: Int, _ one: String, _ many: String) -> String { "\(value.formatted()) \(value == 1 ? one : many)" }
        var lines: [String] = []
        let daily = plan.count(.daily)
        if daily > 0, let mapped = mapping.daily {
            lines.append("\(count(daily, "daily note moves", "daily notes move")) from \(mapped.folder.isEmpty ? "the vault root" : mapped.folder)/\(mapped.format) to daily/YYYY-MM-DD.")
        }
        let attachments = plan.count(.attachment)
        if attachments > 0 { lines.append("\(count(attachments, "attachment moves", "attachments move")) from \(mapping.attachments ?? "") to assets/.") }
        let templates = plan.count(.template)
        if templates > 0 { lines.append("\(count(templates, "template moves", "templates move")) from \(mapping.templates ?? "") to templates/.") }
        if !plan.excluded.isEmpty { lines.append("\(count(plan.excluded.count, "file is", "files are")) left out of the conversion.") }
        return lines
    }
}
