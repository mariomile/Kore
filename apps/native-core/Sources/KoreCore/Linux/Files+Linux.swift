import Foundation

// iCloud and App Groups are never there on Linux: these answer as they do on a
// device without them.

struct URLUbiquitousItemDownloadingStatus: Equatable {
    static let current = Self(), downloaded = Self(), notDownloaded = Self()
}

extension URLResourceKey {
    static let ubiquitousItemDownloadingStatusKey = URLResourceKey(rawValue: "NSURLUbiquitousItemDownloadingStatusKey")
}

extension URLResourceValues {
    var ubiquitousItemDownloadingStatus: URLUbiquitousItemDownloadingStatus? { nil }
}

extension FileManager {
    func startDownloadingUbiquitousItem(at url: URL) throws { throw CocoaError(.featureUnsupported) }
    func isUbiquitousItem(at url: URL) -> Bool { false }
    /// Linux ignores `producesRelativePathURLs`: the walk makes them itself.
    func enumerator(at root: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: DirectoryEnumerationOptions = []) -> DirectoryEnumerator? {
        guard let walk = self.Foundation::enumerator(at: root, includingPropertiesForKeys: keys, options: options) else { return nil }
        return options.contains(.producesRelativePathURLs) ? RelativeWalk(walk, root: root) : walk
    }

    private final class RelativeWalk: DirectoryEnumerator {
        private let walk: DirectoryEnumerator
        private let root: URL

        init(_ walk: DirectoryEnumerator, root: URL) {
            self.walk = walk
            // Without the trailing slash a relative URL resolves beside the root.
            self.root = URL(fileURLWithPath: root.path, isDirectory: true)
        }

        override func nextObject() -> Any? {
            guard let url = walk.nextObject() as? URL else { return nil }
            return URL(fileURLWithPath: String(url.path.dropFirst(root.path.count + 1)), relativeTo: root)
        }

        override func skipDescendants() { walk.skipDescendants() }
    }

    func trashItem(at url: URL, resultingItemURL: UnsafeMutablePointer<NSURL?>?) throws { try removeItem(at: url) }
    func url(forUbiquityContainerIdentifier container: String?) -> URL? { nil }
    func containerURL(forSecurityApplicationGroupIdentifier group: String) -> URL? { nil }
}

extension URL {
    /// One per process: `swift test --parallel` runs each test in its own, and
    /// one shared by them all let a test erase what another had just written.
    static let applicationSupportDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("Application Support \(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)

    /// Linux's `nameKey` is the name asked for, so the folder is read.
    var nameOnDisk: String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: deletingLastPathComponent().path)) ?? []
        return names.first { $0 == lastPathComponent } ?? names.first { $0.lowercased() == lastPathComponent.lowercased() }
    }

    // A bookmark is the path itself, and every folder is open to read.
    struct BookmarkResolutionOptions: OptionSet { let rawValue: Int }
    struct BookmarkCreationOptions: OptionSet { let rawValue: Int }

    init(resolvingBookmarkData data: Data, options: BookmarkResolutionOptions, relativeTo url: URL?, bookmarkDataIsStale stale: inout Bool) throws {
        stale = false
        self.init(fileURLWithPath: String(decoding: data, as: UTF8.self), isDirectory: true)
    }

    func bookmarkData(options: BookmarkCreationOptions, includingResourceValuesForKeys keys: Set<URLResourceKey>?, relativeTo url: URL?) throws -> Data {
        Data(path.utf8)
    }

    func startAccessingSecurityScopedResource() -> Bool { true }
    func stopAccessingSecurityScopedResource() {}
}
