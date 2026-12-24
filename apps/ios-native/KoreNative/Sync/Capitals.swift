import Foundation

/// Capitals tell two names apart in Kore Cloud and on an iPhone. A Mac's disk
/// takes them for one file, found under either name.
extension Vault {
    /// Whether a file is listed as `path`, capitals included. False when the
    /// disk finds one there that has another name.
    func lists(_ path: String) -> Bool {
        var folder = root
        for name in path.split(separator: "/") {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
                  names.contains(String(name)) else { return false }
            folder.appendPathComponent(String(name))
        }
        return true
    }

    /// The old path of a move that changed only capitals is the file itself:
    /// it takes the new name, `kept`, instead of going to the trash. False
    /// when the two are files of their own.
    func respell(_ path: String, as kept: String) throws -> Bool {
        let old = url(for: path), new = url(for: kept)
        let number = { (url: URL) in
            try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)[.systemFileNumber] as? Int
        }
        guard let file = number(old), file == number(new) else { return false }
        // A folder that changed its capitals takes them too, or its notes would be listed under the old ones.
        try writing(path, kept) {
            var folder = root
            for (was, now) in zip(path.split(separator: "/"), kept.split(separator: "/")) {
                let place = folder.appendingPathComponent(String(now))
                if was != now, !renamed(folder.appendingPathComponent(String(was)), place) { throw CocoaError(.fileWriteUnknown) }
                folder = place
            }
        }
        return true
    }
}

/// `Vault.rename` hides the system's own.
private func renamed(_ old: URL, _ new: URL) -> Bool { rename(old.path, new.path) == 0 }

/// The paths a pull leaves in place, to be found whatever their capitals.
struct StayingPaths {
    private let byName: [String: String]

    init(_ tracked: some Sequence<String>, removing: some Sequence<String>) {
        byName = Dictionary(Set(tracked).subtracting(removing).map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }

    subscript(_ path: String) -> String? { byName[path.lowercased()] }
}
