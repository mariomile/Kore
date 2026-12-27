import Foundation
import WidgetKit

enum CaptureInboxError: Error {
    /// A shared file is over `maxFileBytes`.
    case fileTooLarge
}

/// Where the share sheet saves, under the name and the calls its views know
/// (desktop ShareExtension/CaptureInbox.swift). Tauri's app writes a share
/// into the vault when it next opens; here the extension reaches the vault,
/// so the share waits in `ShareInbox` only until it is written, moments later.
enum CaptureInbox {
    static let groupId = Vault.appGroup
    static let maxFiles = 10
    static let maxFileBytes = 100 * 1024 * 1024
    /// A post can be a note of the X type: the app writes it (`XPostShare`).
    static let writesXType = true

    static func isHttpUrl(_ candidate: String) -> Bool {
        candidate.hasPrefix("https://") || candidate.hasPrefix("http://")
    }

    static func spoolLink(
        url: String, title: String, selection: String?, metaDescription: String?,
        note: String?, look: ShareLook, destination: ShareDestination
    ) throws {
        guard let address = URL(string: url) else { throw CocoaError(.coderInvalidValue) }
        func trimmed(_ text: String?) -> String { text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        try save(.init(content: .link(url: address, title: title, selection: trimmed(selection), description: trimmed(metaDescription), look: look),
                       place: place(destination), thought: note ?? ""))
    }

    static func spoolFiles(_ files: [SharedFile], note: String?, destination: ShareDestination) throws {
        for file in files where try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > maxFileBytes {
            throw CaptureInboxError.fileTooLarge
        }
        try save(.init(content: .files(files.map(\.name)), place: place(destination), thought: note ?? ""), files: files.map(\.url))
    }

    /// False, saving nothing, for text with no words in it.
    static func spoolText(_ text: String, source: String) throws -> Bool {
        guard text.contains(where: { !$0.isWhitespace }) else { return false }
        try save(.init(content: .text(text)))
        return true
    }

    private static func place(_ destination: ShareDestination) -> ShareInbox.Item.Place {
        switch destination {
        case .daily: .today
        case .note(let path, _): .note(path)
        case .new(let title, let folder): .new(title: title, folder: folder)
        case .x(let collection): .x(collection: collection)
        }
    }

    private static func save(_ item: ShareInbox.Item, files: [URL] = []) throws {
        ShareTiming.mark(.save)
        guard let inbox = ShareInbox.shared else { throw CocoaError(.fileNoSuchFile) }
        try inbox.add(item, files: files)
        let saved = Date.now, sheet = MainActor.assumeIsolated { SheetProcess.sheet }
        // Goes on after the sheet closes; what iOS cuts short the app writes.
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Saving to the vault") { expired in
            guard !expired else { return }
            let asked = ShareWake.schedule(for: item)
            defer { SheetProcess.end(after: saved, from: sheet, waking: asked) }
            // Only the app knows which vault is open: until it has said so, and
            // for a vault out of this extension's reach, the share waits for it.
            guard Vault.shared?.string(forKey: VaultLibrary.pathKey) != nil else { return }
            let vault = Vault.resolve()
            let changed = inbox.drain(into: vault)
            for path in changed { VaultChangeSignal.post(path) }
            ShareTargetsFile.note(changed, in: vault)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
