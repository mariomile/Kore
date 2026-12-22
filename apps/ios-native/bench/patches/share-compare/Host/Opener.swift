import SwiftUI
import UIKit

/// Opens an app's share sheet with nobody tapping, to time it: under a UI test
/// every process first loads some 60 accessibility bundles, which hides how
/// long the sheet itself takes. Started with `OPEN=<extension id>` and
/// `KIND=link|photo`, it opens the sheet twice, so the second finds the
/// sheet's process still there if iOS kept it, then quits.
struct Opener: UIViewControllerRepresentable {
    let sheet: String

    func makeUIViewController(context: Context) -> OpenerController { OpenerController(sheet: sheet) }
    func updateUIViewController(_ controller: OpenerController, context: Context) {}
}

final class OpenerController: UIViewController {
    private let sheet: String
    private var opened = false

    init(sheet: String) {
        self.sheet = sheet
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("made in code") }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !opened else { return }
        opened = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { print("gave up"); exit(1) }
        Task {
            for _ in 0..<2 {
                let asked = Date.now
                let (service, request, page) = try await start()
                let answered = Date.now
                await withCheckedContinuation { done in present(page, animated: true) { done.resume() } }
                print("asked>made \(Int(answered.timeIntervalSince(asked) * 1000)) ms, made>up \(Int(Date.now.timeIntervalSince(answered) * 1000)) ms")
                try await Task.sleep(for: .seconds(5))
                await withCheckedContinuation { done in dismiss(animated: true) { done.resume() } }
                service.perform(NSSelectorFromString("cancelExtensionRequestWithIdentifier:"), with: request)
                try await Task.sleep(for: .seconds(1))
            }
            exit(0)
        }
    }

    private func item() throws -> NSExtensionItem {
        let item = NSExtensionItem()
        if ProcessInfo.processInfo.environment["KIND"] == "photo" {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Sunset.jpg")
            let size = CGSize(width: 1200, height: 800)
            try UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.8) { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }.write(to: file)
            item.attachments = [NSItemProvider(contentsOf: file)!]
        } else {
            item.attachments = [NSItemProvider(item: NSURL(string: "https://www.swift.org/about/")!, typeIdentifier: "public.url")]
        }
        return item
    }

    /// `NSExtension` is what the system's own share sheet uses; this app never ships.
    private func start() async throws -> (service: NSObject, request: NSUUID, page: UIViewController) {
        typealias Find = @convention(c) (AnyObject, Selector, NSString, UnsafeMutableRawPointer?) -> Unmanaged<NSObject>?
        typealias Answer = @convention(block) (NSUUID?, UIViewController?, NSError?) -> Void
        typealias Start = @convention(c) (AnyObject, Selector, NSArray, @escaping Answer) -> Void
        // The system's sheet loads this too: it holds the view an extension draws in.
        dlopen("/System/Library/Frameworks/Social.framework/Social", RTLD_NOW)
        let find = NSSelectorFromString("extensionWithIdentifier:error:")
        let start = NSSelectorFromString("instantiateViewControllerWithInputItems:connectionHandler:")
        guard let kind = NSClassFromString("NSExtension"), let finder = class_getClassMethod(kind, find),
              let service = unsafeBitCast(method_getImplementation(finder), to: Find.self)(kind, find, sheet as NSString, nil)?.takeUnretainedValue(),
              let starter = class_getInstanceMethod(kind, start) else {
            print("no extension \(sheet)")
            exit(1)
        }
        let items = [try item()] as NSArray
        return try await withCheckedThrowingContinuation { done in
            unsafeBitCast(method_getImplementation(starter), to: Start.self)(service, start, items) { request, page, error in
                if let request, let page {
                    done.resume(returning: (service, request, page))
                } else {
                    print("the sheet did not start: \(String(describing: error))")
                    exit(1)
                }
            }
        }
    }
}
