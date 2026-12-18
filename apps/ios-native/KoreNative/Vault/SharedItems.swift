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
            var text = await object(String.self, from: provider)
            if text == nil, provider.canLoadObject(ofClass: NSAttributedString.self) {
                text = await withCheckedContinuation { done in
                    _ = provider.loadObject(ofClass: NSAttributedString.self) { object, _ in
                        done.resume(returning: (object as? NSAttributedString)?.string)
                    }
                }
            }
            if text == nil, let data = await data(provider, UTType.plainText.identifier) {
                text = String(data: data, encoding: .utf8)
            }
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        }
        return nil
    }

    private static func object<T: _ObjectiveCBridgeable>(_ type: T.Type, from provider: NSItemProvider) async -> T?
    where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: type) { object, _ in done.resume(returning: object) }
        }
    }

    private static func data(_ provider: NSItemProvider, _ type: String) async -> Data? {
        await withCheckedContinuation { done in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in done.resume(returning: data) }
        }
    }
}
