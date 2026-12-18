import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Opens the share sheet Kore's iPhone app has (`ShareView`, compiled from
/// the Tauri app's own sources) once its note list is on disk.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        Task {
            async let listed: Void = Task.detached(priority: .userInitiated) { ShareTargetList.publish(from: .resolve()) }.value
            state.extensionContext = if let context = extensionContext { await SharedContext.reading(context) } else { nil }
            await listed
            show()
        }
    }

    private func show() {
        let host = UIHostingController(rootView: ShareView().environmentObject(state))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

/// The share as the sheet reads it, with what it cannot read put plainly: an
/// X post sent as words around its address, text sent as bytes or styled.
private final class SharedContext: NSExtensionContext {
    private let host: NSExtensionContext
    private let items: [NSExtensionItem]

    private init(host: NSExtensionContext, items: [NSExtensionItem]) {
        self.host = host
        self.items = items
        super.init()
    }

    override var inputItems: [Any] { items }

    override func completeRequest(returningItems items: [Any]?, completionHandler: ((Bool) -> Void)? = nil) {
        host.completeRequest(returningItems: items, completionHandler: completionHandler)
    }

    static func reading(_ context: NSExtensionContext) async -> NSExtensionContext {
        let providers = context.inputItems.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        // A page Safari read, a file, or a web address is read as it is; iOS
        // also calls words that start with a link an address.
        let plain = providers.contains { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) || SharedFiles.isSharedFile(provider)
                || (SharedFiles.isWebUrl(provider) && !provider.hasItemConformingToTypeIdentifier(UTType.text.identifier))
        }
        guard !plain,
              let shared = await SharedItems.read(providers) else { return context }
        let item = NSExtensionItem()
        item.attachments = switch shared {
        case .link(let url): [NSItemProvider(object: url as NSURL)]
        case .text(let words): [NSItemProvider(object: words as NSString)]
        }
        return SharedContext(host: context, items: [item])
    }
}

/// The note list the sheet offers (`ShareTargets`, core's share-targets.ts),
/// from the vault's index as it stands: nothing walks the vault.
private struct ShareTargetList: Encodable {
    struct Note: Encodable { let path, title: String, mtime: Double }
    struct Folder: Encodable { let path: String, count: Int }

    private static let mostNotes = 8_000

    var version = 1
    let notes: [Note]
    let folders: [Folder]
    let newNoteFolder: String

    static func publish(from vault: Vault) {
        guard let notes = vault.storedNotes(),
              let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CaptureInbox.groupId) else { return }
        var counts: [String: Int] = [:]
        for note in notes {
            var folder = (note.path as NSString).deletingLastPathComponent
            while !folder.isEmpty {
                counts[folder, default: 0] += 1
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        let list = ShareTargetList(
            notes: notes.prefix(mostNotes).map { Note(path: $0.path, title: $0.displayTitle, mtime: $0.modified.timeIntervalSince1970 * 1000) },
            folders: counts.map { Folder(path: $0.key, count: $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.path < $1.path },
            newNoteFolder: vault.newNoteFolder
        )
        try? JSONEncoder().encode(list).write(to: group.appendingPathComponent(ShareTargets.fileName), options: .atomic)
    }
}
