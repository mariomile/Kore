import Foundation

/// The week's writes on disk, in the app's own support folder: one JSON object
/// per line, a new write at the end, so a write costs its own size and not the
/// week's. A text is kept by what sets it apart from the note's text in an
/// earlier line. What is over a week old leaves at the next launch.
///
/// Its work runs in the order it is asked for, off the main thread.
/// `@unchecked`: only `disk` touches the variables.
final class AgentInkFile: @unchecked Sendable {
    private let url: URL
    /// All the writes in one JSON array, as Kore kept them until December 2026.
    private let old: URL
    /// The last write of each note that is in the file for sure: what the next
    /// one is kept against. One that failed to be written is not here.
    private var last: [String: Stored] = [:]
    /// The file may end in half a line.
    private var torn = false
    private static let disk = DispatchQueue(label: "app.kore.agent-ink", qos: .userInitiated)

    private struct Stored { let line: UUID, write: AgentWrite }

    init(of root: URL) {
        let support = URL.applicationSupportDirectory
        let name = Self.name(of: root)
        url = support.appending(path: "AgentInk/\(name).jsonl")
        old = support.appending(path: "AgentInk/\(name).json")
    }

    /// A vault's own name for a file of the app's support folder.
    static func name(of root: URL) -> String {
        String(Data(root.standardizedFileURL.path.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").suffix(80))
    }

    /// The writes since `since`, in the order they came. What is older, or
    /// can't be read, leaves the file.
    func read(since: Int64, done: @escaping @MainActor ([AgentWrite]) -> Void) {
        Self.disk.async { [self] in
            let writes = load(since: since)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(writes) } }
        }
    }

    func append(_ new: [AgentWrite]) {
        Self.disk.async { [self] in
            do {
                try makeFolder()
                if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
                let (lines, last) = try Self.lines(new, after: last)
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                try file.seekToEnd()
                let apart = torn ? Data([Self.newline]) : Data()
                torn = true
                try file.write(contentsOf: apart + lines)
                torn = false
                self.last = last
            } catch {
                print("[kore-native] agent ink: \(error.localizedDescription)")
            }
        }
    }

    /// Everything asked for so far is on disk.
    static func settled() async {
        await withCheckedContinuation { done in disk.async { done.resume() } }
    }

    private func makeFolder() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    // MARK: Lines

    private struct Line: Codable {
        let id: UUID
        let path: String, agent: String, why: String?, atMs: Int64, seq: Int
        let before: Text?, after: Text?
    }

    private struct Text: Codable {
        /// The text itself, or what sets it apart from the last text of the
        /// line `like`; without one, from this line's `before`.
        var whole: String?
        var like: UUID?
        var head: Int?, tail: Int?, middle: Data?

        init(_ text: String, like other: String?, of line: UUID?) {
            if let other {
                let splice = TextSplice(from: other, to: text)
                if splice.middle.count < text.utf8.count / 2 || splice.middle.isEmpty {
                    (like, head, tail, middle) = (line, splice.head, splice.tail, Data(splice.middle))
                    return
                }
            }
            whole = text
        }

        func string(like other: String?) -> String? {
            if let whole { return whole }
            guard let other, let head, let tail, let middle else { return nil }
            return TextSplice(head: head, tail: tail, middle: Array(middle)).applied(to: other)
        }
    }

    private static let newline = UInt8(ascii: "\n")

    /// The lines of `writes`, in a file whose last ones are `last`, and its
    /// last ones with them in.
    private static func lines(_ writes: [AgentWrite], after last: [String: Stored]) throws -> (Data, [String: Stored]) {
        var data = Data(), last = last
        for write in writes {
            let id = UUID(), base = last[write.path], before = write.before
            data += try JSONEncoder().encode(Line(
                id: id, path: write.path, agent: write.agent, why: write.why, atMs: write.atMs, seq: write.seq,
                before: before.map { Text($0, like: base?.write.lastText, of: base?.line) },
                after: write.after.map { Text($0, like: before, of: nil) }))
            data.append(newline)
            last[write.path] = Stored(line: id, write: write)
        }
        return (data, last)
    }

    // MARK: Reading

    private func load(since: Int64) -> [AgentWrite] {
        let older = readOld(), (stored, whole) = readLines()
        struct Key: Hashable { let path: String, seq: Int }
        var seen = Set<Key>()
        let writes = ((older ?? []) + stored.map(\.write)).filter { $0.atMs >= since && seen.insert(Key(path: $0.path, seq: $0.seq)).inserted }
        last = Dictionary(stored.map { ($0.write.path, $0) }) { $1 }
        torn = !whole
        if older != nil || !whole || writes.count != stored.count { rewrite(writes, dropsOld: older != nil) }
        return writes
    }

    /// The lines that can be read, and whether that is all of the file.
    private func readLines() -> ([Stored], whole: Bool) {
        let data = (try? Data(contentsOf: url)) ?? Data()
        let parts = data.split(separator: Self.newline)
        var stored: [Stored] = [], known: [UUID: AgentWrite] = [:]
        for part in parts {
            guard let line = try? JSONDecoder().decode(Line.self, from: Data(part)) else { continue }
            let before = line.before?.string(like: line.before?.like.flatMap { known[$0]?.lastText })
            let after = line.after?.string(like: before)
            // Its text hangs on a line that is gone: better no ink than wrong words.
            if (line.before != nil && before == nil) || (line.after != nil && after == nil) { continue }
            let write = AgentWrite(path: line.path, agent: line.agent, why: line.why, atMs: line.atMs, seq: line.seq, before: before, after: after)
            let kept = stored.last { $0.write.path == line.path }.map { write.kept(like: $0.write) } ?? write
            known[line.id] = kept
            stored.append(Stored(line: line.id, write: kept))
        }
        return (stored, stored.count == parts.count && (data.isEmpty || data.last == Self.newline))
    }

    private struct OldWrite: Decodable {
        let path: String, agent: String, why: String?, atMs: Int64, seq: Int, before: String?, after: String?
    }

    /// Nil without a file of that kind.
    private func readOld() -> [AgentWrite]? {
        guard let data = try? Data(contentsOf: old) else { return nil }
        return ((try? JSONDecoder().decode([OldWrite].self, from: data)) ?? []).map {
            AgentWrite(path: $0.path, agent: $0.agent, why: $0.why, atMs: $0.atMs, seq: $0.seq, before: $0.before, after: $0.after)
        }.sharingTexts()
    }

    /// Until it succeeds the file on disk stays as it was, and so does `last`.
    private func rewrite(_ writes: [AgentWrite], dropsOld: Bool) {
        do {
            try makeFolder()
            let (lines, last) = try Self.lines(writes, after: [:])
            try lines.write(to: url, options: .atomic)
            (self.last, torn) = (last, false)
            if dropsOld { try FileManager.default.removeItem(at: old) }
        } catch {
            print("[kore-native] agent ink: \(error.localizedDescription)")
        }
    }
}
