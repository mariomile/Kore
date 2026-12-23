import Accelerate
import CryptoKit
import Foundation
import NaturalLanguage

/// The Search settings' switch (`semanticSearchEnabled`): on by default, as
/// the model is Apple's own and nothing is downloaded.
enum SemanticPrefs {
    static let key = "search.semantic"
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// Search by meaning, on the iPhone: every note's title and opening lines as
/// a vector from Apple's own language model (NaturalLanguage's contextual
/// embedding for Latin-script languages, so Italian and English notes sit
/// in one space), and a query answered by the closest vectors. Nothing
/// leaves the device. Vectors are kept per note with the note's mtime, under
/// Application Support, so a launch only embeds what changed.
actor SemanticIndex {
    static let shared = SemanticIndex()

    /// What the Search settings row shows: still embedding, and how many notes are ready.
    func status() -> (building: Bool, notes: Int) { (building, cache.notes.count) }

    private enum Model {
        case contextual(NLContextualEmbedding)
        case sentence(NLEmbedding)

        var kind: String {
            switch self {
            case .contextual(let e): "contextual-\(e.modelIdentifier)"
            case .sentence: "sentence-en"
            }
        }
    }

    private struct Cache: Codable {
        var kind: String
        var notes: [String: Entry]
    }

    private struct Entry: Codable {
        var modified: Double
        /// Its floats as they are on disk, read in place: thousands of notes
        /// held a second time as arrays took 11 MB.
        var vector: Data
    }

    private var model: Model?
    private var triedModel = false
    private var cache = Cache(kind: "", notes: [:])
    private var cacheRoot: URL?
    /// The vault search by meaning is asked about: its vectors are read by
    /// the build, or by a search that comes before it.
    private var root: URL?
    /// Changes to `cache` since it was last written.
    private var unsaved = 0
    private var building = false
    /// A call that came in while a build ran: built right after it.
    private var pending: Job?

    private struct Job {
        let notes: [NoteSummary], root: URL
        /// Nobody asked for it: it goes on only while the app is at rest.
        let atRest: Bool
    }

    /// Embeds the notes that are new or changed since their vector was made,
    /// and forgets the ones gone. Slow the first time (a vault of thousands
    /// takes minutes in the background); later launches touch only changes.
    /// With `atRest` it waits for the main thread to be free, and stops
    /// while someone types or scrolls.
    func update(_ notes: [NoteSummary], root: URL, atRest: Bool = false) async {
        guard SemanticPrefs.enabled else { return }
        self.root = root
        let job = Job(notes: notes, root: root, atRest: atRest)
        guard !building else { pending = job; return }
        building = true
        defer { building = false }
        var next: Job? = job
        while let job = next {
            pending = nil
            await build(job)
            next = pending
        }
    }

    private func build(_ job: Job) async {
        let notes = job.notes, root = job.root
        if job.atRest { await MainThreadWatch.shared.quiet() }
        let start = Date()
        guard let model = await prepare() else { return }
        loadCache(root, kind: model.kind)
        // Removals count as changes: a folder excluded, or notes deleted,
        // must not come back from the cache on the next cold launch. No notes
        // at all is a vault that could not be read: its cache stays.
        if !notes.isEmpty { unsaved += Self.prune(&cache.notes, keeping: Set(notes.map(\.path))) }
        var fresh = 0
        for note in notes {
            if Task.isCancelled { break }
            let stamp = note.modified.timeIntervalSince1970
            if cache.notes[note.path]?.modified == stamp { continue }
            // Asked for meanwhile, in the settings: that build takes over.
            if job.atRest, let pending, !pending.atRest { break }
            if job.atRest, fresh % 10 == 0 {
                await MainThreadWatch.shared.quiet()
                // A search on another vault read that one's vectors meanwhile.
                guard cacheRoot == root else { return }
            }
            guard let vector = Self.embed(Self.text(of: note), model) else { continue }
            cache.notes[note.path] = Entry(modified: stamp, vector: Self.data(vector))
            fresh += 1
            unsaved += 1
            if fresh % 200 == 0 {
                saveCache()
                await Task.yield()
            }
        }
        // Only what changed since the last save that worked: a run that
        // ended on an interim save writes nothing more.
        if unsaved > 0 { saveCache() }
        print(String(format: "[kore-native] semantic_index model=%@ notes=%d embedded=%d ms=%.0f",
                     model.kind, cache.notes.count, fresh, Date().timeIntervalSince(start) * 1000))
    }

    /// The notes closest in meaning to `query`, best first.
    func search(_ query: String, limit: Int = 8) async -> [String] {
        // Queries line up on this actor while someone types: one a newer
        // keystroke replaced is skipped instead of embedded.
        guard !Task.isCancelled, SemanticPrefs.enabled, let root, let model = await prepare(), !Task.isCancelled else { return [] }
        loadCache(root, kind: model.kind)
        guard !cache.notes.isEmpty, let q = Self.embed(query, model) else { return [] }
        var best = Self.Best(limit: limit)
        for (path, entry) in cache.notes where entry.vector.count == q.count * MemoryLayout<Float>.size {
            var dot: Float = 0
            entry.vector.withUnsafeBytes { bytes in
                guard let v = bytes.assumingMemoryBound(to: Float.self).baseAddress else { return }
                vDSP_dotpr(v, 1, q, 1, &dot, vDSP_Length(q.count))
            }
            best.offer(path, dot)
        }
        return best.paths
    }

    /// The `limit` best scores without sorting every note: highest first,
    /// a tie in path order (the cache's order is random, so a plain sort
    /// listed equal scores differently from one query to the next).
    struct Best {
        let limit: Int
        private(set) var kept: [(path: String, score: Float)] = []

        init(limit: Int) {
            self.limit = limit
            kept.reserveCapacity(limit + 1)
        }

        mutating func offer(_ path: String, _ score: Float) {
            guard limit > 0 else { return }
            func before(_ a: (path: String, score: Float)) -> Bool { score > a.score || (score == a.score && path < a.path) }
            if kept.count == limit, let last = kept.last, !before(last) { return }
            kept.insert((path, score), at: kept.firstIndex(where: before) ?? kept.count)
            if kept.count > limit { kept.removeLast() }
        }

        var paths: [String] { kept.map(\.path) }
    }

    /// Drops the cached notes no longer in the vault. Returns how many.
    static func prune<Value>(_ notes: inout [String: Value], keeping live: Set<String>) -> Int {
        let gone = notes.keys.filter { !live.contains($0) }
        for path in gone { notes[path] = nil }
        return gone.count
    }

    // MARK: Model

    private func prepare() async -> Model? {
        if let model { return model }
        guard !triedModel else { return nil }
        if let embedding = NLContextualEmbedding(script: .latin) {
            if !embedding.hasAvailableAssets {
                _ = try? await embedding.requestAssets()
                // A search and the build may both have waited here.
                if let model { return model }
            }
            triedModel = true
            if embedding.hasAvailableAssets, (try? embedding.load()) != nil {
                model = .contextual(embedding)
                return model
            }
        }
        triedModel = true
        // No contextual model on this device (yet): English word meanings.
        if let sentence = NLEmbedding.sentenceEmbedding(for: .english) {
            model = .sentence(sentence)
        }
        return model
    }

    private static func text(of note: NoteSummary) -> String {
        String((note.displayTitle + ". " + note.preview).prefix(600))
    }

    /// A unit-length vector for `text`: the mean of its token vectors.
    private static func embed(_ text: String, _ model: Model) -> [Float]? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        var sum: [Double]
        switch model {
        case .contextual(let embedding):
            guard let result = try? embedding.embeddingResult(for: words, language: nil) else { return nil }
            sum = [Double](repeating: 0, count: embedding.dimension)
            var count = 0
            result.enumerateTokenVectors(in: words.startIndex..<words.endIndex) { vector, _ in
                for i in 0..<min(vector.count, sum.count) { sum[i] += vector[i] }
                count += 1
                return true
            }
            guard count > 0 else { return nil }
        case .sentence(let embedding):
            guard let vector = embedding.vector(for: words) else { return nil }
            sum = vector
        }
        let norm = sqrt(sum.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return nil }
        return sum.map { Float($0 / norm) }
    }

    // MARK: Cache

    private static func data(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private func cacheFile(_ root: URL) -> URL {
        let id = SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Semantic/\(id).plist")
    }

    private func loadCache(_ root: URL, kind: String) {
        guard cacheRoot != root else { return }
        if unsaved > 0 { saveCache() }
        cacheRoot = root
        cache = Cache(kind: kind, notes: [:])
        unsaved = 0
        guard let data = try? Data(contentsOf: cacheFile(root)),
              let stored = try? PropertyListDecoder().decode(Cache.self, from: data), stored.kind == kind else { return }
        cache = stored
    }

    private func saveCache() {
        guard let root = cacheRoot else { return }
        let file = cacheFile(root)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        // A failed write keeps its changes counted, for the next save.
        if let data = try? encoder.encode(cache), (try? data.write(to: file, options: .atomic)) != nil { unsaved = 0 }
    }
}
