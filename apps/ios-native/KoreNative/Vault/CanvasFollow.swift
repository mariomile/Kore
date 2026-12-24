import Foundation

/// The cards of a `.canvas` board name notes and files by their path from the
/// vault's top: they follow one that moved. Only those paths are written
/// again, so the rest of the file stays byte for byte.
enum CanvasFollow {
    private static let file = try! NSRegularExpression(pattern: #""file"\s*:\s*("(?:[^"\\]|\\.)*")"#)

    /// Held from a board's read to its write, here and by the page that edits it.
    static let writing = NSLock()

    /// Returns the boards that changed.
    static func follow(in vault: Vault, _ place: (String) -> String) -> [String] {
        guard let walker = FileManager.default.enumerator(at: vault.root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let root = vault.root.standardizedFileURL.path
        var changed: [String] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "canvas" {
            writing.lock()
            defer { writing.unlock() }
            // Asked again when another app saved the board meanwhile: both edits stay.
            for _ in 0..<3 {
                guard let before = try? Data(contentsOf: url), let text = String(data: before, encoding: .utf8), let next = rewritten(text, place) else { break }
                guard (try? Data(contentsOf: url)) == before else { continue }
                guard (try? Data(next.utf8).write(to: url, options: .atomic)) != nil else { break }
                Vault.wrote(url)
                changed.append(VaultPath.of(url, under: root))
                break
            }
        }
        return changed
    }

    /// Nil when no card names what moved.
    static func rewritten(_ text: String, _ place: (String) -> String) -> String? {
        let result = NSMutableString(string: text)
        for match in file.matches(in: text, range: NSRange(location: 0, length: result.length)).reversed() {
            let range = match.range(at: 1)
            guard let path = try? JSONDecoder().decode(String.self, from: Data((text as NSString).substring(with: range).utf8)) else { continue }
            let next = place(VaultPath.canonical(path))
            guard next != path, let written = try? encoder.encode(next) else { continue }
            result.replaceCharacters(in: range, with: String(decoding: written, as: UTF8.self))
        }
        return result.isEqual(to: text) ? nil : result as String
    }

    private static let encoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return encoder
    }()
}
