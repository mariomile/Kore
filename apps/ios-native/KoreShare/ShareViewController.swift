import Combine
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Opens the share sheet Kore's iPhone app has (`ShareView`, compiled from
/// the Tauri app's own sources).
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let state = ShareState()
    /// This sheet's, for `SheetProcess`.
    private var number: Int?
    private var timed: Set<AnyCancellable> = []

    override func viewDidLoad() {
        super.viewDidLoad()
        number = SheetProcess.open()
        timeSteps()
        view.backgroundColor = .systemBackground
        state.extensionContext = extensionContext
        state.quick = true
        state.reader = SharedReader.read
        // Before the view is there, so its first frame is the form.
        state.load()
        show()
        ShareTiming.mark(.made)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        SheetProcess.close(number)
    }

    private func show() {
        let host = UIHostingController(rootView: ShareView().environmentObject(state))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    private func timeSteps() {
        ShareTiming.mark(.opened)
        ShareTiming.markDrawn(in: view) { [state] in state.status == .ready }
        state.$capture.combineLatest(state.$reading).first { $0 != nil && !$1 }.sink { _ in ShareTiming.mark(.read) }.store(in: &timed)
        state.$status.filter { $0 == .saved }.sink { _ in ShareTiming.mark(.saved) }.store(in: &timed)
    }
}

/// Reads what the sheet's own reader cannot: an X post sent as words around
/// its address, text sent as bytes or styled.
private enum SharedReader {
    /// The app shared from can be too busy to hand the share over: asked
    /// again, this many times, before the sheet says it could not.
    private static let retries = 4

    static func read(_ context: NSExtensionContext, done: @escaping (SharedCapture?, Int) -> Void) { read(context, retries: retries, done: done) }

    private static func read(_ context: NSExtensionContext, retries: Int, done: @escaping (SharedCapture?, Int) -> Void) {
        readOnce(context) { capture, leftOut in
            guard capture == nil, retries > 0 else { return done(capture, leftOut) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { read(context, retries: retries - 1, done: done) }
        }
    }

    private static func readOnce(_ context: NSExtensionContext, done: @escaping (SharedCapture?, Int) -> Void) {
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
