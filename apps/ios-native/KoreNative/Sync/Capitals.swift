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

    /// The path a file found at `path` is listed as: `path` itself, or the
    /// same with other capitals. Nil when there is none.
    func listing(of path: String) -> String? {
        guard FileManager.default.fileExists(atPath: url(for: path).path) else { return nil }
        if lists(path) { return path }
        var folder = root, listed: [String] = []
        for name in path.split(separator: "/").map(String.init) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
                  let found = names.first(where: { $0 == name }) ?? names.first(where: { $0.lowercased() == name.lowercased() }) else { return nil }
            listed.append(found)
            folder.appendPathComponent(found)
        }
        return listed.joined(separator: "/")
    }

    /// The ones of `paths` that have a file, listed under that very name.
    func listed(among paths: Set<String>) -> [String] { paths.filter { listing(of: $0) == $0 } }

    /// The old path of a move that changed only capitals is the file itself:
    /// it takes the new name, `kept`, instead of going to the trash. False
    /// when the two are files of their own.
    func respell(_ path: String, as kept: String) throws -> Bool {
        guard isOneFile(path, kept) else { return false }
        // A folder that changed its capitals takes them too, or its notes would be listed under the old ones.
        try writing(path, kept) {
            var folder = root
            for (was, now) in zip(path.split(separator: "/"), kept.split(separator: "/")) {
                let place = folder.appendingPathComponent(String(now))
                if was != now, !renameOnDisk(folder.appendingPathComponent(String(was)), place) { throw CocoaError(.fileWriteUnknown) }
                folder = place
            }
        }
        return true
    }

    /// Files renamed here in their capitals alone, old path → new: `born` are
    /// new to Kore Cloud, `tracked` it holds. Not two notes Kore Cloud tells
    /// apart and this disk doesn't: those are both tracked, and both stay.
    func renamedInCapitals(_ born: [String], tracked: some Sequence<String>) -> [String: String] {
        guard !born.isEmpty else { return [:] }
        let known = PathsByName(tracked)
        return born.reduce(into: [:]) { renamed, new in
            guard let old = known[new], isOneFile(old, new), lists(new), !lists(old) else { return }
            renamed[old] = new
        }
    }

    private func isOneFile(_ path: String, _ other: String) -> Bool {
        let number = { (path: String) in
            try? FileManager.default.attributesOfItem(atPath: self.url(for: path).resolvingSymlinksInPath().path)[.systemFileNumber] as? Int
        }
        return number(path).map { $0 == number(other) } ?? false
    }
}

/// The system's own rename, which also changes capitals alone.
func renameOnDisk(_ old: URL, _ new: URL) -> Bool {
    #if os(Linux)
    // Linux leaves the old name when both are one file: a step in between.
    let between = new.path + ".renaming"
    return rename(old.path, between) == 0 && rename(between, new.path) == 0
    #else
    return rename(old.path, new.path) == 0
    #endif
}

/// Paths to be found whatever their capitals.
struct PathsByName {
    private let byName: [String: String]

    init(_ paths: some Sequence<String>) {
        byName = Dictionary(paths.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }

    subscript(_ path: String) -> String? { byName[path.lowercased()] }
}
