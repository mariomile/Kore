import Foundation
import UniformTypeIdentifiers
import XCTest

@testable import ShareSheet

/// Pins `ShareState`'s extraction logic: what `SharedCapture` a given set of
/// share-sheet attachments turns into. `pageCapture(from:)` and
/// `extractPlain(from:completion:)` were widened from `private` to internal
/// (see the doc comments on those two functions in `ShareState.swift`) so
/// this suite can call them directly — `@testable import` only lifts
/// `internal` access up to visible, it does not reach `private` — and there
/// is no accessible way to construct a real `NSExtensionContext` to drive
/// `save()`/`extract(from:)` from outside the extension host.
///
/// URL attachments need `FakeURLItemProvider` below: on macOS,
/// `NSItemProvider.loadItem(forTypeIdentifier: UTType.url.identifier, ...)`
/// always hands back the URL's raw `Data` representation (confirmed by
/// diffing it byte-for-byte against `NSURL.dataRepresentation`), never a
/// native `URL`/`NSURL`, no matter how the provider is registered
/// (`init(item:typeIdentifier:)`, `init(object:)`, or
/// `registerItem(forTypeIdentifier:loadHandler:)` handing back a live
/// `NSURL` all reproduce it) — confirmed to be specific to that one API,
/// since `loadObject(ofClass: NSURL.self)` decodes the very same registration
/// correctly. `extractPlain`'s production code calls exactly `loadItem`, so a
/// plain provider can never reach its `sharedUrlString` branch here — plain
/// text attachments are unaffected and use real `NSItemProvider`.
final class ShareStateTests: XCTestCase {
    // MARK: - Safari rich case (JS preprocessor results)

    func testPageCaptureExtractsSafarisRichResultWithTitleAndSelection() throws {
        let results: NSDictionary = [
            "url": "https://example.com/article",
            "title": "An Article",
            "selection": "the selected passage",
            "description": "the meta description",
        ]
        let item: NSDictionary = [NSExtensionJavaScriptPreprocessingResultsKey: results]

        let capture = try XCTUnwrap(ShareState.pageCapture(from: item))
        guard case let .link(url, title, selection, metaDescription) = capture else {
            return XCTFail("expected a .link capture, got \(capture)")
        }
        XCTAssertEqual(url, "https://example.com/article")
        XCTAssertEqual(title, "An Article")
        XCTAssertEqual(selection, "the selected passage")
        XCTAssertEqual(metaDescription, "the meta description")
    }

    func testPageCaptureFallsBackToNilForAMalformedDictionary() {
        let item: NSDictionary = ["unexpected": "shape"]
        XCTAssertNil(
            ShareState.pageCapture(from: item),
            "a malformed preprocessing result must fall back to plain extraction, not crash or fabricate a capture"
        )
    }

    func testPageCaptureRejectsANonHttpUrl() {
        // Safari can run the preprocessor on non-web pages (chrome://,
        // about:); those must not spool as a link.
        let results: NSDictionary = ["url": "chrome://settings", "title": "Settings"]
        let item: NSDictionary = [NSExtensionJavaScriptPreprocessingResultsKey: results]
        XCTAssertNil(ShareState.pageCapture(from: item))
    }

    // MARK: - Chrome's bare-URL + plain-text-sibling case

    func testExtractPlainReadsTitleFromThePlainTextSiblingForABareUrl() async throws {
        // Chrome shares a URL item plus the page title as a separate
        // plain-text attachment (rather than Safari's rich JS-preprocessor
        // payload) — that's why the extension's activation rule needs
        // dictionary version 2 (subset matching).
        let urlProvider = FakeURLItemProvider(fakeURL: NSURL(string: "https://example.com/page")!)
        let titleProvider = NSItemProvider(
            item: "Example Domain" as NSString, typeIdentifier: UTType.plainText.identifier)

        let capture = try await extractPlain([urlProvider, titleProvider])
        guard case let .link(url, title, selection, metaDescription) = try XCTUnwrap(capture) else {
            return XCTFail("expected a .link capture")
        }
        XCTAssertEqual(url, "https://example.com/page")
        XCTAssertEqual(title, "Example Domain")
        XCTAssertNil(selection, "extractPlain's URL path never has a selection — only Safari's JS preprocessor does")
        XCTAssertNil(metaDescription)
    }

