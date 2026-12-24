import Foundation
import Observation

/// The notes whose whole properties panel the person folded, on this Mac
/// only, as the iPhone keeps its fold per page.
@MainActor @Observable
final class PropertyPanelPrefs {
    static let shared = PropertyPanelPrefs()
    private static let foldedKey = "kore.mac.properties.folded"

    private(set) var folded: Set<String>

    private init() {
        folded = Set(UserDefaults.standard.stringArray(forKey: Self.foldedKey) ?? [])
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
        Set(paths.map { VaultPath.moved($0, from: old, to: new) })
    }

    private func keepFolded() {
        UserDefaults.standard.set(folded.sorted(), forKey: Self.foldedKey)
    }
}
