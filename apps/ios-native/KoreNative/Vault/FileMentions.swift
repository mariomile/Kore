import Foundation

/// The files some notes name, in any way a note can: a link, an embed, HTML, a
/// property. Asked of the private notes, it is Kore's one rule for their files
/// (asset-privacy.ts): one private note that uses a file closes it to a model,
/// also when a public note uses it too. By name alone, so it may close a
/// namesake.
struct FileMentions: Sendable {
    /// The lines with a file's name in them, by how that name may end: nearly
    /// every file is told apart by its end, without a look at any line.
    private var lines: [String: Data] = [:]

    /// A note could not be read: it may name any file.
    private let hasUnread: Bool

    /// `notes`: each one's whole text, nil for one that can't be read.
    init(in notes: [String?]) {
        hasUnread = notes.contains(nil)
        for line in notes.compactMap({ $0 }).flatMap({ $0.utf8.split(separator: UInt8(ascii: "\n")) }) where line.contains(UInt8(ascii: ".")) {
            let line = Self.folded(String(decoding: line, as: UTF8.self))
            for end in Set(Self.ends(line).map(Self.described)) { lines[end, default: Data()].append(contentsOf: Data((line + "\n").utf8)) }
        }
    }

    /// Whether one of the notes names the file at `path`. The description
    /// beside a file (`photo.png.kore.md`) goes with it; a note is no file.
    func names(_ path: String) -> Bool {
        let name = Self.described(Self.folded((path as NSString).lastPathComponent))
        guard !name.hasSuffix(".md"), let end = Self.ends(name).last else { return false }
        return hasUnread || lines[end]?.range(of: Data(name.utf8)) != nil
    }

    /// The file a folded name is about: a description's own file, else itself.
    private static func described(_ name: String) -> String {
        VaultPath.descriptionSuffixes.first(where: name.hasSuffix).map { String(name.dropLast($0.count)) } ?? name
    }

    /// `text` as every spelling of a name comes out the same: `%20`, `\(` and
    /// `&amp;` decoded, accents and capitals as one, no apostrophes (`''` in
    /// YAML, `&#39;` in HTML). By hand: `removingPercentEncoding` gives
    /// nothing for a text with a lone `%` in it.
    private static func folded(_ text: String) -> String {
        var bytes: [UInt8] = []
        for byte in text.utf8 where byte != UInt8(ascii: "\\") && byte != UInt8(ascii: "'") {
            bytes.append(byte)
            while bytes.count > 2, bytes[bytes.count - 3] == UInt8(ascii: "%"), let code = UInt8(String(decoding: bytes.suffix(2), as: UTF8.self), radix: 16) {
                bytes.replaceSubrange((bytes.count - 3)..., with: code == UInt8(ascii: "'") ? [] : [code])
            }
        }
        let plain = VaultPath.canonical(String(decoding: bytes, as: UTF8.self)).lowercased()
        guard plain.utf8.contains(UInt8(ascii: "&")) else { return plain }
        return plain.replacingOccurrences(of: "&#39;", with: "").replacingOccurrences(of: "&amp;", with: "&")
    }

    /// What may end a file's name in `text`: every run of plain letters,
    /// digits and dots with a dot in it (`my-report.pdf` as `report.pdf`).
    private static func ends(_ text: String) -> [String] {
        text.utf8.split { byte in
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."): false
            default: true
            }
        }.compactMap { run in
            guard run.contains(UInt8(ascii: ".")), let last = run.lastIndex(where: { $0 != UInt8(ascii: ".") }) else { return nil }
            return String(run[...last])
        }
    }
}
