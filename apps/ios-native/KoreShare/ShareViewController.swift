import Combine
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Opens the share sheet Kore's iPhone app has (`ShareView`, compiled from
/// the Tauri app's own sources).
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let state = ShareState()
    private var timed: Set<AnyCancellable> = []

    override func viewDidLoad() {
        super.viewDidLoad()
        timeSteps()
        view.backgroundColor = .systemBackground
        Task {
            state.extensionContext = if let context = extensionContext { await SharedContext.reading(context) } else { nil }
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

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        ShareTiming.mark(.closed)
    }

    private func timeSteps() {
        ShareTiming.mark(.opened)
        state.$capture.compactMap { $0 }.first().sink { _ in ShareTiming.mark(.read) }.store(in: &timed)
        state.$status.sink { status in
            switch status {
            // On screen once the frame that draws it is committed.
            case .ready: DispatchQueue.main.async { CATransaction.setCompletionBlock { ShareTiming.mark(.drawn) } }
            case .saved: ShareTiming.mark(.saved)
            case .loading, .failed: break
            }
        }
        .store(in: &timed)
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
        // The sheet reads a text that is one address as that link.
        let words = switch shared {
        case .link(let url): url.absoluteString
        case .text(let words): words
        }
        item.attachments = [NSItemProvider(item: words as NSString, typeIdentifier: UTType.plainText.identifier)]
        return SharedContext(host: context, items: [item])
    }
}
