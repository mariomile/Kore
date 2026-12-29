import Foundation

/// Where the activity log is read from. A page is newest first; `next` is
/// where the one after it starts, nil at the end.
protocol ActivitySource: Sendable {
    typealias Page = (writes: [ActivityWrite], next: String?)

    /// The owner's writes, or everyone else's.
    func page(ofOwner: Bool, after: String?) async throws -> Page

    /// Whether it knows the owner's writes at all.
    var listsOwner: Bool { get }

    /// The note's text before and after each of `writes`, by id. One whose
    /// texts are no longer kept is left out.
    func texts(of writes: [ActivityWrite]) async throws -> [String: NoteUndo.Edit]
}

extension ActivitySource {
    var listsOwner: Bool { true }
}

/// The activity as Kore Cloud keeps it (Worker 0.26.0+): what every device and
/// agent wrote, but for private notes, which never reach it.
struct CloudActivity: ActivitySource {
    static let pageSize = 200
    /// Texts asked for at once.
    private static let atOnce = 6

    let cloud: any CloudActivityAPI

    func page(ofOwner: Bool, after: String?) async throws -> Page {
        let page = try await cloud.activity(by: ofOwner ? "owner" : "agents", limit: Self.pageSize, after: after)
        return (page.entries.compactMap(ActivityWrite.init), page.next)
    }

    func texts(of writes: [ActivityWrite]) async throws -> [String: NoteUndo.Edit] {
        var waiting = writes[...]
        return try await withThrowingTaskGroup(of: (String, NoteUndo.Edit?).self) { group in
            func ask() {
                guard let write = waiting.popFirst() else { return }
                group.addTask { (write.id, try await texts(of: write)) }
            }
            for _ in 0..<Self.atOnce { ask() }
            var found: [String: NoteUndo.Edit] = [:]
            while let (id, edit) = try await group.next() {
                found[id] = edit
                ask()
            }
            return found
        }
    }

    private func texts(of write: ActivityWrite) async throws -> NoteUndo.Edit? {
        guard case .cloud(let versions) = write.texts, let first = versions.first, let last = versions.last,
              let start = try await cloud.writeTexts(first) else { return nil }
        guard last != first else { return NoteUndo.Edit(before: start.before, after: start.after) }
        guard let end = try await cloud.writeTexts(last) else { return nil }
        return NoteUndo.Edit(before: start.before, after: end.after)
    }
}

/// Kore Cloud's log, or this device's own week while there is no Kore Cloud
/// or it is too old to list one.
struct DeviceActivity: ActivitySource {
    let cloud: CloudActivity?
    var listsOwner: Bool { cloud != nil }

    private var kept: KeptActivity { get async { KeptActivity(writes: await AgentInk.shared.writes) } }

    func page(ofOwner: Bool, after: String?) async throws -> Page {
        guard let cloud else { return try await kept.page(ofOwner: ofOwner, after: after) }
        do {
            return try await cloud.page(ofOwner: ofOwner, after: after)
        } catch CloudError.http(404, _, _) {
            return try await kept.page(ofOwner: ofOwner, after: after)
        }
    }

    func texts(of writes: [ActivityWrite]) async throws -> [String: NoteUndo.Edit] {
        let own = try await kept.texts(of: writes)
        guard let cloud else { return own }
        return try await cloud.texts(of: writes.filter { own[$0.id] == nil }).merging(own) { $1 }
    }
}

/// The parts of Kore Cloud the log needs, so tests can stand in for it.
protocol CloudActivityAPI: Sendable {
    func activity(by writer: String, limit: Int, after: String?) async throws -> CloudActivityPage
    /// Nil when Kore Cloud no longer keeps them.
    func writeTexts(_ version: ActivityWrite.CloudVersion) async throws -> CloudWriteTexts?
}

struct CloudActivityPage: Decodable, Sendable {
    /// One write, without its texts.
    struct Entry: Decodable, Sendable {
        let path: String
        let version: Int
        /// Nil: the owner.
        let author: String?
        let why: String?
        let at: String
        let deleted: Bool
        var movedTo: String?
    }
    let entries: [Entry]
    let next: String?
}

struct CloudWriteTexts: Decodable, Sendable {
    let before: String?
    let after: String?
}

extension CloudClient: CloudActivityAPI {
    func activity(by writer: String, limit: Int, after: String?) async throws -> CloudActivityPage {
        try await request("/sync/activity?by=\(writer)&limit=\(limit)" + (after.map { "&after=\(Self.query($0))" } ?? ""))
    }

    func writeTexts(_ version: ActivityWrite.CloudVersion) async throws -> CloudWriteTexts? {
        do {
            return try await request("/sync/activity/texts?path=\(Self.query(version.path))&version=\(version.version)")
        } catch CloudError.http(404, _, _) { return nil }
    }
}

private extension ActivityWrite {
    init?(_ entry: CloudActivityPage.Entry) {
        guard let at = NoteVersions.date(entry.at) else { return nil }
        let id = "\(entry.path)@\(entry.version)"
        self.init(id: id, moment: id, author: entry.author.map { .agent($0) } ?? .owner, atMs: Int64(at.timeIntervalSince1970 * 1000), why: entry.why,
                  path: entry.path, kind: entry.deleted ? .deleted : entry.version == 1 ? .added : .modified,
                  texts: .cloud([CloudVersion(path: entry.path, version: entry.version)]), movedTo: entry.movedTo)
    }
}

/// The week this device knows by itself (agent ink), for a Kore Cloud too old
/// to list its activity. The owner's own writes are not in it.
struct KeptActivity: ActivitySource {
    let writes: [AgentWrite]
    var listsOwner: Bool { false }

    func page(ofOwner: Bool, after: String?) async throws -> Page {
        guard !ofOwner else { return ([], nil) }
        return (writes.sorted { ($0.atMs, $0.seq) > ($1.atMs, $1.seq) }.map { write in
            let id = "\(write.path)#\(write.seq)"
            return ActivityWrite(id: id, moment: id, author: .agent(write.agent), atMs: write.atMs, why: write.why, path: write.path,
                                 kind: write.deletedNote ? .deleted : write.madeNote ? .added : .modified,
                                 texts: .kept(NoteUndo.Edit(before: write.before, after: write.after)))
        }, nil)
    }

    func texts(of writes: [ActivityWrite]) async throws -> [String: NoteUndo.Edit] {
        writes.reduce(into: [:]) { if case .kept(let edit) = $1.texts { $0[$1.id] = edit } }
    }
}
