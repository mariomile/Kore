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
        state.extensionContext = extensionContext
        state.quick = true
        state.reader = SharedReader.read
        // Before the view is there, so its first frame is the form.
        state.load()
        show()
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
        state.$capture.combineLatest(state.$reading).first { $0 != nil && !$1 }.sink { _ in ShareTiming.mark(.read) }.store(in: &timed)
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

/// Reads what the sheet's own reader cannot: an X post sent as words around
/// its address, text sent as bytes or styled.
private enum SharedReader {
    static func read(_ context: NSExtensionContext, done: @escaping (SharedCapture?, Int) -> Void) {
        let providers = context.inputItems.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        // A page Safari read, a file, or a web address is read as it is; iOS
        // also calls words that start with a link an address.
        let plain = providers.contains { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) || SharedFiles.isSharedFile(provider)
                || (SharedFiles.isWebUrl(provider) && !provider.hasItemConformingToTypeIdentifier(UTType.text.identifier))
        }
        guard !plain else { return ShareState.extract(from: context, completion: done) }
        Task {
            switch await SharedItems.read(providers) {
            case .link(let url) where CaptureInbox.isHttpUrl(url.absoluteString):
                done(.link(url: url.absoluteString, title: "", selection: nil, metaDescription: nil), 0)
            case .link(let url): done(.text(url.absoluteString), 0)
            case .text(let words): done(.text(words), 0)
            case nil: ShareState.extract(from: context, completion: done)
            }
        }
    }
}
