import Foundation

/// The week's writes on disk, in the app's own support folder: one JSON object
/// per line, a new write at the end, so a write costs its own size and not the
/// week's. A text is kept by what sets it apart from the note's text in an
/// earlier line.
///
/// Its work runs in the order it is asked for, off the main thread.
final class AgentInkFile: Sendable {
    private let url: URL
    /// All the writes in one JSON array, as Kore kept them until December 2026.
    private let old: URL
    private static let disk = DispatchQueue(label: "app.kore.agent-ink", qos: .utility)

    init(of root: URL) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let name = Data(root.standardizedFileURL.path.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").suffix(80)
        url = support.appending(path: "AgentInk/\(name).jsonl")
        old = support.appending(path: "AgentInk/\(name).json")
    }

    /// The writes since `since`, in the order they came. What is older, or
    /// can't be read, leaves the file.
    func read(since: Int64, done: @escaping @MainActor ([AgentWrite]) -> Void) {
        Self.disk.async { [self] in
            let writes = load(since: since)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(writes) } }
        }
    }

    /// Adds `new`, each with the latest write of its note here before it.
    func append(_ new: [(write: AgentWrite, after: AgentWrite?)]) {
        Self.disk.async { [self] in
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                try file.seekToEnd()
                try file.write(contentsOf: Self.lines(new))
            } catch {
                print("[kore-native] agent ink: \(error.localizedDescription)")
            }
        }
    }

    /// Everything asked for so far is on disk.
    static func settled() async {
        await withCheckedContinuation { done in disk.async { done.resume() } }
    }

    // MARK: Lines

    private struct Line: Codable {
        let path: String, agent: String, why: String?, atMs: Int64, seq: Int
        let before: Text?, after: Text?
    }

    private struct Text: Codable {
        /// The text itself, or what sets it apart from the last text of the
        /// write numbered `like`; without a number, from this write's `before`.
        var whole: String?
        var like: Int?
        var head: Int?, tail: Int?, middle: Data?

        init(_ text: String, like other: String?, of seq: Int?) {
            if let other {
                let splice = TextSplice(from: other, to: text)
                if splice.middle.count < text.utf8.count / 2 || splice.middle.isEmpty {
                    (like, head, tail, middle) = (seq, splice.head, splice.tail, Data(splice.middle))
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

    private static func lines(_ new: [(write: AgentWrite, after: AgentWrite?)]) throws -> Data {
        var data = Data()
        for (write, last) in new {
            let before = write.before
            data += try JSONEncoder().encode(Line(
                path: write.path, agent: write.agent, why: write.why, atMs: write.atMs, seq: write.seq,
                before: before.map { Text($0, like: last?.lastText, of: last?.seq) },
                after: write.after.map { Text($0, like: before, of: nil) }))
            data.append(newline)
        }
        return data
    }

    private static let newline = UInt8(ascii: "\n")

    private func load(since: Int64) -> [AgentWrite] {
        let data = (try? Data(contentsOf: url)) ?? Data()
        let parts = data.split(separator: Self.newline)
        struct Key: Hashable { let path: String, seq: Int }
        var known: [Key: AgentWrite] = [:]
        var writes: [AgentWrite] = [], last: [String: AgentWrite] = [:]
        func take(_ write: AgentWrite) {
            guard known[Key(path: write.path, seq: write.seq)] == nil else { return }
            let kept = last[write.path].map(write.kept(like:)) ?? write
            last[write.path] = kept
            known[Key(path: write.path, seq: write.seq)] = kept
            if kept.atMs >= since { writes.append(kept) }
        }
        for part in parts {
            guard let line = try? JSONDecoder().decode(Line.self, from: Data(part)) else { continue }
            let like = line.before?.like.flatMap { known[Key(path: line.path, seq: $0)] }
            let before = line.before?.string(like: like?.lastText)
            let after = line.after?.string(like: before)
            // Its text hangs on a line that is gone: better no ink than wrong words.
            if (line.before != nil && before == nil) || (line.after != nil && after == nil) { continue }
            take(AgentWrite(path: line.path, agent: line.agent, why: line.why, atMs: line.atMs, seq: line.seq, before: before, after: after))
        }
        let older = readOld()
        older?.forEach(take)
        if writes.count != parts.count || older != nil || !(data.isEmpty || data.last == Self.newline) { rewrite(writes, dropping: older != nil) }
        return writes
    }

    private struct OldWrite: Decodable {
        let path: String, agent: String, why: String?, atMs: Int64, seq: Int, before: String?, after: String?
    }

    private func readOld() -> [AgentWrite]? {
        guard let data = try? Data(contentsOf: old) else { return nil }
        return ((try? JSONDecoder().decode([OldWrite].self, from: data)) ?? []).map {
            AgentWrite(path: $0.path, agent: $0.agent, why: $0.why, atMs: $0.atMs, seq: $0.seq, before: $0.before, after: $0.after)
        }
    }

    private func rewrite(_ writes: [AgentWrite], dropping dropsOld: Bool) {
        var last: [String: AgentWrite] = [:]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.lines(writes.map { write in
                defer { last[write.path] = write }
                return (write, last[write.path])
            }).write(to: url, options: .atomic)
            if dropsOld { try FileManager.default.removeItem(at: old) }
        } catch {
            print("[kore-native] agent ink: \(error.localizedDescription)")
        }
    }
}
