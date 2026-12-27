import Foundation

/// Where new files go, as Kore's `vault-layout.ts` decides it: Kore's own
/// layout keeps attachments in `assets/` and new notes as `notes/<slug>.md`;
/// an Obsidian vault (`.obsidian/app.json`) names notes after their title and
/// may name its own attachment and new-note folders. On a vault that came
/// through Kore Cloud the Mac's answer decides (`CloudLayout`).
extension Vault {
    private var obsidianApp: [String: Any]? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(".obsidian/app.json")) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// `assets`, or the Obsidian `attachmentFolderPath` when it names a fixed
    /// folder ("next to the note" and the vault root keep `assets`).
    var attachmentFolder: String {
        if let cloud = CloudLayout.load(root: root) {
            let folder = cloud.attachmentFolder.flatMap(DailyLayout.normalize) ?? ""
            return folder.isEmpty ? "assets" : folder
        }
        let setting = ((obsidianApp?["attachmentFolderPath"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        guard !setting.isEmpty, setting != ".", !setting.hasPrefix("./") else { return "assets" }
        let folder = setting.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return folder.isEmpty || folder.contains("..") ? "assets" : folder
    }

    /// Stores pasted or picked bytes as `<attachments>/pasted-<ms>.<ext>`
    /// (`-2`, `-3`… when taken, as Kore's Rust side). Returns the vault path.
    func saveAsset(_ data: Data, extension ext: String) throws -> String {
        let folder = attachmentFolder
        let dir = url(for: folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stem = "pasted-\(Int(Date().timeIntervalSince1970 * 1000))"
        var file = "\(stem).\(ext)", n = 2
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(file).path) {
            file = "\(stem)-\(n).\(ext)"
            n += 1
        }
        try data.write(to: dir.appendingPathComponent(file), options: .atomic)
        Vault.wrote(dir.appendingPathComponent(file))
        return folder + "/" + file
    }

    /// Stores a file under its own name in the attachment folder, once: the
    /// same bytes keep the file there is, others get `-2`. Returns the path.
    func keepAsset(_ data: Data, named name: String) throws -> String {
        let folder = attachmentFolder
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var path = folder + "/" + name, n = 2
        // An evicted file is taken too: its bytes are in iCloud, not here.
        while Vault.present(url(for: path)) {
            if (try? Data(contentsOf: url(for: path))) == data { return path }
            path = "\(folder)/\(stem)-\(n).\(ext)"
            n += 1
        }
        try FileManager.default.createDirectory(at: url(for: folder), withIntermediateDirectories: true)
        try data.write(to: url(for: path), options: .atomic)
        Vault.wrote(url(for: path))
        return path
    }

    /// Where this vault keeps new notes: `notes`, or the Obsidian
    /// `newFileLocation` ("" is the vault's top).
    var newNoteFolder: String {
        if let cloud = CloudLayout.load(root: root) { return DailyLayout.normalize(cloud.newNoteFolder) ?? "notes" }
        return switch obsidianApp?["newFileLocation"] as? String {
        case "root": ""
        case "folder": ((obsidianApp?["newFileFolderPath"] as? String) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        default: "notes"
        }
    }

    /// Writes a new note with `text` as it is, in `folder`: named by the
    /// title's slug (or by the title in an Obsidian vault), `-2` / ` 2` when
    /// taken. Returns its vault path.
    func createNote(titled title: String, in folder: String, text: String) throws -> String {
        let slugged = !NoteNaming.namesFilesByTitle(root: root)
        let stem = slugged ? Self.slug(title) : Self.titleStem(title)
        let dir = folder.isEmpty ? "" : folder + "/"
        var path = dir + stem + ".md", n = 2
        try FileManager.default.createDirectory(at: url(for: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        while true {
            do {
                // Never over a note that landed there meanwhile (sync, another
                // share), nor over one iCloud evicted.
                if Vault.present(url(for: path)) { throw CocoaError(.fileWriteFileExists) }
                try Data(text.utf8).write(to: url(for: path), options: .withoutOverwriting)
                Vault.wrote(url(for: path))
                return path
            } catch CocoaError.fileWriteFileExists {
                path = dir + (slugged ? "\(stem)-\(n)" : "\(stem) \(n)") + ".md"
                n += 1
            }
        }
    }

    /// The note an unresolved `[[title]]` creates, as Kore's
    /// `resolveOrCreateNoteWithTitle`: `# title` in the new-note folder.
    func createLinkedNote(titled title: String) throws -> String {
        try createNote(titled: title, in: newNoteFolder, text: "# \(title.trimmingCharacters(in: .whitespaces))\n")
    }

    /// Kore's `slugForTitle`: lower case, letters, digits and dashes.
    static func slug(_ title: String) -> String {
        let folded = title.precomposedStringWithCanonicalMapping.lowercased()
        let kept = folded.replacingOccurrences(of: #"[^\p{L}\p{N}\s_-]+"#, with: "", options: .regularExpression)
        let dashed = kept.replacingOccurrences(of: #"[\s_-]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let capped = String(dashed.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if capped.isEmpty { return "untitled" }
        return reserved.contains(capped) ? capped + "-note" : capped
    }

    /// The most letters a file takes from its note's title.
    static let longestStem = 100

    /// Kore's `titleFileStem`: the title without what a file name or a wiki
    /// link cannot carry.
    static func titleStem(_ title: String) -> String {
        let cleaned = title.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"[*"\\/<>:|?#^\[\]\p{Cc}]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^\.+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let capped = String(cleaned.prefix(longestStem)).trimmingCharacters(in: .whitespaces)
        if capped.isEmpty { return "Untitled" }
        return reserved.contains(capped.lowercased()) ? capped + " note" : capped
    }

    private static let reserved = Set(["con", "prn", "aux", "nul"] + (1...9).flatMap { ["com\($0)", "lpt\($0)"] })

    /// The image file a `![[name]]` or `![](path)` embed shows, as Kore's
    /// `resolveAttachmentSource`: a vault path as written, else the file of
    /// that name in the attachment folder, `assets` or `attachments`, else
    /// anywhere in the vault. Nil for a web address or a missing file.
    /// On this device, or in iCloud only: an evicted file is a hidden
    /// `.name.icloud` placeholder beside where it belongs, and its real URL is
    /// what starts the download.
    static func present(_ url: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: url.path) || fm.fileExists(atPath: evicted(url).path)
    }

    /// Where iCloud keeps an evicted file's placeholder.
    static func evicted(_ url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
    }

    /// The file an embed in a note of `folder` names: the one beside the
    /// note, else as `attachmentURL(_:)` finds it.
    func attachmentURL(_ source: String, beside folder: String) -> URL? {
        let decoded = source.removingPercentEncoding ?? source
        if !folder.isEmpty, !decoded.hasPrefix("/"), !decoded.contains(".."), !ImageEmbed.isWeb(source) {
            let beside = url(for: folder + "/" + decoded)
            if FileManager.default.fileExists(atPath: beside.path) { return beside }
        }
        return attachmentURL(source)
    }

    func attachmentURL(_ source: String) -> URL? {
        var src = source.removingPercentEncoding ?? source
        if src.range(of: #"^[a-z][a-z0-9+.-]*:"#, options: [.regularExpression, .caseInsensitive]) != nil { return nil }
        if let outside {
            let beside = outside.appendingPathComponent(src).standardizedFileURL
            return !src.isEmpty && Self.present(beside) ? beside : nil
        }
        if src.hasPrefix("./") { src.removeFirst(2) }
        if src.hasPrefix("/") { src.removeFirst() }
        guard !src.isEmpty, !src.contains("..") else { return nil }
        if Self.present(url(for: src)) { return url(for: src) }
        let name = (src as NSString).lastPathComponent
        for folder in [attachmentFolder, "assets", "attachments"] where Self.present(url(for: folder + "/" + name)) {
            return url(for: folder + "/" + name)
        }
        return AttachmentNames.shared.find(name, in: root)
    }
}

/// Every non-note file in a vault by lower-cased name, built once in the
/// background on the first embed the usual folders do not hold.
final class AttachmentNames: @unchecked Sendable {
    static let shared = AttachmentNames()
    private let lock = NSLock()
    private var byName: [String: URL] = [:]
    private var builtFor: URL?
    private var building = false
    /// Files arrived while the names were being read: read them again.
    private var again = false
    private var waiting: [@MainActor () -> Void] = []
    /// Posted on the main thread once a build finishes, so embeds that
    /// missed can look again.
    static let built = Notification.Name("koreAttachmentNamesBuilt")

    func find(_ name: String, in root: URL) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        if builtFor == root { return byName[name.lowercased()] }
        startBuild(root)
        return nil
    }

    /// Runs `body` once the names in `root` are read, at once when they are:
    /// only then does a miss from `find` mean there is no such file.
    @MainActor func whenRead(_ root: URL, _ body: @escaping @MainActor () -> Void) {
        lock.lock()
        let ready = builtFor == root
        if !ready {
            waiting.append(body)
            startBuild(root)
        }
        lock.unlock()
        if ready { body() }
    }

    /// With `lock` held.
    private func startBuild(_ root: URL) {
        guard !building else { return }
        building = true
        DispatchQueue.global(qos: .utility).async { self.build(root) }
    }

    /// Files arrived or left: the names are read again when next asked for.
    func forget() {
        lock.lock()
        defer { lock.unlock() }
        builtFor = nil
        again = building
    }

    private func build(_ root: URL) {
        var found: [String: URL] = [:]
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension.lowercased() != "md", !url.hasDirectoryPath else { continue }
            let key = url.lastPathComponent.lowercased()
            if found[key] == nil { found[key] = url }
        }
        lock.lock()
        if again {
            again = false
            lock.unlock()
            return build(root)
        }
        byName = found
        builtFor = root
        building = false
        let ready = waiting
        waiting = []
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.built, object: nil)
            MainActor.assumeIsolated { ready.forEach { $0() } }
        }
    }
}
