import Foundation
import Observation

/// What the properties panel keeps out of view: the fields the vault hides
/// from every note (`.kore.json` `properties.hiddenInNote`, shared with
/// Tauri and the iPhone, HiddenNoteFields), and the notes whose whole panel
/// the person folded (this Mac only, as the iPhone keeps its fold per page).
@MainActor @Observable
final class PropertyPanelPrefs {
    static let shared = PropertyPanelPrefs()
    private static let foldedKey = "kore.mac.properties.folded"

    /// Bumped when a vault's hidden list changes, so panels read it again.
    private var version = 0
    @ObservationIgnored private var hiddenByRoot: [String: Set<String>] = [:]
    private(set) var folded: Set<String>

    private init() {
        folded = Set(UserDefaults.standard.stringArray(forKey: Self.foldedKey) ?? [])
    }

    /// The vault's hidden keys, read from its file the first time asked.
    func hidden(in root: URL) -> Set<String> {
        _ = version
        if let known = hiddenByRoot[root.path] { return known }
        let keys = HiddenNoteFields.load(root: root)
        hiddenByRoot[root.path] = keys
        return keys
    }

    /// Reads the file again (another device or Tauri changed it).
    func reload(_ root: URL) {
        let keys = HiddenNoteFields.load(root: root)
        guard hiddenByRoot[root.path] != keys else { return }
        hiddenByRoot[root.path] = keys
        version += 1
    }

    func setHidden(_ key: String, _ hidden: Bool, in root: URL) {
        do {
            hiddenByRoot[root.path] = try HiddenNoteFields.set(key, hidden: hidden, root: root)
            version += 1
        } catch { FileActions.fail(error, doing: hidden ? "hide the field" : "show the field") }
    }

    func isFolded(_ path: String) -> Bool { folded.contains(path) }

    func toggleFold(_ path: String) {
        if folded.remove(path) == nil { folded.insert(path) }
        keepFolded()
    }

    /// A note, or a folder of them, moved: its folded panels stay folded.
    func moved(from old: String, to new: String) {
        let next = Self.folded(folded, movedFrom: old, to: new)
        guard next != folded else { return }
        folded = next
        keepFolded()
    }

    nonisolated static func folded(_ paths: Set<String>, movedFrom old: String, to new: String) -> Set<String> {
        Set(paths.map { path in
            path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
        })
    }

    private func keepFolded() {
        UserDefaults.standard.set(folded.sorted(), forKey: Self.foldedKey)
    }
}
