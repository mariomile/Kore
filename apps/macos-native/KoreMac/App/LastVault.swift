import Foundation

/// The vault a launch starts in.
enum LastVault: Equatable {
    case open(URL)
    /// The one open last time, by name: its folder is no longer there, and
    /// the first page says so instead of starting over in silence.
    case lost(String)
    case none

    /// `-KoreVaultPath` wins over the `remembered` one.
    init(arguments: [String], remembered: String?, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        if let flag = arguments.firstIndex(of: "-KoreVaultPath"), flag + 1 < arguments.count {
            self = .open(URL(fileURLWithPath: arguments[flag + 1], isDirectory: true))
        } else if let remembered {
            let root = URL(fileURLWithPath: remembered, isDirectory: true)
            self = exists(remembered) ? .open(root) : .lost(root.lastPathComponent)
        } else {
            self = .none
        }
    }
}
