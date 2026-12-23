import Foundation

/// What the Today widget draws: today's open tasks and its latest lines.
/// The vault lives in the app's Documents, out of a widget's reach, so the
/// app leaves this copy in the App Group, as Tauri does for its own widget
/// (DailyWidgetStore), and takes the widget's ticks back from there.
struct TodayDigest: Codable, Equatable, Sendable {
    /// The vault it was read from, the same name after an update moves the app.
    var vault: String
    /// The day it was read on: a digest of yesterday is no digest of today.
    var day: String
    var tasks: [TaskItem]
    var preview: String

    static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func name(of vault: Vault) -> String { vault.root.standardizedFileURL.pathComponents.suffix(3).joined(separator: "/") }
}

/// The app alone writes the digest, the widget alone adds ticks: neither can
/// undo what the other wrote.
struct TodayDigestStore: Sendable {
    let folder: URL

    private struct Tick: Codable {
        let vault: String
        let task: TaskItem
    }

    static var shared: TodayDigestStore? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup)
            .map { TodayDigestStore(folder: $0.appendingPathComponent("Library/Application Support/Today", isDirectory: true)) }
    }

    private var file: URL { folder.appendingPathComponent("today.json") }
    private var ticks: URL { folder.appendingPathComponent("Ticks", isDirectory: true) }

    // MARK: The widget

    /// Today without the tasks ticked since; nil when the app left none today.
    func read(now: Date = .now) -> TodayDigest? {
        guard var digest = stored(), digest.day == TodayDigest.day(now) else { return nil }
        let ticked = Set(waiting().filter { $0.tick.vault == digest.vault }.map(\.tick.task.id))
        digest.tasks.removeAll { ticked.contains($0.id) }
        return digest
    }

    /// A task ticked in the widget waits here for the app to tick it in its note.
    func tick(_ id: String, now: Date = .now) throws {
        guard let digest = read(now: now), let task = digest.tasks.first(where: { $0.id == id }) else { return }
        try FileManager.default.createDirectory(at: ticks, withIntermediateDirectories: true)
        try JSONEncoder().encode(Tick(vault: digest.vault, task: task)).write(to: ticks.appendingPathComponent(UUID().uuidString), options: .atomic)
    }

    // MARK: The app

    /// Ticks what the widget ticked in `vault`, and returns the notes changed.
    /// Another vault's ticks wait until it opens, and one whose note cannot be
    /// read now for the next time; a task that is gone is left as it is.
    func applyTicks(to vault: Vault) -> [String] {
        let name = TodayDigest.name(of: vault)
        var changed: [String] = []
        for (file, tick) in waiting() where tick.vault == name {
            let note = tick.task.notePath
            do {
                _ = try vault.toggleTask(tick.task, onlyComplete: true)
                changed.append(note)
            } catch {
                let gone = isReadable(vault) && !FileManager.default.fileExists(atPath: vault.url(for: note).path)
                guard error is Vault.TaskError || gone else { continue }
            }
            try? FileManager.default.removeItem(at: file)
        }
        return changed
    }

    /// Leaves today as `vault` has it; false when the widget shows it already.
    func publish(from vault: Vault, now: Date = .now) throws -> Bool {
        guard isReadable(vault) else { return clear() }
        let path = DailyLayout.load(root: vault.root).path(for: now)
        let preview = String(NoteText.prose((try? vault.read(path)) ?? "").prefix(1_000))
        let digest = TodayDigest(vault: TodayDigest.name(of: vault), day: TodayDigest.day(now), tasks: vault.tasks(in: path).filter { !$0.waitsForApproval }, preview: preview)
        guard digest != stored() else { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(digest).write(to: file, options: .atomic)
        return true
    }

    /// No vault to show; false when there was nothing to clear.
    @discardableResult
    func clear() -> Bool { (try? FileManager.default.removeItem(at: file)) != nil }

    private func isReadable(_ vault: Vault) -> Bool { FileManager.default.isReadableFile(atPath: vault.root.path) }

    private func stored() -> TodayDigest? { decode(file) }

    private func waiting() -> [(file: URL, tick: Tick)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: ticks, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in decode(file).map { (file, $0) } }
    }

    private func decode<T: Decodable>(_ file: URL) -> T? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
}