    func testExtractPlainDefaultsToAnEmptyTitleWithoutAPlainTextSibling() async throws {
        let urlProvider = FakeURLItemProvider(fakeURL: NSURL(string: "https://example.com/page")!)

        let capture = try await extractPlain([urlProvider])
        guard case let .link(url, title, _, _) = try XCTUnwrap(capture) else {
            return XCTFail("expected a .link capture")
        }
        XCTAssertEqual(url, "https://example.com/page")
        XCTAssertEqual(title, "")
    }

    func testExtractPlainKeepsANonHttpUrlItemAsText() async throws {
        // A mailto:/app URL isn't a capturable web page — it must still
        // save as something (as text) rather than fail the share outright.
        let provider = FakeURLItemProvider(fakeURL: NSURL(string: "mailto:foo@example.com")!)

        let capture = try await extractPlain([provider])
        guard case let .text(text) = try XCTUnwrap(capture) else {
            return XCTFail("expected a .text capture")
        }
        XCTAssertEqual(text, "mailto:foo@example.com")
    }

    // MARK: - Plain-text case

    func testExtractPlainTreatsOrdinaryTextAsATextCapture() async throws {
        let provider = NSItemProvider(
            item: "Just a note to self" as NSString, typeIdentifier: UTType.plainText.identifier)

        let capture = try await extractPlain([provider])
        guard case let .text(text) = try XCTUnwrap(capture) else {
            return XCTFail("expected a .text capture")
        }
        XCTAssertEqual(text, "Just a note to self")
    }

    func testExtractPlainTreatsABareUrlPastedAsTextAsALink() async throws {
        // A URL pasted/selected as plain text (no separate URL attachment)
        // still saves as a link, not a bullet.
        let provider = NSItemProvider(
            item: "https://example.com/path" as NSString, typeIdentifier: UTType.plainText.identifier)

        let capture = try await extractPlain([provider])
        guard case let .link(url, title, selection, metaDescription) = try XCTUnwrap(capture) else {
            return XCTFail("expected a .link capture")
        }
        XCTAssertEqual(url, "https://example.com/path")
        XCTAssertEqual(title, "")
        XCTAssertNil(selection)
        XCTAssertNil(metaDescription)
    }

    func testExtractPlainReturnsNilWhenThereIsNothingUsable() async throws {
        let capture = try await extractPlain([])
        XCTAssertNil(capture)
    }

    // MARK: - shared photos and PDFs

    func testFileNameTakesTheSuggestedNameWithTheSavedFormatsExtension() {
        let source = URL(fileURLWithPath: "/tmp/F1A2.heic")
        XCTAssertEqual(SharedFiles.fileName(suggested: "IMG_0042", source: source, extension: "jpeg"), "IMG_0042.jpeg")
        XCTAssertEqual(SharedFiles.fileName(suggested: "IMG_0042.HEIC", source: source, extension: "jpeg"), "IMG_0042.jpeg")
        XCTAssertEqual(SharedFiles.fileName(suggested: "Report v1.2", source: source, extension: "pdf"), "Report v1.2.pdf")
        XCTAssertEqual(SharedFiles.fileName(suggested: nil, source: source, extension: nil), "F1A2.heic")
        XCTAssertEqual(SharedFiles.fileName(suggested: "  ", source: source, extension: "jpeg"), "F1A2.jpeg")
        XCTAssertEqual(SharedFiles.fileName(suggested: "a/b", source: source, extension: "pdf"), "a-b.pdf")
    }

