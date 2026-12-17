import CryptoKit
import Foundation

/// Settings > Writing > Pasted links & files, as Tauri's
/// resource-collection.ts and use-resource-collection.ts: a link, picture,
/// PDF or other file pasted into a note can also get its own card in its
/// collection (`notes/resource-<hash>.md`, tagged #link, #image, #pdf or
/// #file), with every note it was pasted in under `sources`. Every kind
/// starts off, so a paste is just a paste until it is switched on. The card's
/// name is Tauri's hash, so the same link or file pasted in Tauri or here
/// lands on the same card.
enum PastedResources {
    enum Kind: String, CaseIterable {
        case link, image, pdf, file

        /// The card's fallback heading and its collection's title.
        var label: String {
            switch self {
            case .link: "Links"
            case .image: "Images"
            case .pdf: "PDFs"
            case .file: "Files"
            }
        }

        /// The setting that turns this kind's cards on (Tauri's settings names).
        var key: String {
            switch self {
            case .link: "kore.pasteCollectLinks"
            case .image: "kore.pasteCollectImages"
            case .pdf: "kore.pasteCollectPdfs"
            case .file: "kore.pasteCollectFiles"
            }
        }

        var collects: Bool { UserDefaults.standard.bool(forKey: key) }

        /// A file's kind from its name alone; nothing is read.
        static func of(file name: String) -> Kind {
            let ext = (name as NSString).pathExtension.lowercased()
            if ["png", "jpg", "jpeg", "gif", "webp", "svg", "tif", "tiff", "heic", "avif", "bmp"].contains(ext) { return .image }
            return ext == "pdf" ? .pdf : .file
        }
    }

    /// Whether a link card also keeps the page's text or the video's
    /// transcript (on by default, as Tauri's `pasteSaveLinkText`).
    static let keepTextKey = "kore.pasteSaveLinkText"
    static var keepsText: Bool { UserDefaults.standard.object(forKey: keepTextKey) as? Bool ?? true }

    /// Where a pasted resource came from, taken at paste time.
    struct Origin {
        /// The vault path of the note it was pasted in.
        let source: String
        /// A private note's cards are private too, and their links are never fetched.
        let isPrivate: Bool

        /// The card's `sources` entry: `[[folder/Note]]`.
        var sourceLink: String { "[[" + wikiLinkSafe(source.hasSuffix(".md") ? String(source.dropLast(3)) : source) + "]]" }
    }

    /// The origin of a paste into the note at `path` whose text is `text`:
    /// private when its frontmatter says `private: true`.
    static func origin(of path: String, text: String?) -> Origin? {
        guard !path.isEmpty else { return nil }
        let isPrivate = text.map { NoteText.frontmatterValues($0).contains { $0.key == "private" && $0.value == .bool(true) } } ?? false
        return Origin(source: path, isPrivate: isPrivate)
    }

    // MARK: Links

    /// Files a pasted web address as its card, then keeps its text when that
    /// is on. Off the main thread; a failure leaves the note as pasted.
    static func collect(link address: String, from origin: Origin, in vault: Vault) {
        guard Kind.link.collects, let target = target(address) else { return }
        let keepText = keepsText && !origin.isPrivate
        Task.detached(priority: .utility) {
            let host = URL(string: target)?.host() ?? target
            let path = "notes/resource-\(hash("\(origin.isPrivate):link:\(target)")).md"
            guard (try? saveCard(path, .link, target: target, title: host, origin: origin, in: vault)) != nil, keepText else { return }
            await saveText(path, url: target, placeholder: host, in: vault)
        }
    }

