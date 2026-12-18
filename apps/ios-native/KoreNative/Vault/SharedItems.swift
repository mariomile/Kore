import Foundation
import UniformTypeIdentifiers

/// What a share sheet item holds when it is a link or words: the first web
/// address, else the first text, where a text that is (or carries) a link is
/// read as that link (`SourceNote.link(sharedAs:)`). Apps hand these over in
/// many shapes: a URL, a string, styled text, or only UTF-8 bytes.
enum SharedItems {
    enum Shared: Equatable { case link(URL), text(String) }

    static func read(_ providers: [NSItemProvider]) async -> Shared? {
        if let url = await firstURL(providers) { return .link(url) }
        guard let text = await firstText(providers) else { return nil }
        return SourceNote.link(sharedAs: text).map(Shared.link) ?? .text(text)
    }

    private static func firstURL(_ providers: [NSItemProvider]) async -> URL? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            guard let url = await object(URL.self, from: provider), !url.isFileURL else { continue }
            // iOS reads words that start with a link as one URL, the spaces
            // encoded: those are still words.
            if let words = await object(String.self, from: provider), words.contains(" "), URL(string: words) == url { continue }
            return url
        }
        return nil
    }

    private static func firstText(_ providers: [NSItemProvider]) async -> String? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
            var text = await words(provider)
            if text == nil { text = await styled(provider) }
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        }
        return nil
    }

    /// Read as an item, not as a string object: the text an app hands to the
    /// system sheet travels archived, and an object takes the archive's bytes
    /// for the words. A text file comes as its place on disk, and it is what
    /// the file says that is shared: from the copy iOS makes, or, as that one
    /// can be gone by now, from the file itself.
    private static func words(_ provider: NSItemProvider) async -> String? {
        guard let type = [UTType.plainText, .html].first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) else { return nil }
        if let words = await item(type, as: type, from: provider) { return words }
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        return await item(.fileURL, as: type, from: provider)
    }

    private static func item(_ offered: UTType, as type: UTType, from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { done in
            provider.loadItem(forTypeIdentifier: offered.identifier) { item, _ in
                let words: String? = switch item {
                case let text as String: text
                case let styled as NSAttributedString: styled.string
                case let bytes as Data: read(bytes, as: type)
                case let file as URL where file.isFileURL: (try? Data(contentsOf: file)).flatMap { read($0, as: type) }
                default: nil
                }
                done.resume(returning: words)
            }
        }
    }

    /// Styled text, without its style. Only iOS reads it from a provider.
    private static func styled(_ provider: NSItemProvider) async -> String? {
        #if os(iOS)
        guard provider.canLoadObject(ofClass: NSAttributedString.self) else { return nil }
        return await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: NSAttributedString.self) { object, _ in
                // A file that can't be read comes as its address, which isn't words.
                let words = (object as? NSAttributedString)?.string
                done.resume(returning: words?.hasPrefix("file://") == true ? nil : words)
            }
        }
        #else
        return nil
        #endif
    }

    /// A page as its plain words: they are saved on one line, where Markdown's
    /// headings and tables would be noise.
    private static func read(_ bytes: Data, as type: UTType) -> String? {
        guard type == .html else { return String(data: bytes, encoding: .utf8) }
        return HTMLNode.parse(bytes, charset: nil)?.lines
    }

    private static func object<T: _ObjectiveCBridgeable>(_ type: T.Type, from provider: NSItemProvider) async -> T?
    where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: type) { object, _ in done.resume(returning: object) }
        }
    }
}
