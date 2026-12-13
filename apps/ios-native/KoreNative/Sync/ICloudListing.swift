import Foundation

/// What iCloud says a vault folder holds, so sync never reads a note iCloud
/// has not listed on this device yet as deleted. A freshly opened iCloud
/// vault lands file by file: until iCloud has finished gathering, a note
/// with no file and no placeholder may still be on its way.
struct VaultListingSnapshot: Sendable, Equatable {
    /// Vault-relative paths iCloud knows, downloaded or not.
    var known: Set<String>
    /// Notes iCloud knows that are not downloaded and current yet.
    var downloading: Int
}

/// The listing sync asks before it decides anything; nil from `snapshot`
/// while the folder is not fully known yet.
protocol VaultListing: Sendable {
    func snapshot() async -> VaultListingSnapshot?
}

/// iCloud's own view of a vault folder in the app's container, from a
/// metadata query kept open while the vault is (Apple: a query has finished
/// gathering once `NSMetadataQueryDidFinishGathering` has posted).
final class ICloudListing: VaultListing, @unchecked Sendable {
    private let root: URL
    private let wait: Duration
    @MainActor private var query: NSMetadataQuery?
    @MainActor private var gathered = false
    @MainActor private var waiters: [CheckedContinuation<Void, Never>] = []

    init(root: URL, wait: Duration = .seconds(20)) {
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
        self.wait = wait
    }

    deinit {
        let query = self.query
        Task { @MainActor in query?.stop() }
    }

    func snapshot() async -> VaultListingSnapshot? {
        await start()
        let finished = await gatheredWithin(wait)
        guard finished else { return nil }
        return await read()
    }

    @MainActor private func start() {
        guard query == nil else { return }
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishGathering() }
        }
        self.query = query
        if !query.start() { finishGathering() }
    }

    @MainActor private func finishGathering() {
        gathered = true
        waiters.forEach { $0.resume() }
        waiters = []
    }

    private func gatheredWithin(_ limit: Duration) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { await self.untilGathered(); return true }
            group.addTask { try? await Task.sleep(for: limit); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            if !first { await self.releaseWaiters() }
            return first
        }
    }

    @MainActor private func untilGathered() async {
        if gathered { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    @MainActor private func releaseWaiters() {
        waiters.forEach { $0.resume() }
        waiters = []
    }

    @MainActor private func read() -> VaultListingSnapshot? {
        guard let query, gathered else { return nil }
        query.disableUpdates()
        defer { query.enableUpdates() }
        let prefix = root.path + "/"
        var known = Set<String>()
        var downloading = 0
        for case let item as NSMetadataItem in query.results {
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            let relative = String(path.dropFirst(prefix.count))
            known.insert(relative)
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            if relative.hasSuffix(".md"), status != NSMetadataUbiquitousItemDownloadingStatusCurrent { downloading += 1 }
        }
        return VaultListingSnapshot(known: known, downloading: downloading)
    }
}
