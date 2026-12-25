import Foundation

/// Kore's one path rule (Tauri #984, packages/core/src/graph/paths.ts and
/// crates/graph-paths): what a vault-relative path is. Every `.md` file is a
/// note, in any folder (`assets/` and `audio-memos/` too), except an asset's
/// description beside it under `assets/` (`photo.png.kore.md`, or the
/// pre-rename suffix). Pinned byte for byte by
/// the repo's fixtures/graph-path-classification.json (VaultPathTests).
enum VaultPath {
    enum Kind: String, Sendable { case note, attachment }

    /// The descriptions Kore writes beside an asset, and the pre-rename one.
    static let descriptionSuffixes = [".kore.md", ".reflect.md"]

    static let attachmentExtensions: Set<String> = [
        "3gp", "7z", "avif", "base", "bmp", "canvas", "csv", "doc", "docx", "epub", "flac", "gif", "gz", "heic",
        "htm", "html", "ics", "jpeg", "jpg", "json", "key", "log", "m4a", "mkv", "mov", "mp3", "mp4", "numbers",
        "odp", "ods", "odt", "ogg", "ogv", "pages", "pdf", "png", "ppt", "pptx", "rtf", "svg", "tar", "tif", "tiff",
        "tsv", "txt", "wav", "webm", "webp", "xls", "xlsx", "xml", "yaml", "yml", "zip",
    ]

    /// A note, an attachment, or nothing Kore shows (hidden, unsafe or other).
    /// Works on Unicode scalars, never Swift's canonical equivalence, so a
    /// Kelvin sign is not a `K` and only ASCII letters fold.
    static func classify(_ path: String) -> Kind? {
        let scalars = Array(path.unicodeScalars)
        guard !scalars.isEmpty, scalars[0] != "/", !scalars.contains("\\") else { return nil }
        if scalars.count >= 2, scalars[1] == ":", isASCIILetter(scalars[0]) { return nil }
        let components = scalars.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0.first != "." }) else { return nil }
        guard let filename = components.last, let dot = filename.lastIndex(of: ".") else { return nil }
        let ext = Array(filename[(dot + 1)...])
        guard !ext.isEmpty else { return nil }
        if ext == ["m", "d"] {
            let description = asciiLower(Array(components[0])) == Array("assets".unicodeScalars)
                && descriptionSuffixes.contains { filename.suffix($0.unicodeScalars.count).elementsEqual($0.unicodeScalars) }
            return description ? nil : .note
        }
        let lowered = String(String.UnicodeScalarView(asciiLower(ext)))
        return attachmentExtensions.contains { $0.unicodeScalars.elementsEqual(lowered.unicodeScalars) } ? .attachment : nil
    }

    static func isNote(_ path: String) -> Bool { classify(path) == .note }

    // MARK: Spelling

    /// `path` in the one spelling Kore keeps and sends. Unicode writes an
    /// accented letter as one character (NFC) or as a letter and an accent
    /// (NFD). Apple's file system and Swift take both for the same name and
    /// Foundation may list either; Kore Cloud and Git compare bytes, so the
    /// second spelling would be a second note there.
    static func canonical(_ path: String) -> String { path.precomposedStringWithCanonicalMapping }

    /// Whether `path` is already spelled that way, byte for byte.
    static func isCanonical(_ path: String) -> Bool { path.utf8.elementsEqual(canonical(path).utf8) }

    /// Whether `path` has a second spelling at all (it holds an accented letter).
    static func hasTwoSpellings(_ path: String) -> Bool { !path.utf8.elementsEqual(path.decomposedStringWithCanonicalMapping.utf8) || !isCanonical(path) }

    /// The other spellings an app may have sent `path` under: decomposed, and
    /// as Apple's file system does it, which leaves symbols such as ≠ whole.
    static func otherSpellings(_ path: String) -> [String] {
        let own = canonical(path), full = own.decomposedStringWithCanonicalMapping
        let listed = own.unicodeScalars.map { scalar in
            switch scalar.value {
            case 0x2000...0x2FFF, 0xF900...0xFAFF, 0x2F800...0x2FAFF: String(scalar)
            default: String(scalar).decomposedStringWithCanonicalMapping
            }
        }.joined()
        var spellings = [full, listed].filter { !isCanonical($0) }
        if full.utf8.elementsEqual(listed.utf8), spellings.count > 1 { spellings.removeLast() }
        return spellings
    }

    /// The vault path of a listed file, `rootPath` being the vault's own.
    static func of(_ url: URL, under rootPath: String) -> String {
        canonical(String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1)))
    }

    private static func isASCIILetter(_ s: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(s) || ("a"..."z").contains(s)
    }

    private static func asciiLower(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        s.map { ("A"..."Z").contains($0) ? Unicode.Scalar($0.value + 32)! : $0 }
    }
}

extension VaultPath {
    /// `path` is `place`, or in the folder there.
    static func holds(_ place: String, _ path: String) -> Bool { path == place || path.hasPrefix(place + "/") }

    /// Where `path` is once what was at `old` (it, or a folder around it) is at `new`.
    static func moved(_ path: String, from old: String, to new: String) -> String {
        holds(old, path) ? new + path.dropFirst(old.count) : path
    }
}

/// A note, file or folder that is no longer at its path.
struct Departure: Equatable, Sendable {
    let path: String
    /// Where it is now, nil once deleted.
    var movedTo: String?
}
