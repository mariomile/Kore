import XCTest
@testable import Kore_Native

/// The browser's address bar reads text as Tauri's normalizeAddress does.
@MainActor final class BrowserTests: XCTestCase {
    func testAddressesSearchesAndRefusals() {
        XCTAssertEqual(MacBrowser.address("https://kore.app/x"), "https://kore.app/x")
        XCTAssertEqual(MacBrowser.address("  kore.app "), "https://kore.app")
        XCTAssertNil(MacBrowser.address("file:///etc/passwd"))
        XCTAssertNil(MacBrowser.address("javascript:alert(1)"))
        XCTAssertNil(MacBrowser.address("   "))
        XCTAssertEqual(MacBrowser.address("kore notes & more", engine: .duckduckgo), "https://duckduckgo.com/?q=kore%20notes%20%26%20more")
        XCTAssertEqual(MacBrowser.address("swift", engine: .google), "https://www.google.com/search?q=swift")
        XCTAssertEqual(MacBrowser.address("swift", engine: .bing), "https://www.bing.com/search?q=swift")
    }
}