    func testExtractFilesCopiesAPdfUnderItsSharedName() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("share-state-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = folder.appendingPathComponent("Q3 report.pdf")
        try Data("%PDF-1.4".utf8).write(to: pdf)
        let provider = try XCTUnwrap(NSItemProvider(contentsOf: pdf))
        provider.suggestedName = "Q3 report"
        let text = NSItemProvider(item: "not a file" as NSString, typeIdentifier: UTType.plainText.identifier)
        XCTAssertTrue(SharedFiles.isSharedFile(provider))
        XCTAssertFalse(SharedFiles.isSharedFile(text))

        let files = await withCheckedContinuation { continuation in
            SharedFiles.extract(from: [provider]) { continuation.resume(returning: $0) }
        }

        let file = try XCTUnwrap(files.first)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(file.name, "Q3 report.pdf")
        XCTAssertTrue(file.isPDF)
        XCTAssertEqual(try Data(contentsOf: file.url), Data("%PDF-1.4".utf8))
        SharedFiles.discard(files)
    }

    // MARK: - the form before the share is read (Kore Native)

    func testTheFormWaitsForTheShareUnlessQuick() {
        let (state, answer) = stateReading([page()], quick: false)
        XCTAssertEqual(state.status, .loading)
        answer(Self.article)
        XCTAssertEqual(state.status, .ready)
        XCTAssertEqual(state.pageTitle, "An Article")
    }

    func testAQuickFormIsReadyAtOnceAndFillsIn() {
        let (state, answer) = stateReading([page()], quick: true)
        XCTAssertEqual(state.status, .ready)
        XCTAssertTrue(state.reading)
        XCTAssertTrue(state.hasDestination)
        answer(Self.article)
        XCTAssertFalse(state.reading)
        XCTAssertEqual(state.pageTitle, "An Article")
    }

    func testAPlacePickedWhileReadingStaysAndTakesTheRealTitle() {
        let (state, answer) = stateReading([page()], quick: true)
        state.choose(folder: "Projects")
        answer(Self.article)
        XCTAssertEqual(state.destination, .new(title: "An Article", folder: "Projects"))
    }

    func testSaveTappedWhileReadingGoesWhenTheShareIsHere() {
        let (state, answer) = stateReading([page()], quick: true)
        state.save()
        XCTAssertEqual(state.status, .ready, "nothing is saved before it is read")
        // Words with nothing in them save nothing, and say so.
        answer(.text(" "))
        XCTAssertEqual(state.status, .failed(.generic))
    }

    func testSaveHandsOverTheLookThePlaceAndTheThought() {
        defer { UserDefaults.standard.removePersistentDomain(forName: CaptureInbox.groupId) }
        CaptureInbox.links = []
        let (state, answer) = stateReading([page()], quick: true)
        answer(Self.article)
        state.choose(folder: "Projects")
        state.look = .large
        state.thought = " why I saved it\n"
        state.save()
        XCTAssertEqual(state.status, .saved)
        XCTAssertEqual(CaptureInbox.links, [
            .init(url: "https://example.com/article", title: "An Article", note: "why I saved it",
                  look: .large, destination: .new(title: "An Article", folder: "Projects")),
        ])
    }

    func testCancelledWhileReadingSavesNothing() {
        let (state, answer) = stateReading([page()], quick: true)
        state.save()
        state.dismiss()
        answer(Self.article)
        XCTAssertEqual(state.status, .ready)
        XCTAssertNotEqual(state.pageTitle, "An Article", "the share read too late is dropped")
    }

    func testAShareThatCannotBeReadFailsAlsoWithTheFormUp() {
        let (state, answer) = stateReading([page()], quick: true)
        state.save()
        answer(nil)
        XCTAssertEqual(state.status, .failed(.generic))
    }

