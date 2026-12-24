import Foundation

/// A file opened from Finder or Files that is not in the vault: Kore reads
/// and edits it where it is. Search, sync and agents never see it, until
/// `copy` puts a copy of it in the vault.
struct OutsideFile: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case note, canvas, pdf, web, image }

    /// Why a file's text can't be shown, so the page says it instead of
    /// drawing an empty note over it.
    enum Trouble: Error { case missing, unreadable, tooLong }

    /// The most text the editor takes, in bytes: past it typing would lag.
    static let longest = 5_000_000

    /// The file itself, never a link to it.
    let url: URL
    let kind: Kind

    /// Nil for a web address and for a file Kore has no page for.
    init?(_ url: URL) {
        guard url.isFileURL, let kind = Self.kind(of: url.pathExtension) else { return nil }
        self.kind = kind
        self.url = url.asOnDisk
    }

    init?(path: String) { self.init(URL(fileURLWithPath: path)) }

    /// What Kore shows a file as, by its extension; nil when it has no page for it.
    static func kind(of ext: String) -> Kind? {
        if ["md", "markdown", "txt"].contains(ext.lowercased()) { return .note }
        return switch VaultFile.Kind(extension: ext) {
        case .canvas: .canvas
        case .pdf: .pdf
        case .web: .web
        case .image: .image
        case .base, .other: nil
        }
    }

    var name: String { url.lastPathComponent }
    var folder: URL { url.deletingLastPathComponent() }

    /// What the vault's own code reads and writes the file through: its path
    /// starts at the disk's top, so no note of the vault has the same one.
    var home: Vault { Vault(root: URL(fileURLWithPath: "/", isDirectory: true), outside: folder) }
    var path: String { String(url.path.drop { $0 == "/" }) }

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    func text() throws -> String {
        guard exists else { throw Trouble.missing }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > Self.longest { throw Trouble.tooLong }
        guard let text = try? home.read(path) else { throw Trouble.unreadable }
        return text
    }

    /// The file beside this one that a link names, with or without `.md`.
    func linked(_ target: String) -> OutsideFile? {
        let name = target.prefix { $0 != "|" && $0 != "#" }
        guard !name.isEmpty else { return nil }
        let written = name.removingPercentEncoding ?? String(name)
        return [written, written + ".md"].lazy
            .compactMap { OutsideFile(folder.appendingPathComponent($0)) }
            .first(where: \.exists)
    }

    // MARK: Add to vault

    /// Copies the file into `folder` of `vault` under its own name, or the
    /// next free one ("loop 2.pdf"), and returns the copy's path. Text becomes
    /// a note, with the pictures it shows. `holding` is what the page has now,
    /// for edits not on disk yet and a file that is gone. Text Kore can't
    /// read, or that is too long for a note, is copied as the file it is.
    func copy(into vault: Vault, folder: String, holding: Data? = nil) throws -> String {
        guard let text = kind == .note ? words(holding) : nil else { return try vault.keep(name, in: folder) { target in
            if let holding { try holding.write(to: target, options: .withoutOverwriting) } else { try FileManager.default.copyItem(at: url, to: target) }
        } }
        return try vault.writeNewNote(takingPictures(of: text, into: vault), named: (name as NSString).deletingPathExtension, in: folder)
    }

    private func words(_ holding: Data?) -> String? {
        if let holding { String(data: holding, encoding: .utf8) } else { try? text() }
    }

    private static let pictures = try! NSRegularExpression(pattern: #"!\[\[([^\]|#\n]+)|!\[[^\]\n]*\]\(<?([^)>\n]+?)>?(?:\s+"[^"\n]*")?\)"#)

    /// `text` with every picture it shows from beside the file kept in
    /// `vault`'s attachments, and its line naming that copy.
    private func takingPictures(of text: String, into vault: Vault) throws -> String {
        let taken = NSMutableString(string: text)
        for match in Self.pictures.matches(in: text, range: NSRange(location: 0, length: taken.length)).reversed() {
            let wiki = match.range(at: 1).location != NSNotFound
            let range = match.range(at: wiki ? 1 : 2)
            guard let picture = home.attachmentURL(taken.substring(with: range)), let data = try? Data(contentsOf: picture) else { continue }
            let kept = try vault.keepAsset(data, named: picture.lastPathComponent)
            taken.replaceCharacters(in: range, with: wiki ? kept : kept.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? kept)
        }
        return taken as String
    }
}

extension URL {
    /// Where a file really is: past any link, in the letters the disk has for
    /// it (`~/documents` is `~/Documents` on a Mac), so one file has one path.
    var asOnDisk: URL {
        let real = resolvingSymlinksInPath()
        #if canImport(Darwin)
        if let path = try? real.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        }
        #endif
        return real.standardizedFileURL
    }
}

extension Vault {
    /// The vault path of a file that is in this vault, nil for any other
    /// and for the vault's hidden folders, which hold no pages.
    func path(holding url: URL) -> String? {
        let top = root.asOnDisk.pathComponents, parts = url.asOnDisk.pathComponents
        guard parts.count > top.count, Array(parts.prefix(top.count)) == top else { return nil }
        let inside = parts.dropFirst(top.count)
        return inside.contains { $0.hasPrefix(".") } ? nil : inside.joined(separator: "/")
    }

    /// Puts a file in `folder` under `name`, or the next free one, and
    /// returns its path. `write` never writes over a file.
    fileprivate func keep(_ name: String, in folder: String, _ write: (URL) throws -> Void) throws -> String {
        let place = folder.isEmpty ? root : url(for: folder)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let target = Self.freeURL(named: name, in: place)
        try write(target)
        Vault.wrote(target)
        return folder.isEmpty ? target.lastPathComponent : folder + "/" + target.lastPathComponent
    }
}
