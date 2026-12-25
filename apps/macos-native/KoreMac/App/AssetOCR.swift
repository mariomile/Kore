import AppKit
import CryptoKit
import Foundation
import PDFKit
import Vision

/// OCR assets (Tauri's asset-description.ts, Settings > Vault > Search): the
/// text in the vault's images and PDFs as a `<asset>.kore.md` beside each
/// one, so search finds it. The Kore app asks an AI provider; the Mac reads
/// it with Apple's own Vision text recognition, on this Mac, for free. The
/// file is the same: `koreAsset: true` frontmatter with the asset's
/// sha256-of-base64 `sourceHash`, so either app skips what the other read.
/// Same rules: only `assets/`, never an asset a private note shows or no
/// note shows, never over a description someone wrote by hand, 20 MB at most.
enum AssetOCR {
    static let autoKey = "kore.mac.describeAssets"
    static let maxBytes = 20 * 1024 * 1024
    static let suffix = ".kore.md"
    static let kinds: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "pdf"]

    /// Reads new assets as they arrive; on unless turned off (Tauri's default).
    static var automatic: Bool {
        get { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoKey) }
    }

    struct Outcome: Equatable { var described = 0, skipped = 0 }

    enum Verdict { case send, unreferenced, privateNote }

    static func isEligible(_ path: String) -> Bool {
        path.hasPrefix("assets/") && !path.hasSuffix(suffix) && kinds.contains((path as NSString).pathExtension.lowercased())
    }

    @MainActor private static var waiting: Set<String> = []
    @MainActor private static var timer: Task<Void, Never>?
    @MainActor private static var observer: NSObjectProtocol?

    /// Every file Kore writes into `root` (Vault.wrote) passes by here.
    @MainActor static func watch(_ root: URL) {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        let prefix = root.standardizedFileURL.path + "/"
        observer = NotificationCenter.default.addObserver(forName: .koreVaultWrote, object: nil, queue: .main) { note in
            guard let url = note.object as? URL else { return }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { return }
            let relative = String(path.dropFirst(prefix.count))
            MainActor.assumeIsolated { noticed([relative], root: root) }
        }
    }

    /// New or changed assets, read a few seconds later so the note that
    /// shows a just-pasted file is written first (Tauri's incremental pass).
    @MainActor static func noticed(_ paths: [String], root: URL) {
        let fresh = paths.filter(isEligible)
        guard automatic, !fresh.isEmpty else { return }
        waiting.formUnion(fresh)
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            let batch = Array(waiting)
            waiting = []
            _ = await run(root: root, only: batch)
        }
    }

    /// Every eligible asset of the vault, or just `only`; off the main thread.
    static func run(root: URL, only: [String]? = nil, now: Date = Date()) async -> Outcome {
        await Task.detached(priority: .utility) { describe(root: root, only: only, now: now) }.value
    }

    private static func describe(root: URL, only: [String]?, now: Date) -> Outcome {
        let assets = (only ?? listAssets(root)).filter(isEligible)
        guard !assets.isEmpty else { return Outcome() }
        let verdicts = classify(assets, notes: noteTexts(root))
        var outcome = Outcome()
        for asset in assets {
            if describeOne(asset, root: root, verdict: verdicts[asset] ?? .unreferenced, now: now) { outcome.described += 1 } else { outcome.skipped += 1 }
        }
        return outcome
    }

    private static func describeOne(_ asset: String, root: URL, verdict: Verdict, now: Date) -> Bool {
        guard verdict == .send else { return false }
        let url = root.appendingPathComponent(asset)
        let target = root.appendingPathComponent(asset + suffix)
        let existing = try? String(contentsOf: target, encoding: .utf8)
        if let existing, managedHash(existing) == nil { return false } // written by hand
        guard let data = try? Data(contentsOf: url), data.count <= maxBytes else { return false }
        let hash = sourceHash(data)
        if let existing, managedHash(existing) == hash { return false } // up to date
        let body = text(of: data, ext: url.pathExtension.lowercased()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        let file = description(source: asset, hash: hash, size: data.count, body: body, at: now)
        guard (try? file.write(to: target, atomically: true, encoding: .utf8)) != nil else { return false }
        Vault.wrote(target)
        return true
    }

    // MARK: The description file

    /// Tauri's hashContent of the base64 it read: sha256 of the base64 text.
    static func sourceHash(_ data: Data) -> String {
        SHA256.hash(data: Data(data.base64EncodedString().utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func description(source: String, hash: String, size: Int, body: String, at date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = formatter.string(from: date)
        return """
        ---
        koreAsset: true
        source: \(yamlString(source))
        sourceHash: \(hash)
        sourceSize: \(size)
        provider: apple
        model: vision
        generatedAt: \(stamp)
        ---
        \(body)

        """
    }

    /// The `sourceHash` of a description Kore wrote (`koreAsset: true`, or the
    /// older marker), nil for one written by hand.
    static func managedHash(_ text: String) -> String? {
        guard let yaml = NoteText.splitFrontmatter(text).0 else { return nil }
        let lines = yaml.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains(where: { $0 == "koreAsset: true" || $0 == "reflectAsset: true" }) else { return nil }
        let hash = lines.first { $0.hasPrefix("sourceHash:") }?.dropFirst("sourceHash:".count)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
        return hash ?? ""
    }

    private static func yamlString(_ s: String) -> String {
        let plain = s.range(of: #"^[A-Za-z0-9_./ ()-]+$"#, options: .regularExpression) != nil && !s.hasPrefix(" ") && !s.hasSuffix(" ")
        return plain ? s : "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: Which assets may be read

    /// An asset is read when a note shows it and no note that shows it is private.
    static func classify(_ assets: [String], notes: [(path: String, text: String)]) -> [String: Verdict] {
        var verdicts: [String: Verdict] = [:]
        for asset in assets {
            let name = (asset as NSString).lastPathComponent
            var verdict = Verdict.unreferenced
            for note in notes where note.text.contains(name) {
                if NoteText.isPrivate(note.text) { verdict = .privateNote; break }
                verdict = .send
            }
            verdicts[asset] = verdict
        }
        return verdicts
    }

    private static func noteTexts(_ root: URL) -> [(path: String, text: String)] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        var notes: [(String, String)] = []
        for case let url as URL in walker where url.pathExtension == "md" && !url.lastPathComponent.hasSuffix(suffix) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                notes.append((String(url.path.dropFirst(root.path.count + 1)), text))
            }
        }
        return notes
    }

    private static func listAssets(_ root: URL) -> [String] {
        let dir = root.appendingPathComponent("assets", isDirectory: true)
        guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        return walker.compactMap { ($0 as? URL).map { String($0.path.dropFirst(root.path.count + 1)) } }
    }

    // MARK: Reading the text

    static func text(of data: Data, ext: String) -> String {
        switch ext {
        case "pdf": return pdfText(data)
        case "svg": return svgText(data)
        default: return NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil).map(recognize) ?? ""
        }
    }

    /// A PDF's own text, page by page; a scanned page (no text) is recognized from its picture.
    private static func pdfText(_ data: Data) -> String {
        guard let doc = PDFDocument(data: data) else { return "" }
        var pages: [String] = []
        for index in 0..<min(doc.pageCount, 50) {
            guard let page = doc.page(at: index) else { continue }
            let own = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !own.isEmpty { pages.append(own); continue }
            let size = page.bounds(for: .mediaBox).size
            let scale = 2.0
            let image = page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .mediaBox)
            if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { pages.append(recognize(cg)) }
        }
        return pages.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func svgText(_ data: Data) -> String {
        let source = String(decoding: data, as: UTF8.self)
        guard let pattern = try? NSRegularExpression(pattern: #"<(?:text|tspan|title)[^>]*>([^<]+)<"#) else { return "" }
        return pattern.matches(in: source, range: NSRange(source.startIndex..., in: source))
            .compactMap { Range($0.range(at: 1), in: source).map { String(source[$0]).trimmingCharacters(in: .whitespaces) } }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Vision's accurate recognizer, with language correction, every language it knows.
    private static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
