import Foundation
#if os(iOS)
import WidgetKit
#endif

/// What the Today widget draws: today's open tasks and its latest lines.
/// The vault lives in the app's Documents, out of a widget's reach, so the
/// app leaves this copy in the App Group, as Tauri does for its own widget
/// (DailyWidgetStore), and takes the widget's ticks back from there.
struct TodayDigest: Codable, Equatable, Sendable {
    /// The day it was read on: a digest of yesterday is no digest of today.
    var day: String
    var tasks: [TaskItem] = []
    var preview = ""

    static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

struct TodayDigestStore: Sendable {
    let folder: URL

    static var shared: TodayDigestStore? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup)
            .map { TodayDigestStore(folder: $0.appendingPathComponent("Library/Application Support/Today", isDirectory: true)) }
    }

    private var file: URL { folder.appendingPathComponent("today.json") }
    private var ticks: URL { folder.appendingPathComponent("Ticks", isDirectory: true) }

    /// Today's digest; empty when the app has not left one today.
    func read(now: Date = .now) -> TodayDigest {
        let day = TodayDigest.day(now)
        guard let digest = stored(), digest.day == day else { return TodayDigest(day: day) }
        return digest
    }

    private func stored() -> TodayDigest? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(TodayDigest.self, from: $0) } }

    /// The widget ticked a task: it leaves the digest, and waits here for the
    /// app to tick it in its note.
    func tick(_ id: String, now: Date = .now) throws {
        var digest = read(now: now)
        guard let task = digest.tasks.first(where: { $0.id == id }) else { return }
        try FileManager.default.createDirectory(at: ticks, withIntermediateDirectories: true)
        try JSONEncoder().encode(task).write(to: ticks.appendingPathComponent(UUID().uuidString), options: .atomic)
        digest.tasks.removeAll { $0.id == id }
        try JSONEncoder().encode(digest).write(to: file, options: .atomic)
    }

    /// Ticks what the widget ticked in `vault`, and returns the notes changed.
    /// A vault that cannot be read now keeps its ticks for the next time; a
    /// task that is gone, or no longer one of a kind, is left as it is.
    func applyTicks(to vault: Vault) -> [String] {
        let waiting = (try? FileManager.default.contentsOfDirectory(at: ticks, includingPropertiesForKeys: nil)) ?? []
        guard !waiting.isEmpty, FileManager.default.isReadableFile(atPath: vault.root.path) else { return [] }
        var changed: [String] = []
        for tick in waiting {
            guard let task = (try? Data(contentsOf: tick)).flatMap({ try? JSONDecoder().decode(TaskItem.self, from: $0) }) else { continue }
            if (try? vault.toggleTask(task, onlyComplete: true)) != nil { changed.append(task.notePath) }
            try? FileManager.default.removeItem(at: tick)
        }
        return changed
    }

    /// Leaves today as `vault` has it; false when the widget shows it already.
    func publish(from vault: Vault, now: Date = .now) throws -> Bool {
        guard FileManager.default.isReadableFile(atPath: vault.root.path) else { return false }
        let path = DailyLayout.load(root: vault.root).path(for: now)
        let preview = String(NoteText.prose((try? vault.read(path)) ?? "").prefix(1_000))
        let digest = TodayDigest(day: TodayDigest.day(now), tasks: vault.tasks(in: path), preview: preview)
        guard digest != stored() else { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(digest).write(to: file, options: .atomic)
        return true
    }

    /// No vault is open: the widget has nothing to show.
    func clear() { try? FileManager.default.removeItem(at: folder) }
}

/// Keeps the Today widget in step with the vault, off the main thread and one
/// at a time: its ticks go in their notes first, or they would come back.
enum TodayWidget {
    #if os(iOS)
    private static let queue = DispatchQueue(label: "app.kore.today-widget", qos: .utility)
    #endif

    static func refresh(_ vault: Vault) {
        #if os(iOS)
        queue.async {
            guard let store = TodayDigestStore.shared else { return }
            for path in store.applyTicks(to: vault) { VaultChangeSignal.post(path) }
            do {
                if try store.publish(from: vault) { WidgetCenter.shared.reloadTimelines(ofKind: TodayWidgetKind.name) }
            } catch {
                print("[kore-native] today_widget_error \(error.localizedDescription)")
            }
        }
        #endif
    }

    static func clear() {
        #if os(iOS)
        queue.async {
            TodayDigestStore.shared?.clear()
            WidgetCenter.shared.reloadTimelines(ofKind: TodayWidgetKind.name)
        }
        #endif
    }
}
