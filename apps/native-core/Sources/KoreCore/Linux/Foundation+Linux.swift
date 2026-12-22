#if os(Linux)
@_exported import Foundation
@_exported import FoundationNetworking
@_exported import FoundationXML

// What Apple's Foundation has and Linux's does not. iCloud and App Groups are
// never there on Linux, so these answer as they do on a device without them.

struct URLUbiquitousItemDownloadingStatus: Equatable {
    static let current = Self(), downloaded = Self(), notDownloaded = Self()
}

extension NSString {
    /// Linux's own stops the process on a name of one letter.
    @_disfavoredOverload
    var deletingLastPathComponent: String { length == 1 && self != "/" ? "" : self.Foundation::deletingLastPathComponent }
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
    static var applicationSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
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

// Core Foundation, only to tell a JSON `true` from a 1.
typealias CFTypeRef = AnyObject

func CFBooleanGetTypeID() -> UInt { 1 }

func CFGetTypeID(_ value: AnyObject) -> UInt {
    (value as? NSNumber).map { CChar(bitPattern: UInt8(ascii: "c")) == $0.objCType.pointee } == true ? CFBooleanGetTypeID() : 0
}

/// Finds web links only, which is all Kore asks of it.
final class NSDataDetector {
    private let links = /https?:\/\/[^\s<>"]*[^\s<>".,;:!?)\]]/

    init(types: UInt64) throws {}

    func matches(in text: String, range: NSRange) -> [NSTextCheckingResult.Link] {
        text.matches(of: links).map { NSTextCheckingResult.Link(url: URL(string: String($0.output))) }
    }
}

extension NSTextCheckingResult {
    struct Link { let url: URL? }
}

extension URLSession {
    /// The whole answer, handed out byte by byte.
    struct AsyncBytes: AsyncSequence {
        let data: Data
        let task: URLSessionTask

        func makeAsyncIterator() -> AsyncStream<UInt8>.Iterator {
            AsyncStream { continuation in
                data.forEach { continuation.yield($0) }
                continuation.finish()
            }.makeAsyncIterator()
        }
    }

    func bytes(for request: URLRequest) async throws -> (AsyncBytes, URLResponse) {
        let (data, response) = try await data(for: request)
        return (AsyncBytes(data: data, task: dataTask(with: request)), response)
    }
}

extension URLSessionWebSocketDelegate {
    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {}
}

func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
