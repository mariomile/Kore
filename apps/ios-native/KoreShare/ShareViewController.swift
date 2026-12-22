import Combine
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import os

/// Opens the share sheet Kore's iPhone app has (`ShareView`, compiled from
/// the Tauri app's own sources).
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let state = ShareState()
    private var timed: Set<AnyCancellable> = []

    override func viewDidLoad() {
        super.viewDidLoad()
        SheetProcess.sheetOpened()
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

    private func timeSteps() {
        ShareTiming.mark(.opened)
        ShareTiming.markDrawn(in: view) { [state] in state.status == .ready }
        state.$capture.combineLatest(state.$reading).first { $0 != nil && !$1 }.sink { _ in ShareTiming.mark(.read) }.store(in: &timed)
        state.$status.sink { status in
            switch status {
            case .saved: ShareTiming.mark(.saved)
            case .loading, .ready, .failed: break
            }
        }
        .store(in: &timed)
    }
}

/// Reads what the sheet's own reader cannot: an X post sent as words around
/// its address, text sent as bytes or styled.
private enum SharedReader {
    /// The app shared from can be too busy to hand the share over: asked
    /// again, this many times, before the sheet says it could not.
    private static let retries = 4
    private static let logger = Logger(subsystem: "app.kore.native.share", category: "read")

    static func read(_ context: NSExtensionContext, done: @escaping (SharedCapture?, Int) -> Void) { read(context, retries: retries, done: done) }

    private static func read(_ context: NSExtensionContext, retries: Int, done: @escaping (SharedCapture?, Int) -> Void) {
        readOnce(context) { capture, leftOut in
            guard capture == nil, retries > 0 else { return done(capture, leftOut) }
            let providers = context.inputItems.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
            for provider in providers {
                for type in provider.registeredTypeIdentifiers {
                    provider.loadItem(forTypeIdentifier: type) { item, error in
                        logger.error("no share yet: \(type, privacy: .public) gave \(item.map { String(describing: Swift.type(of: $0)) } ?? "nothing", privacy: .public), \(error.map(code) ?? "no error", privacy: .public)")
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { read(context, retries: retries - 1, done: done) }
        }
    }

    private static func code(_ error: Error) -> String {
        let error = error as NSError
        return ([error] + error.underlyingErrors.map { $0 as NSError }).map { "\($0.domain) \($0.code)" }.joined(separator: " < ")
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