    func testAQuickFormKnowsItsFilesByTheirTypes() {
        let photo = NSItemProvider()
        photo.registerDataRepresentation(forTypeIdentifier: UTType.heic.identifier, visibility: .all) { _ in nil }
        photo.suggestedName = "IMG_0042"
        let (state, _) = stateReading([photo], quick: true)
        XCTAssertEqual(state.files.map(\.name), ["IMG_0042.jpeg"])
        XCTAssertTrue(state.files.allSatisfy(\.isImage))
    }

    func testAQuickFormWaitsForTextWhichMayBeALink() {
        let words = NSItemProvider(item: "Words" as NSString, typeIdentifier: UTType.plainText.identifier)
        XCTAssertEqual(stateReading([words], quick: true).state.status, .loading)
    }

    // MARK: - helpers

    private static let article = SharedCapture.link(
        url: "https://example.com/article", title: "An Article", selection: nil, metaDescription: nil)

    private func page() -> NSItemProvider {
        NSItemProvider(item: NSDictionary(), typeIdentifier: UTType.propertyList.identifier)
    }

    /// A sheet opened on `attachments`, and what hands it the read share.
    private func stateReading(
        _ attachments: [NSItemProvider], quick: Bool
    ) -> (state: ShareState, answer: (SharedCapture?) -> Void) {
        let state = ShareState()
        let context = FakeContext(attachments)
        var hand: ((SharedCapture?, Int) -> Void)?
        state.extensionContext = context
        state.quick = quick
        state.reader = { _, completion in hand = completion }
        state.load()
        return (state, { capture in
            hand?(capture, 0)
            // The answer lands on the main queue, after this turn of it.
            let landed = self.expectation(description: "the answer landed")
            DispatchQueue.main.async { landed.fulfill() }
            self.wait(for: [landed], timeout: 2)
        })
    }

    /// Bridges `ShareState.extractPlain`'s completion-handler API (provider
    /// callbacks "arrive on arbitrary queues", per its doc comment) to
    /// `async/await` for the tests above.
    private func extractPlain(_ attachments: [NSItemProvider]) async throws -> SharedCapture? {
        try await withCheckedThrowingContinuation { continuation in
            ShareState.extractPlain(from: attachments) { capture in
                continuation.resume(returning: capture)
            }
        }
    }
}

/// The share sheet's request, as iOS hands it to the extension.
private final class FakeContext: NSExtensionContext {
    private let items: [NSExtensionItem]

    init(_ attachments: [NSItemProvider]) {
        let item = NSExtensionItem()
        item.attachments = attachments
        items = [item]
        super.init()
    }

    override var inputItems: [Any] { items }
}

/// A test double standing in for a "public.url"-typed `NSItemProvider` on
/// macOS. `loadItem(forTypeIdentifier:options:completionHandler:)` is
/// overridable (it is dynamically dispatched, so `extractPlain`'s call
/// resolves to this override just like it would any other `NSItemProvider`
/// subclass), so this hands back the real `NSURL` directly instead of
/// going through the OS's raw-Data round trip documented on
/// `ShareStateTests` above. This changes nothing about how `extractPlain`
/// itself works — the class under test still calls the same API the same
/// way; only the double answering that call differs from a plain
/// `NSItemProvider` on this platform.
private final class FakeURLItemProvider: NSItemProvider, @unchecked Sendable {
    let fakeURL: NSURL

    init(fakeURL: NSURL) {
        self.fakeURL = fakeURL
        super.init()
        registerItem(forTypeIdentifier: UTType.url.identifier) { completion, _, _ in
            completion?(fakeURL, nil)
        }
    }

    override func loadItem(
        forTypeIdentifier typeIdentifier: String,
        options: [AnyHashable: Any]? = nil,
        completionHandler: NSItemProvider.CompletionHandler? = nil
    ) {
        guard typeIdentifier == UTType.url.identifier else {
            return super.loadItem(forTypeIdentifier: typeIdentifier, options: options, completionHandler: completionHandler)
        }
        completionHandler?(fakeURL, nil)
    }
}
