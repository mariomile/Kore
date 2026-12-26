import XCTest

/// A link to a PDF whose name holds spaces, a `#` and parentheses. CI seeds
/// "PDF links flow" (ci/seed-flows.py).
final class PDFLinkFlowUITests: KoreBlockFlowTestCase {
    /// The file is in a folder the link doesn't name, so its first click comes
    /// before Kore has read the vault's file names.
    func testALinkOpensThePDFAndAMissingOneMakesNoNote() {
        var app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "PDF links flow")
        start(of: "Nowhere", app, in: editor(app, holding: "Before the links.")).click()
        XCTAssertTrue(named(app, "PDF not found").waitForExistence(timeout: 10), "a PDF that is nowhere says so")
        shot(app, "pdf-link-missing")
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        let made = FileManager.default.enumerator(atPath: vault)?.compactMap { $0 as? String }.filter { $0.contains("Lost map") }
        XCTAssertEqual(made, [], "no note is made in its place")

        app.terminate()
        app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready again")
        quickOpen(app, "PDF links flow")
        start(of: "Walking guide", app, in: editor(app, holding: "Before the links.")).click()
        XCTAssertTrue(named(app, "Trail guide #2 (final).pdf").waitForExistence(timeout: 15), "the first click opens the file")
        XCTAssertFalse(named(app, "PDF not found").exists, "and says nothing is missing")
        shot(app, "pdf-link-open")
    }
}
