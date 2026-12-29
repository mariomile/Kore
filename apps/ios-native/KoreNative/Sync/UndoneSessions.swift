import Foundation

/// A session taken back on this device, with what it takes to put it back.
struct UndoneSession: Codable, Equatable, Sendable {
    struct Note: Codable, Equatable, Sendable {
        /// Where the session left it.
        let path: String
        /// What the undo did to it.
        let change: SessionChange
        /// Lines in it that someone else wrote, and that stayed.
        let stayed: Int
    }

    let writes: Set<String>
    let atMs: Int64
    let notes: [Note]
    let left: [SessionUndo.LeftNote]

    /// Whether all of `session` was taken back: an agent that went on
    /// afterwards has something new to undo.
    func covers(_ session: ActivitySession) -> Bool { session.writes.allSatisfy { writes.contains($0.id) } }
}

/// The sessions undone here, in the app's own support folder: the undo shows
/// on the row and Put back works after a relaunch too. Kept as long as a
/// session can be undone.
struct UndoneSessions {
    private let file: URL
    private(set) var all: [UndoneSession]

    init(file: URL, now: Date = Date()) {
        self.file = file
        let since = Int64(now.timeIntervalSince1970 * 1000) - ActivitySession.textsMs
        all = ((try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([UndoneSession].self, from: $0) } ?? []).filter { $0.atMs >= since }
    }

    init(of root: URL) {
        self.init(file: .applicationSupportDirectory.appending(path: "UndoneSessions/\(AgentInkFile.name(of: root)).json"))
    }

    func undone(_ session: ActivitySession) -> UndoneSession? { all.last { $0.covers(session) } }

    mutating func add(_ session: UndoneSession) { all.append(session); save() }
    mutating func remove(_ session: UndoneSession) { all.removeAll { $0 == session }; save() }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(all).write(to: file, options: .atomic)
        } catch {
            print("[kore-native] undone sessions: \(error.localizedDescription)")
        }
    }
}