    /// Only a standalone http(s) address with no user or password, written
    /// as a browser normalises it (Tauri's `new URL(value).href`: the scheme
    /// and host in lower case, `/` for an empty path).
    static func target(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) != nil,
              var parts = URLComponents(string: value), parts.user == nil, parts.password == nil,
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = host.lowercased()
        if parts.path.isEmpty { parts.path = "/" }
        return parts.string
    }

    /// The text behind a link card, under `## Page Text` or `## Transcript`,
    /// once: a card that already keeps text, or one edited meanwhile, is left.
    private static func saveText(_ path: String, url: String, placeholder: String, in vault: Vault) async {
        guard let page = URL(string: url), let before = try? vault.read(path),
              before.range(of: #"(?m)^## (?:Page Text|Transcript)[ \t]*$"#, options: .regularExpression) == nil else { return }
        let note = SourceNote(url: page, title: placeholder, look: .text)
        guard note.hasContent, let content = try? await LinkContent.read(note, keepingImagesIn: vault) else { return }
        let section: (String, String)? = switch content.body {
        case let .article(text): ("Page Text", text)
        case let .transcript(text): ("Transcript", text)
        case .post: nil
        }
        guard let section, (try? vault.read(path)) == before else { return }
        let title = await MainActor.run { LinkPreviews.shared.preview(url)?.title }
        let next = appendingSection(retitled(before, from: placeholder, to: title), heading: section.0, text: section.1)
        try? write(next, to: path, in: vault)
    }

    // MARK: Files

    /// Saves a pasted file and, when its kind is collected, its card. A file
    /// whose card exists with the same bytes is not saved twice: the card's
    /// file is reused. Returns the vault path to embed, nil when it failed.
    static func save(_ data: Data, named name: String, from origin: Origin, in vault: Vault, store: (Data, String) throws -> String) -> String? {
        let kind = Kind.of(file: name)
        guard kind.collects else { return try? store(data, name) }
        let identity = identity(of: data)
        let path = "notes/resource-\(hash("\(origin.isPrivate):file:\(identity)")).md"
        // A card whose file was edited or deleted outside Kore keeps its
        // slot; the next free one takes these bytes.
        for n in 1... {
            let candidate = n == 1 ? path : String(path.dropLast(3)) + "-\(n).md"
            if let card = try? vault.read(candidate) {
                guard case let .string(target)? = NoteText.frontmatterValues(card).first(where: { $0.key == "resourceTarget" })?.value,
                      isVaultPath(target), let there = try? Data(contentsOf: vault.url(for: target)), identity == self.identity(of: there) else { continue }
                try? saveCard(candidate, kind, target: target, title: name, origin: origin, in: vault)
                return target
            }
            guard let target = try? store(data, name) else { return nil }
            try? saveCard(candidate, kind, target: target, title: name, origin: origin, in: vault)
            return target
        }
        return nil
    }

    /// Tauri's file identity: SHA-256 of `size:` and each 4 MiB chunk's hash.
    static func identity(of data: Data) -> String {
        let chunk = 4 * 1024 * 1024
        let hashes = stride(from: 0, to: data.count, by: chunk).map { start in
            hex(SHA256.hash(data: data[data.startIndex + start ..< data.startIndex + min(start + chunk, data.count)]))
        }
        return hash("\(data.count):" + hashes.joined(separator: ":"))
    }

    // MARK: Cards

    /// Creates the card when it is not there, else adds this note to its
    /// `sources`. Throws when the file at `path` is a card for something else.
    static func saveCard(_ path: String, _ kind: Kind, target: String, title: String, origin: Origin, in vault: Vault) throws {
        try ensureType(kind, in: vault)
        guard let existing = try? vault.read(path) else {
            var text = cardBody(kind, title: title, target: target)
            text = NoteText.settingProperty(text, key: "resourceTarget", value: .string(target))
            text = NoteText.settingProperty(text, key: kind == .link ? "url" : "files", value: kind == .link ? .string(target) : .list([target]))
            text = NoteText.settingProperty(text, key: "savedAt", value: .string(String(ISO8601DateFormatter().string(from: .now).prefix(10))))
            text = NoteText.settingProperty(text, key: "sources", value: .list([origin.sourceLink]))
            if origin.isPrivate { text = NoteText.settingProperty(text, key: "private", value: .bool(true)) }
            return try write(text, to: path, in: vault)
        }
        let values = NoteText.frontmatterValues(existing)
        guard values.first(where: { $0.key == "resourceTarget" })?.value == .string(target) else { throw CocoaError(.fileWriteFileExists) }
        let sources = values.first(where: { $0.key == "sources" })?.value.items ?? []
        guard !sources.contains(origin.sourceLink) else { return }
        try write(NoteText.settingProperty(existing, key: "sources", value: .list(sources + [origin.sourceLink])), to: path, in: vault)
    }

    /// A card's text before its properties: the heading, its tag, the link.
    static func cardBody(_ kind: Kind, title: String, target: String) -> String {
        let (heading, label) = cardTitle(kind, title)
        let destination = target.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        return "# \(heading)\n\n#\(kind.rawValue)\n\n\(kind == .image ? "!" : "")[\(label)](\(destination))\n"
    }

    private static func cardTitle(_ kind: Kind, _ title: String) -> (heading: String, label: String) {
        let safe = wikiLinkSafe(title)
        let heading = safe.isEmpty ? kind.label : safe
        return (heading, heading.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: ""))
    }

    /// The placeholder title (the host) swapped for the page's own in the
    /// heading and the link's words; a heading the user changed stays.
    static func retitled(_ text: String, from placeholder: String, to title: String?) -> String {
        guard let title, !wikiLinkSafe(title).isEmpty else { return text }
        let old = cardTitle(.link, placeholder), new = cardTitle(.link, title)
        let (_, body) = NoteText.splitFrontmatter(text)
        let head = String(text[..<body.startIndex])
        let rest = String(body)
        guard rest.hasPrefix("# \(old.heading)\n") else { return text }
        var next = "# \(new.heading)\n" + rest.dropFirst("# \(old.heading)\n".count)
        if let label = next.range(of: "[\(old.label)](") { next.replaceSubrange(label, with: "[\(new.label)](") }
        return head + next
    }

    /// Tauri's appendHeadingSection: trailing space trimmed, a blank line,
    /// `## heading`, a blank line, the block.
    static func appendingSection(_ text: String, heading: String, text block: String) -> String {
        var base = text
        while base.last?.isWhitespace == true { base.removeLast() }
        return (base.isEmpty ? "" : base + "\n\n") + "## \(heading)\n\n\(block)\n"
    }

    /// The collection's type, `tags/<kind>.md`, as Tauri writes it, once.
    private static func ensureType(_ kind: Kind, in vault: Vault) throws {
        let path = "tags/\(kind.rawValue).md"
        guard !FileManager.default.fileExists(atPath: vault.url(for: path).path) else { return }
        let first = kind == .link ? ("URL", "url", "url") : ("File", "files", "files")
        let properties = [first, ("Saved", "savedAt", "date"), ("Sources", "sources", "relations")]
            .map { "  - name: \($0.0)\n    key: \($0.1)\n    type: \($0.2)" }.joined(separator: "\n")
        try write("---\nkore: tag\nproperties:\n\(properties)\n---\n# \(kind.label)\n", to: path, in: vault)
    }

    // MARK: Helpers

    private static func write(_ text: String, to path: String, in vault: Vault) throws {
        let url = vault.url(for: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        Vault.wrote(url)
    }

    private static func isVaultPath(_ path: String) -> Bool {
        !path.isEmpty && !path.contains("\\") && !path.contains("\n") && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// Tauri's `wikiLinkSafe`: brackets, pipes and line breaks become spaces, runs of space one.
    static func wikiLinkSafe(_ text: String) -> String {
        text.replacingOccurrences(of: #"[\[\]|\r\n]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Tauri's `hashContent`: SHA-256 of the UTF-8 text, in hex.
    static func hash(_ text: String) -> String { hex(SHA256.hash(data: Data(text.utf8))) }

    private static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
}
