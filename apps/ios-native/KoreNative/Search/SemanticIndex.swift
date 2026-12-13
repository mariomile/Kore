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
    func status() -> (building: Bool, notes: Int) { (building, vectors.count) }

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
        var vector: Data
    }

    private var model: Model?
    private var triedModel = false
    private var cache = Cache(kind: "", notes: [:])
    private var vectors: [String: [Float]] = [:]
    private var cacheRoot: URL?
    private var building = false
    /// A call that came in while a build ran: built right after it.
    private var pending: (notes: [NoteSummary], root: URL)?

    /// Embeds the notes that are new or changed since their vector was made,
    /// and forgets the ones gone. Slow the first time (a vault of thousands
    /// takes minutes in the background); later launches touch only changes.
    func update(_ notes: [NoteSummary], root: URL) async {
        guard SemanticPrefs.enabled else { return }
        guard !building else { pending = (notes, root); return }
        building = true
        defer { building = false }
        var next: (notes: [NoteSummary], root: URL)? = (notes, root)
        while let job = next {
            pending = nil
            await build(job.notes, root: job.root)
            next = pending
        }
    }

    private func build(_ notes: [NoteSummary], root: URL) async {
        let start = Date()
        guard let model = await prepare() else { return }
        loadCache(root, kind: model.kind)
        let live = Set(notes.map(\.path))
        for gone in cache.notes.keys where !live.contains(gone) {
            cache.notes[gone] = nil
            vectors[gone] = nil
        }
        var fresh = 0
        for note in notes {
            if Task.isCancelled { break }
            let stamp = note.modified.timeIntervalSince1970
            if cache.notes[note.path]?.modified == stamp { continue }
            guard let vector = Self.embed(Self.text(of: note), model) else { continue }
            cache.notes[note.path] = Entry(modified: stamp, vector: Self.data(vector))
            vectors[note.path] = vector
            fresh += 1
            if fresh % 200 == 0 {
                saveCache()
                await Task.yield()
            }
        }
        if fresh > 0 { saveCache() }
        print(String(format: "[kore-native] semantic_index model=%@ notes=%d embedded=%d ms=%.0f",
                     model.kind, vectors.count, fresh, Date().timeIntervalSince(start) * 1000))
    }

    /// The notes closest in meaning to `query`, best first.
    func search(_ query: String, limit: Int = 8) async -> [String] {
        // Queries line up on this actor while someone types: one a newer
        // keystroke replaced is skipped instead of embedded.
        guard !Task.isCancelled, SemanticPrefs.enabled, !vectors.isEmpty, let model = await prepare(),
              !Task.isCancelled, let q = Self.embed(query, model) else { return [] }
        var scored: [(path: String, score: Float)] = []
        scored.reserveCapacity(vectors.count)
        for (path, v) in vectors where v.count == q.count {
            var dot: Float = 0
            vDSP_dotpr(v, 1, q, 1, &dot, vDSP_Length(v.count))
            scored.append((path, dot))
        }
        return scored.sorted { $0.score > $1.score }.prefix(limit).map(\.path)
    }

    // MARK: Model

    private func prepare() async -> Model? {
        if let model { return model }
        guard !triedModel else { return nil }
        triedModel = true
        if let embedding = NLContextualEmbedding(script: .latin) {
            if !embedding.hasAvailableAssets { _ = try? await embedding.requestAssets() }
            if embedding.hasAvailableAssets, (try? embedding.load()) != nil {
                model = .contextual(embedding)
                return model
            }
        }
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

    private static func floats(_ data: Data) -> [Float] {
        var out = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = out.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return out
    }

    private func cacheFile(_ root: URL) -> URL {
        let id = SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Semantic/\(id).plist")
    }

    private func loadCache(_ root: URL, kind: String) {
        guard cacheRoot != root else { return }
        cacheRoot = root
        vectors = [:]
        cache = Cache(kind: kind, notes: [:])
        guard let data = try? Data(contentsOf: cacheFile(root)),
              let stored = try? PropertyListDecoder().decode(Cache.self, from: data), stored.kind == kind else { return }
        cache = stored
        for (path, entry) in stored.notes { vectors[path] = Self.floats(entry.vector) }
    }

    private func saveCache() {
        guard let root = cacheRoot else { return }
        let file = cacheFile(root)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let data = try? encoder.encode(cache) { try? data.write(to: file, options: .atomic) }
    }
}
