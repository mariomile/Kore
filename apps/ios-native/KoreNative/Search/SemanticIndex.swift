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

    private typealias Cache = MeaningFile
    private typealias Entry = MeaningFile.Entry

    private var model: Model?
    private var triedModel = false
    private var cache = Cache(kind: "", notes: [:])
    private var cacheRoot: URL?
    /// Changes to `cache` since it was last written.
    private var unsaved = 0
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
        // Removals count as changes: a folder excluded, or notes deleted,
        // must not come back from the cache on the next cold launch. No notes
        // at all is a vault that could not be read: its cache stays.
        if !notes.isEmpty { unsaved += cache.forget(allBut: Set(notes.map(\.path))) }
        var fresh = 0
        for note in notes {
            if Task.isCancelled { break }
            let stamp = note.modified.timeIntervalSince1970
            if cache.notes[note.path]?.modified == stamp { continue }
            guard let vector = Self.embed(MeaningText.opening(of: note), model) else { continue }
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
        await closest(to: [query], limit: limit) ?? []
    }

    /// The notes closest in meaning to anything `note` says (`body` is its
    /// text without the frontmatter), best first, never itself nor one of
    /// `hidden`. Nil while no vector is ready.
    func neighbours(of note: NoteSummary, body: String, hiding hidden: Set<String>, limit: Int) async -> [String]? {
        await closest(to: MeaningText.seeds(of: note, body: body), limit: limit, hiding: hidden.union([note.path]))
    }

    /// The notes nearest to any one of `queries`.
    private func closest(to queries: [String], limit: Int, hiding hidden: Set<String> = []) async -> [String]? {
        // Queries line up on this actor while someone types: one a newer
        // keystroke replaced is skipped instead of embedded.
        guard !Task.isCancelled, SemanticPrefs.enabled, !cache.notes.isEmpty, let model = await prepare(),
              !Task.isCancelled else { return nil }
        let wanted = queries.compactMap { Self.embed($0, model) }
        return wanted.isEmpty ? nil : cache.closest(to: wanted, limit: limit, hiding: hidden)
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
        return base.appendingPathComponent("Semantic/\(id).vectors")
    }

    private func loadCache(_ root: URL, kind: String) {
        guard cacheRoot != root else { return }
        cacheRoot = root
        cache = Cache(kind: kind, notes: [:])
        unsaved = 0
        let file = cacheFile(root)
        if let stored = MeaningFile(at: file) {
            if stored.kind == kind { cache = stored }
        } else if let stored = MeaningFile(plist: Self.plist(beside: file)), stored.kind == kind {
            // Up to 0.3.50 it was a property list, whole in memory.
            cache = stored
            saveCache()
        }
    }

    private func saveCache() {
        guard let root = cacheRoot else { return }
        let file = cacheFile(root)
        // A failed write keeps its changes counted, for the next save.
        guard (try? cache.write(to: file)) != nil else { return }
        unsaved = 0
        try? FileManager.default.removeItem(at: Self.plist(beside: file))
        // The vectors just written leave memory: read in the file from here on.
        if let written = MeaningFile(at: file) { cache = written }
    }

    private static func plist(beside file: URL) -> URL {
        file.deletingPathExtension().appendingPathExtension("plist")
    }
}

extension SemanticIndex {
    /// The notes closest in meaning to `note` as the vault has it now, never
    /// a private one. Nil while no vector is ready.
    static func neighbours(of note: NoteSummary, in vault: Vault, limit: Int) async -> [String]? {
        let read = await Task.detached(priority: .utility) { () -> (body: String, hidden: Set<String>)? in
            guard let hidden = vault.privatePaths(), let text = try? vault.read(note.path) else { return nil }
            return (String(NoteText.splitFrontmatter(text).1), hidden)
        }.value
        guard let read, !Task.isCancelled else { return nil }
        return await shared.neighbours(of: note, body: read.body, hiding: read.hidden, limit: limit)
    }
}

extension VaultStore {
    /// Reads for search by meaning the notes that changed since it last did,
    /// but for those in the folders it keeps out (`SemanticExclusions`).
    func readForMeaning() async {
        guard SemanticPrefs.enabled else { return }
        let notes = notes, root = vault.root
        let indexed = await Task.detached(priority: .utility) { SemanticExclusions.indexed(notes, root: root) }.value
        await SemanticIndex.shared.update(indexed, root: root)
    }
}
